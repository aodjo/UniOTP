import Foundation
import Observation
import CryptoKit
import SwiftData

/// A separate encrypted snapshot keeps the original iCloud store intact. Linked
/// rows are transient and are never inserted into a CloudKit-backed context.
@MainActor @Observable
final class AppleVault {
    static let shared = AppleVault()
    private static let deviceKey = "apple-vault-device-v1"

    private struct Local: Codable, Equatable {
        var login: AppleSession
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
            try VaultClient(recoveryKey: recovery, appleSession: login.session)
        }
    }
    private var local: Local?
    private(set) var rows: [OTPAccount] = []
    private(set) var failure: String?
    private(set) var unreadable = false
    private(set) var refreshing = false
    private var retry = Date.distantPast
    var active: Bool { (local?.revision ?? 0) > 0 }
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

    func resume(_ login: AppleSession) async throws -> Bool {
        guard var saved = local else { return false }
        guard saved.login.owner == login.owner else { throw VaultClient.Failure.invalidKey }
        if saved.revision == 0 {
            if login.existing { try await join(login, recovery: saved.recovery) }
            else { try await create(login, accounts: nil) }
        } else {
            saved.login = login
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

    func importOriginal(_ accounts: [OTPAccount]) throws -> Int {
        guard let local, active else { throw VaultClient.Failure.invalidDocument }
        let known = Set(local.document.accounts.map(\.id)).union(local.document.deleted)
        let additions = try export(accounts.filter {
            guard let id = UUID(uuidString: $0.secretID) else { return false }
            return !known.contains(id)
        })
        if !additions.isEmpty {
            try edit { $0.accounts.append(contentsOf: additions) }
        }
        return additions.count
    }

    func create(_ login: AppleSession, accounts: [OTPAccount]?) async throws {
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

    func join(_ login: AppleSession, recovery: String) async throws {
        guard !active, login.existing else { throw VaultClient.Failure.conflict }
        let client = try VaultClient(recoveryKey: recovery, appleSession: login.session)
        guard let remote = try await client.fetch(), !active else { throw VaultClient.Failure.invalidResponse }
        try save(Local(login: login, recovery: recovery, document: remote.document, revision: remote.revision))
        failure = nil
    }

    func pendingRequest() async throws -> AppleLogin.Approval? {
        guard let local, active else { return nil }
        let reply: AppleLogin.Pending = try await AppleLogin.post("pending", ["auth":local.client().token],
                                                                 session:local.login.session)
        return reply.request
    }
    func approve(_ request: AppleLogin.Approval) async throws {
        guard let local, active else { return }
        try await AppleLogin.approve(request, session:local.login.session, recovery:local.recovery)
    }
    func disconnect() throws {
        guard let local, active, !local.dirty, !refreshing else { throw VaultClient.Failure.conflict }
        try FileManager.default.removeItem(at: path)
        self.local = nil
        rows = []
        failure = nil
        Task {
            let _: AppleLogin.Empty? = try? await AppleLogin.post("logout", [:], session:local.login.session)
        }
    }

    private func edit(moved: Bool = false, mutate: (inout VaultDocument) throws -> Void) throws {
        guard var next = local, active else { throw VaultClient.Failure.invalidDocument }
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
        guard let original = local, active, !refreshing, Date() >= retry else { return }
        guard !expired else { failure = "Apple 계정으로 다시 로그인해 주세요."; return }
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
        } catch VaultClient.Failure.http(401) {
            failure = "Apple 계정으로 다시 로그인해 주세요."
        } catch VaultClient.Failure.http(429) {
            retry = Date().addingTimeInterval(60)
            failure = "잠시 후 동기화를 다시 시도할게요."
        } catch { failure = "동기화 대기 중 · 이 기기의 변경 사항은 유지돼요." }
    }
}
