import Foundation

@main
struct Interop {
    static func main() async throws {
        guard let key = readLine(), let action = readLine() else { throw VaultClient.Failure.invalidKey }
        let client = try VaultClient(recoveryKey: key)
        let account = VaultDocument.Account(
            id: UUID(), issuer: "UniOTP Test", account: "interop", secret: Data("test-only".utf8),
            algorithm: "SHA256", digits: 6, period: 30, createdAtMs: 1_700_000_000_000
        )
        let doc = VaultDocument(accounts: [account])
        switch action {
        case "create":
            guard let invite = readLine() else { throw VaultClient.Failure.invalidKey }
            let rev = try await client.create(doc, invite: invite)
            guard rev == 1, try await client.fetch()?.document == doc,
                  try await client.fetch(after: rev) == nil else { throw VaultClient.Failure.invalidResponse }
        case "update":
            guard let newer = try await client.fetch(after: 1), newer.revision == 2,
                  newer.document.accounts.first?.account == "other device" else {
                throw VaultClient.Failure.invalidResponse
            }
            do {
                _ = try await client.update(doc, replacing: 1)
                throw VaultClient.Failure.invalidResponse
            } catch VaultClient.Failure.conflict {}
            guard try await client.update(newer.document, replacing: 2) == 3 else {
                throw VaultClient.Failure.invalidResponse
            }
            try await client.delete(revision: 3)
        default: throw VaultClient.Failure.invalidResponse
        }
    }
}
