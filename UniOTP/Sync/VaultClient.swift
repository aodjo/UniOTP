import CryptoKit
import Foundation

/// The entire document, including identifiers and deletion markers, is encrypted.
/// The array order is the display order. IDs survive transfer between devices.
nonisolated struct VaultDocument: Codable, Equatable, Sendable {
    struct Account: Codable, Equatable, Sendable {
        let id: UUID
        let issuer: String
        let account: String
        let secret: Data
        let algorithm: String
        let digits: Int
        let period: Int
        let createdAtMs: Int64
    }

    var format = 1
    var accounts: [Account]
    var deleted: Set<UUID> = []

    func validate() throws {
        let ids = Set(accounts.map(\.id))
        guard format == 1, ids.count == accounts.count, ids.isDisjoint(with: deleted),
              accounts.allSatisfy({
                  !$0.secret.isEmpty && ["SHA1", "SHA256", "SHA512"].contains($0.algorithm)
                      && (1...9).contains($0.digits) && $0.period > 0
              }) else { throw VaultClient.Failure.invalidDocument }
    }
}

/// The recovery key is a random device-generated value. Only the derived
/// authentication token goes to the server. Never use a user password here.
nonisolated struct VaultClient: Sendable {
    enum Failure: Error, Equatable {
        case invalidKey, invalidDocument, invalidResponse, tooLarge, rollback, conflict, http(Int)
    }

    struct Snapshot: Sendable {
        let revision: Int
        let document: VaultDocument
    }

    private let key: SymmetricKey
    let token: String
    private let accountSession: String?
    private let endpoint: URL
    private static let limit = 262144
    private static let maxRevision = 9_007_199_254_740_991

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func encode(_ key: SymmetricKey) -> String {
        key.withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func newRecoveryKey() -> String {
        encode(SymmetricKey(size: .bits256))
    }

    init(recoveryKey: String, accountSession: String? = nil) throws {
        self.accountSession = accountSession
        guard let raw = Data(base64Encoded: recoveryKey), raw.count == 32,
              raw.base64EncodedString() == recoveryKey else { throw Failure.invalidKey }
        func derive(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: raw),
                                   salt: Data("UniOTP/v1".utf8), info: Data(label.utf8),
                                   outputByteCount: 32)
        }
        key = derive("encryption")
        token = derive("authentication").withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
        #if UNIOTP_LOCAL_TEST
        endpoint = URL(string: "http://127.0.0.1:8787/v1/vault")!
        #else
        endpoint = URL(string: "https://uniotp-sync.aod-jo.workers.dev/v1/vault")!
        #endif
    }

    private func aad(_ revision: Int) -> Data {
        Data("UniOTP/v1/\(revision)".utf8)
    }

    private func send(_ method: String, headers: [String: String] = [:],
                      body: Data? = nil) async throws -> (HTTPURLResponse, Data) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = method
        request.setValue(accountSession, forHTTPHeaderField: "X-UniOTP-Session")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        if let body {
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if http.statusCode == 412 { throw Failure.conflict }
        guard [200, 201, 204, 304].contains(http.statusCode) else { throw Failure.http(http.statusCode) }
        return (http, data)
    }

    private func tag(_ revision: Int) -> String { "\"\(revision)\"" }

    /// Supply only a revision for which a verified local snapshot already exists.
    func fetch(after known: Int? = nil) async throws -> Snapshot? {
        let headers = known.map { ["If-None-Match": tag($0)] } ?? [:]
        let (http, data) = try await send("GET", headers: headers)
        guard let etag = http.value(forHTTPHeaderField: "ETag"),
              let revision = Int(etag.dropFirst().dropLast()), tag(revision) == etag,
              (1...Self.maxRevision).contains(revision) else { throw Failure.invalidResponse }
        if http.statusCode == 304, revision == known { return nil }
        guard http.statusCode == 200, data.count <= Self.limit else { throw Failure.invalidResponse }
        if let known, revision <= known { throw Failure.rollback }
        let box = try AES.GCM.SealedBox(combined: data)
        let clear = try AES.GCM.open(box, using: key, authenticating: aad(revision))
        let document = try JSONDecoder().decode(VaultDocument.self, from: clear)
        try document.validate()
        return Snapshot(revision: revision, document: document)
    }

    func createLinked(_ document: VaultDocument) async throws -> Int {
        guard accountSession != nil else { throw Failure.invalidKey }
        return try await write(document, method: "POST", revision: 1, headers: [:])
    }

    func create(_ document: VaultDocument, invite: String) async throws -> Int {
        guard invite.utf8.count == 64, invite.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw Failure.invalidKey
        }
        return try await write(document, method: "POST", revision: 1,
                               headers: ["X-UniOTP-Invite": invite.lowercased()])
    }

    func update(_ document: VaultDocument, replacing revision: Int) async throws -> Int {
        guard (1..<Self.maxRevision).contains(revision) else { throw Failure.invalidResponse }
        return try await write(document, method: "PUT", revision: revision + 1,
                               headers: ["If-Match": tag(revision)])
    }

    private func write(_ document: VaultDocument, method: String, revision: Int,
                       headers: [String: String]) async throws -> Int {
        try document.validate()
        let clear = try JSONEncoder().encode(document)
        guard clear.count <= Self.limit - 28 else { throw Failure.tooLarge }
        let box = try AES.GCM.seal(clear, using: key, authenticating: aad(revision))
        guard let body = box.combined else { throw Failure.invalidDocument }
        let (http, _) = try await send(method, headers: headers, body: body)
        guard http.statusCode == (method == "POST" ? 201 : 204),
              http.value(forHTTPHeaderField: "ETag") == tag(revision) else {
            throw Failure.invalidResponse
        }
        return revision
    }

    func delete(revision: Int) async throws {
        let (http, _) = try await send("DELETE", headers: ["If-Match": tag(revision)])
        guard http.statusCode == 204 else { throw Failure.invalidResponse }
    }
}
