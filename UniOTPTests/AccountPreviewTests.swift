import CloudKit
import Foundation
import SwiftData
import Testing
@testable import UniOTP

@MainActor
struct AccountPreviewTests {
    private func row(_ index: Int, id: String = UUID().uuidString) -> OTPAccount {
        OTPAccount(issuer: "Test", account: "", secretID: id, sortIndex: index)
    }

    @Test func previewHandsOffToLocalStoreWithoutInserting() throws {
        let store = try ModelContainer(for: OTPAccount.self, configurations:
            ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = store.mainContext
        var preview = AccountPreview()
        let remote = row(0)
        preview.replace(with: ["a": remote])
        #expect(preview.visible([]).first === remote)
        #expect(remote.modelContext == nil)
        #expect(try context.fetchCount(FetchDescriptor<OTPAccount>()) == 0)
        let imported = row(0, id: remote.secretID)
        context.insert(imported)
        try context.save()
        let rows = preview.visible([imported])
        #expect(rows.count == 1)
        #expect(rows.first === imported)
    }

    @Test func onlyConfirmedDeletionsHideLocalRows() {
        var preview = AccountPreview()
        let first = row(0), offline = row(1)
        preview.replace(with: ["a": first])
        #expect(preview.visible([first, offline]).count == 2)
        preview.replace(with: [:])
        #expect(preview.visible([first, offline]).map(\.secretID) == [offline.secretID])
        preview.locallyDeleted.insert(first.secretID)
        preview.replace(with: ["a": first])
        #expect(preview.visible([offline]).map(\.secretID) == [offline.secretID])
    }

    @Test func remoteOrderAndLocalEditsConverge() throws {
        let store = try ModelContainer(for: OTPAccount.self, configurations:
            ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = store.mainContext
        let a = row(0), b = row(1)
        context.insert(a)
        context.insert(b)
        try context.save()
        var preview = AccountPreview()
        preview.replace(with: ["a": row(1, id: a.secretID), "b": row(0, id: b.secretID)])
        #expect(preview.visible([a,b]).first === b)
        #expect(a.sortIndex == 0 && !context.hasChanges)
        preview.localOrder = [a.secretID, b.secretID]
        #expect(preview.visible([a,b]).first === a)
        preview.replace(with: ["a": row(0, id: a.secretID), "b": row(1, id: b.secretID)])
        #expect(preview.localOrder == nil)
        try OTPAccount.saveOrder([b,a], in: context)
        #expect(!context.hasChanges)
        #expect(b.sortIndex == 0 && a.sortIndex == 1)
    }

    @Test func coalescedRemoteOrderReplacesPendingDrag() {
        let a = row(0), b = row(1), c = row(2)
        var preview = AccountPreview()
        let initial = ["a": row(0, id: a.secretID), "b": row(1, id: b.secretID), "c": row(2, id: c.secretID)]
        preview.replace(with: initial)
        preview.noteLocalOrder([b, a, c])
        preview.replace(with: initial)
        #expect(preview.localOrder != nil)
        preview.noteLocalOrder([a, b, c])
        #expect(preview.localOrder == nil)
        preview.noteLocalOrder([b, a, c])
        preview.replace(with: ["a": row(1, id: a.secretID), "b": row(2, id: b.secretID),
                               "c": row(0, id: c.secretID)])
        #expect(preview.localOrder == nil)
        #expect(preview.visible([a, b, c]).map(\.secretID) == [c.secretID, a.secretID, b.secretID])
    }

    @Test func additionAndDeletionAreSavedBeforeReturning() throws {
        let store = try ModelContainer(for: OTPAccount.self, configurations:
            ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = store.mainContext
        let account = try OTPAccount.create(secret: Data([1, 2, 3]), issuer: "Test", account: "", in: context)
        let id = account.secretID
        defer { KeychainStore.delete(id: id) }
        #expect(!context.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<OTPAccount>()) == 1)
        try account.deleteAndSave(in: context)
        #expect(!context.hasChanges)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<OTPAccount>()) == 0)
        #expect(KeychainStore.load(id: id) == nil)
    }

    @Test func invalidOrIncompleteRecordsAreIgnored() {
        let record = CKRecord(recordType: "CD_OTPAccount")
        #expect(AccountPreview.decode(record) == nil)
        record["CD_secretID"] = UUID().uuidString
        record["CD_issuer"] = "Test"
        record["CD_account"] = ""
        record["CD_algorithmRaw"] = "SHA256"
        record["CD_period"] = 30
        record["CD_digits"] = 8
        record["CD_sortIndex"] = 2
        #expect(AccountPreview.decode(record)?.algorithm == .sha256)
        record["CD_period"] = 0
        #expect(AccountPreview.decode(record) == nil)
    }
}
