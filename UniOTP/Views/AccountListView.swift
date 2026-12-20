//
//  AccountListView.swift
//  UniOTP
//
//  Main screen: the list of OTP accounts with live codes.
//

import SwiftUI
import SwiftData

struct AccountListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \OTPAccount.sortIndex) private var storedAccounts: [OTPAccount]
    private let vault = AppleVault.shared
    private let updates = CloudAccountUpdates.shared
    private var accounts: [OTPAccount] { updates.visible(storedAccounts) }

    @State private var showingAddSheet = false
    @State private var copiedAccountID: PersistentIdentifier?
    @State private var copyResetTask: Task<Void, Never>?
    @State private var clipboardClearTask: Task<Void, Never>?
    @State private var accountToDelete: OTPAccount?
    @State private var showingDeleteAlert = false
    @State private var showingSaveError = false
    @State private var showingSettings = false

    @AppStorage(AppSettings.clearsClipboardKey)
    private var clearsClipboardAutomatically = true

    @AppStorage(AppSettings.clipboardClearDelayKey)
    private var clipboardClearDelay = AppSettings.defaultClipboardClearDelay

    var body: some View {
        NavigationStack {
            Group {
                if accounts.isEmpty {
                    emptyState
                } else {
                    accountList
                }
            }
            .navigationTitle(vault.active ? "UniOTP · Apple" : "UniOTP")
            .task(id: scenePhase) {
                if scenePhase == .active { await updates.refreshWhileVisible() }
            }
            .refreshable {
                if vault.active { await vault.refresh() }
                else { await updates.refreshAndWait() }
            }
            .alert("Couldn’t save changes. Try again.", isPresented: $showingSaveError) {
                Button("OK", role: .cancel) {}
            }
            .toolbar {
                #if os(iOS)
                if (vault.active ? vault.failure != nil : updates.failed) || accounts.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            if vault.active { Task { await vault.refresh() } }
                            else { updates.refresh() }
                        } label: {
                            if vault.active {
                                Label("보관함 동기화", systemImage: vault.failure == nil ? "arrow.clockwise" : "icloud.slash")
                            } else {
                                Label("Refresh from iCloud", systemImage: updates.failed ? "icloud.slash" : "arrow.clockwise")
                            }
                        }
                        .disabled(vault.active ? vault.refreshing : updates.refreshing)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Account", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AddAccountView()
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .overlay(alignment: .bottom) {
                if copiedAccountID != nil {
                    copiedToast
                }
            }
        }
    }

    private var accountList: some View {
        accountRows
            .alert(
                "Delete Account",
                isPresented: $showingDeleteAlert,
                presenting: accountToDelete
            ) { account in
                Button("Delete", role: .destructive) {
                    deleteAccount(account)
                }
                Button("Cancel", role: .cancel) {}
            } message: { account in
                Text("Are you sure you want to delete the account for \(account.displayName)?")
            }
    }

    private var accountRows: some View {
        #if os(iOS)
        let rows = accounts
        return MobileAccountRows(
            rows: rows,
            canReorder: rows.count > 1 && rows.allSatisfy { vault.active ? $0.vaultSecret != nil : $0.modelContext === modelContext },
            copy: copy,
            delete: { account in
                accountToDelete = account
                showingDeleteAlert = true
            },
            saveOrder: saveOrder
        )
        #else
        List {
            ForEach(accounts) { account in
                AccountRowView(account: account) { code in
                    copy(code, for: account)
                }
                .draggable(account.secretID)
                .dropDestination(for: String.self) { draggedIDs, _ in
                    guard let draggedID = draggedIDs.first else { return false }
                    return reorderAccount(withID: draggedID, relativeTo: account)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button {
                        accountToDelete = account
                        showingDeleteAlert = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .tint(.red)
                    .disabled(account.modelContext == nil && account.vaultSecret == nil)
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button {
                        copy(account.code(), for: account)
                    } label: {
                        Label("Copy Code", systemImage: "doc.on.doc")
                    }
                    .tint(.blue)
                }
            }
            .onDelete(perform: promptDelete)
            .onMove(perform: moveAccounts)
        }
        .animation(.smooth(duration: 0.35), value: accounts.map(\.persistentModelID))
        #endif
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Accounts", systemImage: "lock.shield")
        } description: {
            Text("Add your first account to start generating verification codes.")
        } actions: {
            Button {
                showingAddSheet = true
            } label: {
                Label("Add Account", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var copiedToast: some View {
        Label("Copied", systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.thinMaterial, in: Capsule())
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func copy(_ code: String, for account: OTPAccount) {
        let clipboardChangeCount = Clipboard.copy(code)
        withAnimation {
            copiedAccountID = account.persistentModelID
        }
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            withAnimation {
                copiedAccountID = nil
            }
        }
        scheduleClipboardClear(changeCount: clipboardChangeCount)
    }

    private func scheduleClipboardClear(changeCount: Int) {
        clipboardClearTask?.cancel()
        guard clearsClipboardAutomatically else { return }

        let delay = clipboardClearDelay
        clipboardClearTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            Clipboard.clear(ifUnchanged: changeCount)
        }
    }

    private func deleteAccount(_ account: OTPAccount) {
        guard account.modelContext === modelContext || account.vaultSecret != nil else { return }
        let id = account.secretID
        do {
            try withAnimation(.smooth(duration: 0.35)) {
                if account.vaultSecret != nil { try vault.remove(account) }
                else if !vault.active { try account.deleteAndSave(in: modelContext) }
            }
            if !vault.active { updates.deletedLocally(id) }
        } catch {
            showingSaveError = true
        }
    }

    #if !os(iOS)
    private func promptDelete(at offsets: IndexSet) {
        let accounts = self.accounts
        guard let index = offsets.first, accounts.indices.contains(index),
              accounts[index].modelContext != nil else { return }
        accountToDelete = accounts[index]
        showingDeleteAlert = true
    }

    private func moveAccounts(from source: IndexSet, to destination: Int) {
        var reordered = accounts
        guard source.allSatisfy({ reordered.indices.contains($0) }),
              (0...reordered.count).contains(destination) else { return }
        reordered.move(fromOffsets: source, toOffset: destination)
        _ = saveOrder(accounts, reordered)
    }

    private func reorderAccount(withID draggedID: String, relativeTo target: OTPAccount) -> Bool {
        let accounts = self.accounts
        guard let sourceIndex = accounts.firstIndex(where: { $0.secretID == draggedID }),
              let targetIndex = accounts.firstIndex(where: { $0 === target }),
              sourceIndex != targetIndex else {
            return false
        }

        var reordered = accounts
        let destination = targetIndex > sourceIndex ? targetIndex + 1 : targetIndex
        reordered.move(fromOffsets: IndexSet(integer: sourceIndex), toOffset: destination)
        return saveOrder(accounts, reordered)
    }
    #endif

    private func saveOrder(_ original: [OTPAccount], _ reordered: [OTPAccount]) -> Bool {
        // Do not overwrite a remote change that arrived while the row was lifted.
        guard accounts.map(\.persistentModelID) == original.map(\.persistentModelID),
              reordered.allSatisfy({ vault.active ? $0.vaultSecret != nil : $0.modelContext === modelContext }) else { return false }
        do {
            if vault.active {
                try vault.reorder(reordered)
            } else {
                try OTPAccount.saveOrder(reordered, in: modelContext)
                updates.reorderedLocally(reordered)
            }
            return true
        } catch {
            showingSaveError = true
            return false
        }
    }
}

#Preview {
    AccountListView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
