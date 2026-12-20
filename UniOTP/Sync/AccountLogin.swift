import Foundation
import CryptoKit

nonisolated struct AccountSession: Codable, Sendable {
    let session: String
    let owner: String
    let existing: Bool
    let expires: Int
    let email: String?
}

nonisolated enum AccountLogin {
    static let base = URL(string: "https://uniotp-sync.aod-jo.workers.dev/v1/account/")!
    struct Client: Decodable, Identifiable {
        let id, platform: String
        let created: Int
    }
    struct DeviceList: Decodable { let current: String; let devices: [Client] }
    struct Approval: Decodable, Identifiable {
        let id: String
        let publicKey: Data
        var code: String { AccountLogin.fingerprint(publicKey) }
    }
    struct Pending: Decodable { let request: Approval? }
    struct RequestID: Decodable { let id: String }
    struct Delivery: Decodable { let envelope: Data? }
    struct Empty: Decodable {}

    static func post<T: Decodable>(_ action: String, _ body: [String:String],
                                   session: String? = nil) async throws -> T {
        var request = URLRequest(url: base.appendingPathComponent(action))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(session, forHTTPHeaderField: "X-UniOTP-Session")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await VaultClient.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw VaultClient.Failure.invalidResponse }
        guard http.statusCode == 200 else { throw VaultClient.Failure.http(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func fingerprint(_ data: Data) -> String {
        let digits = SHA256.hash(data: data).prefix(6).map { String(format: "%02X", $0) }
        return stride(from: 0, to: 6, by: 2).map { digits[$0] + digits[$0+1] }.joined(separator: " ")
    }

    private static func wrappingKey(_ ours: P256.KeyAgreement.PrivateKey, peer: Data,
                                    id: String) throws -> SymmetricKey {
        let other = try P256.KeyAgreement.PublicKey(x963Representation: peer)
        let secret = try ours.sharedSecretFromKeyAgreement(with: other)
        return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("UniOTP/approval/v1".utf8),
                                              sharedInfo: Data(id.utf8), outputByteCount: 32)
    }

    static func approve(_ request: Approval, session: String, recovery: String) async throws {
        let client = try VaultClient(recoveryKey: recovery)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let key = try wrappingKey(ephemeral, peer: request.publicKey, id: request.id)
        guard let raw = Data(base64Encoded: recovery),
              let box = try AES.GCM.seal(raw, using: key, authenticating: Data(request.id.utf8)).combined
        else { throw VaultClient.Failure.invalidKey }
        let envelope = ephemeral.publicKey.x963Representation + box
        let _: Empty = try await post("approve", ["id": request.id, "auth": client.token,
                                                  "envelope": envelope.base64EncodedString()], session: session)
    }

    struct Device {
        let id: String
        private let key: P256.KeyAgreement.PrivateKey
        var code: String { AccountLogin.fingerprint(key.publicKey.x963Representation) }

        init(session: String) async throws {
            let key = P256.KeyAgreement.PrivateKey()
            let message = ["publicKey": key.publicKey.x963Representation.base64EncodedString()]
            let reply: RequestID = try await AccountLogin.post("request", message, session: session)
            self.id = reply.id
            self.key = key
        }

        func receive(session: String) async throws -> String? {
            let reply: Delivery = try await AccountLogin.post("receive", ["id": id], session: session)
            guard let blob = reply.envelope else { return nil }
            guard blob.count == 125 else { throw VaultClient.Failure.invalidResponse }
            let wrap = try AccountLogin.wrappingKey(key, peer: blob.prefix(65), id: id)
            let box = try AES.GCM.SealedBox(combined: blob.dropFirst(65))
            let raw = try AES.GCM.open(box, using: wrap, authenticating: Data(id.utf8))
            return raw.base64EncodedString()
        }
    }
}
