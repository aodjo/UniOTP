import CloudKit
import Combine
import CoreData
import Foundation
import Observation
import OSLog
#if os(macOS)
import AppKit
import Security

@MainActor
final class DesktopSyncDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Receive silent changes for the existing private database subscription.
        NSApp.registerForRemoteNotifications()
        CloudAccountUpdates.shared.refresh()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        CloudAccountUpdates.shared.refresh()
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return }
        CloudAccountUpdates.shared.refresh()
    }
}

#elseif os(iOS)
import UIKit

@MainActor
final class MobileSyncDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return .noData }
        let updates = CloudAccountUpdates.shared
        let before = updates.revision
        await updates.refreshAndWait()
        if updates.failed { return .failed }
        return before == updates.revision ? .noData : .newData
    }
}
#endif

/// SwiftData owns all writes. While the system defers a zone import, show the
/// private CloudKit changes in memory without creating duplicate local rows.
@MainActor
@Observable
final class CloudAccountUpdates {
    static let shared = CloudAccountUpdates()
    private static let log = Logger(subsystem: "dev.junx.UniOTP", category: "AccountRefresh")
    private static let zone = CKRecordZone.ID(zoneName: "com.apple.coredata.cloudkit.zone",
                                               ownerName: CKCurrentUserDefaultName)
    private var preview = AccountPreview()
    private(set) var refreshing = false
    private(set) var failed = false
    @ObservationIgnored private var token: CKServerChangeToken?
    private(set) var revision = 0
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var needsRead = false
    @ObservationIgnored private var nextRead = ContinuousClock.now
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var retryAfter = Date.distantPast
    @ObservationIgnored private var observers = Set<AnyCancellable>()

    private init() {
        let center = NotificationCenter.default
        center.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)
            .filter { notification in
                let key = NSPersistentCloudKitContainer.eventNotificationUserInfoKey
                guard let event = notification.userInfo?[key] as? NSPersistentCloudKitContainer.Event
                else { return false }
                return event.type == .import && event.endDate != nil && event.succeeded
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        center.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reset()
                self?.refresh()
            }
            .store(in: &observers)
    }

    func visible(_ local: [OTPAccount]) -> [OTPAccount] {
        AppleVault.shared.active ? AppleVault.shared.rows : preview.visible(local)
    }

    func deletedLocally(_ id: String) {
        preview.locallyDeleted.insert(id)
        preview.localOrder = nil
    }

    // SwiftUI cancels the task when the list disappears or locks.
    func refreshWhileVisible() async {
        while !Task.isCancelled {
            if AppleVault.shared.active { await AppleVault.shared.refresh() }
            else { await refreshAndWait() }
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
        }
    }

    func reorderedLocally(_ accounts: [OTPAccount]) {
        preview.noteLocalOrder(accounts)
    }

    private func reset() {
        pending?.cancel()
        pending = nil
        needsRead = false
        refreshing = false
        generation += 1
        failures = 0
        token = nil
        preview = AccountPreview()
        retryAfter = .distantPast
    }

    /// Coalesce bursts of push, lifecycle and SwiftData events into a single
    /// trailing read without dropping a notification during an in-flight fetch.
    func refresh() {
        guard Date() >= retryAfter else { return }
        if pending != nil {
            if refreshing { needsRead = true }
            return
        }
        let epoch = generation
        pending = Task {
            defer {
                if epoch == generation {
                    refreshing = false
                    pending = nil
                }
            }
            repeat {
                try? await Task.sleep(until: nextRead, clock: .continuous)
                guard !Task.isCancelled, epoch == generation, Date() >= retryAfter else { return }
                needsRead = false
                nextRead = .now + .seconds(1)
                refreshing = true
                await readChanges(epoch: epoch)
                guard epoch == generation else { return }
                refreshing = false
            } while needsRead
        }
    }

    func refreshAndWait() async {
        refresh()
        await pending?.value
    }

    private func readChanges(epoch: Int) async {
        #if os(macOS)
        // An ad-hoc Mac build has no iCloud entitlements.
        guard let task = SecTaskCreateFromSelf(nil),
              let containers = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String], containers.contains("iCloud.dev.junx.UniOTP") else { return }
        #endif
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        do {
            let database = CKContainer(identifier: "iCloud.dev.junx.UniOTP").privateCloudDatabase
            do {
                try await fetch(database, since: token, epoch: epoch)
            } catch let error as CKError where error.code == .changeTokenExpired && epoch == generation {
                try await fetch(database, since: nil, epoch: epoch)
            }
            guard epoch == generation else { return }
            failed = false
            failures = 0
        } catch {
            guard epoch == generation else { return }
            let ckError = error as? CKError
            if ckError?.code == .notAuthenticated || ckError?.code == .zoneNotFound { reset() }
            failures = min(failures + 1, 6)
            retryAfter = Date().addingTimeInterval(max(ckError?.retryAfterSeconds ?? 0, Double(1 << failures)))
            failed = true
            Self.log.error("CloudKit read failed, code \((error as NSError).code, privacy: .public)")
        }
    }

    private func fetch(_ database: CKDatabase, since start: CKServerChangeToken?, epoch: Int) async throws {
        var changes = 0
        var cursor = start
        var records = start == nil ? [:] : preview.records
        repeat {
            let page = try await database.recordZoneChanges(
                inZoneWith: Self.zone, since: cursor,
                desiredKeys: ["CD_secretID", "CD_issuer", "CD_account", "CD_algorithmRaw",
                              "CD_period", "CD_digits", "CD_sortIndex", "CD_createdAt"]
            )
            guard epoch == generation else { return }
            changes += page.modificationResultsByID.count + page.deletions.count
            for (id, result) in page.modificationResultsByID {
                let record = try result.get().record
                if let account = AccountPreview.decode(record) {
                    records[id.recordName] = account
                }
            }
            for deletion in page.deletions { records.removeValue(forKey: deletion.recordID.recordName) }
            cursor = page.changeToken
            if !page.moreComing { break }
        } while true
        // Commit a complete page sequence only. Never remove records on a failed request.
        if start == nil || changes > 0 {
            preview.replace(with: records)
            revision += 1
        }
        token = cursor
        #if DEBUG
        Self.log.info("CloudKit read completed, changes: \(changes, privacy: .public)")
        #endif
    }
}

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
