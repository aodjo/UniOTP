import Foundation
import Observation
import CryptoKit
import SwiftData

/// A separate encrypted snapshot keeps the original iCloud store intact. Linked
/// rows are transient and are never inserted into a CloudKit-backed context.
@MainActor @Observable
final class AccountVault {
    static let shared = AccountVault()
    private static let deviceKey = "apple-vault-device-v1"

    private struct Local: Codable, Equatable {
        var login: AccountSession
        var recovery: String
        var document: VaultDocument
        var revision: Int
        var dirty = false
        var reordered = false

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.login.session == rhs.login.session && lhs.revision == rhs.revision &&
            lhs.document == rhs.document && lhs.recovery == rhs.recovery &&
            lhs.dirty == rhs.dirty && lhs.reordered == rhs.reordered
        }

        func client() throws -> VaultClient {
            try VaultClient(recoveryKey: recovery, accountSession: login.session)
        }
    }
    private var local: Local?
    private(set) var rows: [OTPAccount] = []
    private(set) var failure: String?
    private(set) var unreadable = false
    private(set) var refreshing = false
    private(set) var needsLogin = false
    private var deleting = false
    private var retry = Date.distantPast
    var email: String? { local?.login.email }
    var legacy: Bool { local != nil && email == nil }
    var active: Bool { (local?.revision ?? 0) > 0 }
    // Once linked, the encrypted device snapshot also works offline.
    var linked: Bool { active && !legacy }
    var linkedBefore: Bool { UserDefaults.standard.bool(forKey:"uniotp.hasLinkedAccount") }
    var pending: Bool { local?.revision == 0 }
    var recovery: String? { local?.recovery }
    var unsent: Bool { local?.dirty == true }
    var expired: Bool { (local?.login.expires ?? 0) <= Int(Date().timeIntervalSince1970) }
    private let path = URL.applicationSupportDirectory.appending(path: "UniOTP-Apple-v1.bin")

    private init() {
        guard FileManager.default.fileExists(atPath: path.path) else { return }
        do {
            guard let key = KeychainStore.load(id: Self.deviceKey) else { throw VaultClient.Failure.invalidKey }
            let box = try AES.GCM.SealedBox(combined: Data(contentsOf: path))
            let data = try AES.GCM.open(box, using: SymmetricKey(data: key))
            let saved = try JSONDecoder().decode(Local.self, from: data)
            try saved.document.validate()
            local = saved
            rebuild()
        } catch {
            unreadable = true
            failure = "기기 보관함을 열 수 없어요. 원본을 유지하고 있어요."
        }
    }

    private func save(_ next: Local) throws {
        guard !unreadable else { throw VaultClient.Failure.invalidDocument }
        try next.document.validate()
        guard try JSONEncoder().encode(next.document).count <= 262144 - 28 else {
            throw VaultClient.Failure.tooLarge
        }
        let key: Data
        if let existing = KeychainStore.load(id: Self.deviceKey) {
            key = existing
        } else {
            guard local == nil else { throw VaultClient.Failure.invalidKey }
            key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            try KeychainStore.save(key, id: Self.deviceKey, synchronizable: false)
        }
        let box = try AES.GCM.seal(JSONEncoder().encode(next), using: SymmetricKey(data: key))
        guard let data = box.combined else { throw VaultClient.Failure.invalidKey }
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: path, options: .atomic)
        local = next
        rebuild()
    }

    private func rebuild() {
        guard active, let local else { rows = []; return }
        if linked && !linkedBefore { UserDefaults.standard.set(true, forKey:"uniotp.hasLinkedAccount") }
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.secretID, $0) })
        rows = local.document.accounts.enumerated().map { index, a in
            let row = previous[a.id.uuidString] ?? OTPAccount(
                issuer: a.issuer, account: a.account, secretID: a.id.uuidString,
                algorithm: OTPAlgorithm(rawValue: a.algorithm) ?? .sha1, digits: a.digits, period: a.period,
                createdAt: Date(timeIntervalSince1970: Double(a.createdAtMs) / 1000)
            )
            row.sortIndex = index
            row.vaultSecret = a.secret
            return row
        }
    }

    func refreshWhileVisible() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
        }
    }

    func devices() async throws -> AccountLogin.DeviceList {
        guard let local, !legacy else { throw VaultClient.Failure.invalidKey }
        return try await AccountLogin.post("devices", [:], session:local.login.session)
    }

    func revoke(_ id:String) async throws {
        guard let local, !legacy else { throw VaultClient.Failure.invalidKey }
        let _: AccountLogin.Empty = try await AccountLogin.post("revoke", ["id":id], session:local.login.session)
    }

    // Keep the original encrypted file and key. Never replace local edits with a fresh empty document.
    func transfer(to login: AccountSession) async throws {
        guard let old = local, legacy, login.email != nil, old.revision > 0 else {
            throw VaultClient.Failure.invalidKey
        }
        if !login.existing {
            let _: AccountLogin.Empty = try await AccountLogin.post("migrate",
                ["previous":old.login.session, "auth":try old.client().token], session:login.session)
        }
        let client = try VaultClient(recoveryKey:old.recovery, accountSession:login.session)
        guard let snapshot = try await client.fetch(), var current = local, current.login.session == old.login.session,
              snapshot.revision >= current.revision else {
            throw VaultClient.Failure.invalidKey
        }
        current.login = login
        current.document = current.dirty ? merged(current, snapshot.document) : snapshot.document
        current.revision = snapshot.revision
        try save(current)
        needsLogin = false
        failure = nil
        await refresh()
    }

    func resume(_ login: AccountSession) async throws -> Bool {
        guard var saved = local else { return false }
        if legacy && saved.revision == 0 && !login.existing {
            saved.login = login
            try save(saved)
        }
        guard saved.login.owner == login.owner else { throw VaultClient.Failure.invalidKey }
        if saved.revision == 0 {
            if login.existing { try await join(login, recovery: saved.recovery) }
            else { try await create(login, accounts: nil) }
        } else {
            saved.login = login
            needsLogin = false
            try save(saved)
            failure = nil
            await refresh()
        }
        return true
    }

    private func export(_ accounts: [OTPAccount]) throws -> [VaultDocument.Account] {
        try accounts.map { account -> VaultDocument.Account in
            guard let id = UUID(uuidString: account.secretID),
                  let secret = KeychainStore.load(id: account.secretID), !secret.isEmpty else {
                throw VaultClient.Failure.invalidDocument
            }
            return .init(id:id, issuer:account.issuer, account:account.account, secret:secret,
                         algorithm:account.algorithm.rawValue, digits:account.digits, period:account.period,
                         createdAtMs:Int64(account.createdAt.timeIntervalSince1970 * 1000))
        }
    }

    func create(_ login: AccountSession, accounts: [OTPAccount]?) async throws {
        guard !active, !login.existing else { throw VaultClient.Failure.conflict }
        if let accounts {
            let entries = try export(accounts)
            guard try JSONEncoder().encode(VaultDocument(accounts: entries)).count <= 262144 - 28 else {
                throw VaultClient.Failure.tooLarge
            }
            // Persist before the POST, so a lost reply cannot strand the key.
            try save(Local(login: login, recovery: VaultClient.newRecoveryKey(),
                           document: VaultDocument(accounts: entries), revision: 0))
        }
        guard var saved = local, saved.login.owner == login.owner else { throw VaultClient.Failure.invalidKey }
        saved.login = login
        do {
            saved.revision = try await saved.client().createLinked(saved.document)
        } catch VaultClient.Failure.http(409) where accounts != nil {
            // A different first device won registration. Our original list is untouched.
            try FileManager.default.removeItem(at: path)
            local = nil
            throw VaultClient.Failure.conflict
        }
        try save(saved)
        failure = nil
    }

    func join(_ login: AccountSession, recovery: String, originals: [OTPAccount] = []) async throws {
        guard !active, login.existing else { throw VaultClient.Failure.conflict }
        let client = try VaultClient(recoveryKey: recovery, accountSession: login.session)
        guard let remote = try await client.fetch(), !active else { throw VaultClient.Failure.invalidResponse }
        var next = Local(login: login, recovery: recovery, document: remote.document, revision: remote.revision)
        if !originals.isEmpty && !linkedBefore {
            let known = Set(next.document.accounts.map(\.id)).union(next.document.deleted)
            let additions = try export(originals.filter {
                guard let id = UUID(uuidString:$0.secretID) else { return false }
                return !known.contains(id)
            })
            next.document.accounts.append(contentsOf:additions)
            next.dirty = !additions.isEmpty
        }
        try save(next)
        failure = nil
    }

    func pendingRequest() async throws -> AccountLogin.Approval? {
        guard let local, active else { return nil }
        let reply: AccountLogin.Pending = try await AccountLogin.post("pending", ["auth":local.client().token],
                                                                 session:local.login.session)
        guard self.local?.login.session == local.login.session else { return nil }
        return reply.request
    }
    func decline(_ request: AccountLogin.Approval) async throws {
        guard let local, linked else { throw VaultClient.Failure.invalidKey }
        let _: AccountLogin.Empty = try await AccountLogin.post("decline", ["id":request.id, "auth":local.client().token],
                                                               session:local.login.session)
    }
    func approve(_ request: AccountLogin.Approval) async throws {
        guard let local, active else { return }
        try await AccountLogin.approve(request, session:local.login.session, recovery:local.recovery)
    }
    #if os(iOS)
    var deletionLogin: AccountSession? { linked && !expired && !needsLogin ? local?.login : nil }

    func deleteAccount(_ login: AccountSession, code: String) async throws {
        guard !deleting, local == nil || (local?.login.session == login.session && !unsent) else {
            throw VaultClient.Failure.conflict
        }
        deleting = true
        defer { deleting = false }
        let _: AccountLogin.Empty = try await AccountLogin.post("deleteaccount",
            ["code": code, "confirm": "delete"], session: login.session)
        // Only clear this account after the server has confirmed deletion.
        guard local?.login.owner == login.owner else { return }
        KeychainStore.delete(id: Self.deviceKey)
        try? FileManager.default.removeItem(at: path)
        local = nil
        rows = []
        needsLogin = false
        failure = nil
        retry = .distantPast
    }
    #endif

    func disconnect() throws {
        guard let local, active, !local.dirty, !refreshing, !deleting else { throw VaultClient.Failure.conflict }
        try FileManager.default.removeItem(at: path)
        needsLogin = false
        self.local = nil
        rows = []
        failure = nil
        Task {
            let _: AccountLogin.Empty? = try? await AccountLogin.post("logout", [:], session:local.login.session)
        }
    }

    private func edit(moved: Bool = false, mutate: (inout VaultDocument) throws -> Void) throws {
        guard var next = local, linked, !deleting else { throw VaultClient.Failure.invalidDocument }
        try mutate(&next.document)
        next.dirty = true
        next.reordered = next.reordered || moved
        try save(next)
        Task { await refresh() }
    }

    func add(secret: Data, issuer: String, account: String, algorithm: OTPAlgorithm, digits: Int, period: Int) throws {
        try edit {
            $0.accounts.append(.init(id: UUID(), issuer: issuer, account: account, secret: secret,
                                     algorithm: algorithm.rawValue, digits: digits, period: period,
                                     createdAtMs: Int64(Date().timeIntervalSince1970 * 1000)))
        }
    }

    func remove(_ account: OTPAccount) throws {
        guard let id = UUID(uuidString:account.secretID), rows.contains(where: { $0 === account }) else {
            throw VaultClient.Failure.conflict
        }
        try edit {
            $0.accounts.removeAll { $0.id == id }
            $0.deleted.insert(id)
        }
    }
    func reorder(_ order: [OTPAccount]) throws {
        try edit(moved:true) { doc in
            let lookup = Dictionary(uniqueKeysWithValues:doc.accounts.map { ($0.id.uuidString, $0) })
            let next = order.compactMap { lookup[$0.secretID] }
            guard next.count == lookup.count else { throw VaultClient.Failure.conflict }
            doc.accounts = next
        }
    }

    private func merged(_ state: Local, _ remote: VaultDocument) -> VaultDocument {
        let deleted = state.document.deleted.union(remote.deleted)
        let first = state.reordered ? state.document : remote
        let second = state.reordered ? remote : state.document
        var seen = deleted
        let accounts = (first.accounts + second.accounts).filter { seen.insert($0.id).inserted }
        return VaultDocument(accounts: accounts, deleted: deleted)
    }

    func refresh() async {
        guard let original = local, active, !needsLogin, !refreshing, !deleting, Date() >= retry else { return }
        guard !expired else { failure = "UniOTP 계정으로 다시 로그인해 주세요."; return }
        refreshing = true
        defer { refreshing = false }
        do {
            let client = try original.client()
            let remote = try await client.fetch(after:original.revision)
            guard local == original else { return }
            var next = original
            if let remote {
                next.document = original.dirty ? merged(original,remote.document) : remote.document
                next.revision = remote.revision
            }
            if original.dirty {
                next.revision = try await client.update(next.document, replacing:next.revision)
                next.dirty = false
                next.reordered = false
            }
            guard local == original else { return }
            if next != original { try save(next) }
            failure = nil
        } catch VaultClient.Failure.http(404) where legacy {
            guard local?.login.session == original.login.session else { return }
            needsLogin = true
            failure = "기존 OTP를 유지하고 있어요. 이전한 UniOTP 계정으로 로그인해 주세요."
        } catch VaultClient.Failure.http(401) {
            guard local?.login.session == original.login.session else { return }
            needsLogin = true
            failure = "UniOTP 계정으로 다시 로그인해 주세요."
        } catch VaultClient.Failure.http(429) {
            guard local?.login.session == original.login.session else { return }
            retry = Date().addingTimeInterval(60)
            failure = "잠시 후 동기화를 다시 시도할게요."
        } catch {
            guard local?.login.session == original.login.session else { return }
            failure = "동기화 대기 중 · 이 기기의 변경 사항은 유지돼요."
        }
    }
}
