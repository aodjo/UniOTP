//
//  AccountListView.swift
//  UniOTP
//
//  Main screen: the list of OTP accounts with live codes.
//

import SwiftUI
import SwiftData

struct AccountListView: View {
    @Environment(\.scenePhase) private var scenePhase
    private let vault = AccountVault.shared
    private var accounts: [OTPAccount] { vault.linked ? vault.rows : [] }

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
            .navigationTitle("UniOTP")
            .task(id: scenePhase) {
                if scenePhase == .active { await vault.refreshWhileVisible() }
            }
            .refreshable {
                if vault.active { await vault.refresh() }
            }
            .alert("Couldn’t save changes. Try again.", isPresented: $showingSaveError) {
                Button("OK", role: .cancel) {}
            }
            .toolbar {
                #if os(iOS)
                if vault.active && (vault.failure != nil || accounts.isEmpty) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { Task { await vault.refresh() } } label: {
                            Label("보관함 동기화", systemImage: "arrow.clockwise")
                        }.disabled(vault.refreshing)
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
                        Label("Add Verification Code", systemImage: "plus")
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
        .modifier(DeviceApprovalPrompt(enabled: !showingSettings && !showingAddSheet && !showingDeleteAlert && !showingSaveError,
                                       checkUpdates: true))
    }

    private var accountList: some View {
        accountRows
            .alert(
                "Delete Verification Code",
                isPresented: $showingDeleteAlert,
                presenting: accountToDelete
            ) { account in
                Button("Delete", role: .destructive) {
                    deleteAccount(account)
                }
                Button("Cancel", role: .cancel) {}
            } message: { account in
                Text("Delete the verification code for \(account.displayName)?")
            }
    }

    private var accountRows: some View {
        #if os(iOS)
        let rows = accounts
        return MobileAccountRows(
            rows: rows,
            canReorder: rows.count > 1 && rows.allSatisfy { $0.vaultSecret != nil },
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
                    .disabled(account.vaultSecret == nil)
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
            Label("No Verification Codes Yet", systemImage: "lock.shield")
        } description: {
            Text("Scan a QR code or enter a secret key.")
        } actions: {
            Button {
                showingAddSheet = true
            } label: {
                Label("Add Verification Code", systemImage: "plus")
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
        guard account.vaultSecret != nil else { return }
        do {
            try withAnimation(.smooth(duration: 0.35)) {
                try vault.remove(account)
            }
        } catch {
            showingSaveError = true
        }
    }

    #if !os(iOS)
    private func promptDelete(at offsets: IndexSet) {
        let accounts = self.accounts
        guard let index = offsets.first, accounts.indices.contains(index),
              accounts[index].vaultSecret != nil else { return }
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
              reordered.allSatisfy({ $0.vaultSecret != nil }) else { return false }
        do {
            try vault.reorder(reordered)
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
