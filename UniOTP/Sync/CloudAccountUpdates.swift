import Foundation
import CloudKit

// Legacy record decoder retained for compatibility with the import tests.
@MainActor
struct AccountPreview {
    private(set) var records: [String: OTPAccount] = [:]
    private var removed = Set<String>()
    var locallyDeleted = Set<String>()
    var localOrder: [String]?

    mutating func noteLocalOrder(_ accounts: [OTPAccount]) {
        let ids = accounts.map(\.secretID)
        // Reverting a drag to the order already in iCloud may produce no
        // subsequent export. Do not leave a permanent local override.
        localOrder = matches(ids, in: records) ? nil : ids
    }

    private func matches(_ ids: [String], in snapshot: [String: OTPAccount]) -> Bool {
        let positions = Dictionary(snapshot.values.map { ($0.secretID, $0.sortIndex) }, uniquingKeysWith: min)
        return ids.enumerated().allSatisfy { positions[$0.element] == $0.offset }
    }

    static func decode(_ record: CKRecord) -> OTPAccount? {
        guard record.recordType == "CD_OTPAccount",
              let id = record["CD_secretID"] as? String, UUID(uuidString: id) != nil,
              let issuer = record["CD_issuer"] as? String, let account = record["CD_account"] as? String,
              let raw = record["CD_algorithmRaw"] as? String, let algorithm = OTPAlgorithm(rawValue: raw),
              let digits = record["CD_digits"] as? Int, (1...9).contains(digits),
              let period = record["CD_period"] as? Int, period > 0,
              let index = record["CD_sortIndex"] as? Int else { return nil }
        return OTPAccount(issuer: issuer, account: account, secretID: id, algorithm: algorithm,
                          digits: digits, period: period, sortIndex: index,
                          createdAt: record["CD_createdAt"] as? Date ?? .distantPast)
    }

    mutating func replace(with next: [String: OTPAccount]) {
        // Absence on the initial read is not evidence of a deletion. A Mac-only
        // account might still be awaiting its first export.
        removed.formUnion(records.values.map(\.secretID))
        removed.subtract(next.values.map(\.secretID))
        if let localOrder {
            // Two peers can reorder before the next read. The server may
            // coalesce changes and never return our exact intermediate order.
            let orderChanged = next.contains { key, account in
                guard let previous = records[key] else { return false }
                return previous.sortIndex != account.sortIndex
            }
            if orderChanged || !removed.isDisjoint(with: localOrder) || matches(localOrder, in: next) {
                self.localOrder = nil
            }
        }
        records = next
    }

    func visible(_ local: [OTPAccount]) -> [OTPAccount] {
        let remote = Dictionary(records.values.map { ($0.secretID, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        var result = local.filter { !removed.contains($0.secretID) && seen.insert($0.secretID).inserted }
        for (id, account) in remote where !seen.contains(id) && !locallyDeleted.contains(id) {
            result.append(account)
        }
        func position(_ account: OTPAccount) -> Int {
            if localOrder != nil { return account.sortIndex }
            return remote[account.secretID]?.sortIndex ?? account.sortIndex
        }
        return result.sorted {
            if position($0) != position($1) { return position($0) < position($1) }
            return $0.createdAt < $1.createdAt
        }
    }
}
