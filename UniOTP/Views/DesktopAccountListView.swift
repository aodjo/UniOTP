//
//  DesktopAccountListView.swift
//  UniOTP
//
//  The Mac's main window: a selectable list of OTP accounts with live codes,
//  a real toolbar, and the keyboard commands a desktop app is expected to have.
//

#if os(macOS)
import SwiftUI
import SwiftData

struct DesktopAccountListView: View {
    /// Owned by the app so the File ▸ New Verification Code command can open the sheet.
    @Binding var showingAddSheet: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let vault = AccountVault.shared
    private var accounts: [OTPAccount] { vault.linked ? vault.rows : [] }

    @State private var copier = CodeCopier()
    @State private var selection: PersistentIdentifier?
    @State private var accountToDelete: OTPAccount?
    @State private var showingDeleteAlert = false
    @State private var showingSaveError = false

    private var selectedAccount: OTPAccount? {
        accounts.first { $0.persistentModelID == selection }
    }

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
            .alert("Couldn’t save changes. Try again.", isPresented: $showingSaveError) {
                Button("OK", role: .cancel) {}
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await vault.refreshWhileVisible() }
            }
            .toolbar {
                if vault.active {
                    ToolbarItem(placement: .primaryAction) {
                        Button { Task { await vault.refresh() } } label: {
                            Label("보관함 동기화", systemImage: "arrow.clockwise")
                        }
                        .disabled(vault.refreshing)
                        .keyboardShortcut("r", modifiers: .command)
                        .help(vault.failure ?? "보관함 동기화")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Verification Code", systemImage: "plus")
                    }
                    .help("Add Verification Code")
                }
                ToolbarItem(placement: .primaryAction) {
                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .help("Settings")
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AddAccountView()
                    .frame(minWidth: 520, minHeight: 660)
            }
            .overlay(alignment: .bottom) {
                ZStack {
                    if copier.copiedAccountID != nil {
                        copiedToast
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: copier.copiedAccountID != nil)
                .allowsHitTesting(false)
            }
            .background(copyCommand)
        }
        .modifier(DeviceApprovalPrompt(enabled: !showingAddSheet && !showingDeleteAlert && !showingSaveError,
                                       checkUpdates: true))
    }

    private var accountList: some View {
        let rows = accounts
        return DesktopAccountRows(
            rows: rows,
            selection: $selection,
            canReorder: rows.count > 1 && rows.allSatisfy { $0.vaultSecret != nil },
            move: reorderAccount
        ) { account in
            AccountRowView(
                account: account,
                isCopied: copier.isCopied(account),
                isOnSelectionFill: selection == account.persistentModelID
            ) { code in
                selection = account.persistentModelID
                copier.copy(code, for: account)
            }
            .contextMenu {
                Button {
                    copier.copy(account.code(), for: account)
                } label: {
                    Label("Copy Code", systemImage: "doc.on.doc")
                }
                Divider()
                Button(role: .destructive) {
                    promptDelete(account)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(account.vaultSecret == nil)
            }
        }
        .onDeleteCommand {
            guard let selectedAccount else { return }
            promptDelete(selectedAccount)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: rows.map(\.persistentModelID))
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

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Verification Codes Yet", systemImage: "lock.shield")
        } description: {
            Text("Open a QR code image or enter a secret key.")
        } actions: {
            Button {
                showingAddSheet = true
            } label: {
                Label("Add Verification Code", systemImage: "plus")
            }
            .buttonStyle(.glassProminent)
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

    /// ⌘C copies the selected account's code, going through `CodeCopier` so the
    /// clipboard still clears itself on schedule.
    private var copyCommand: some View {
        Button {
            guard let selectedAccount else { return }
            copier.copy(selectedAccount.code(), for: selectedAccount)
        } label: {
            EmptyView()
        }
        .keyboardShortcut("c", modifiers: .command)
        .disabled(selectedAccount == nil)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func promptDelete(_ account: OTPAccount) {
        guard account.vaultSecret != nil else { return }
        accountToDelete = account
        showingDeleteAlert = true
    }

    private func deleteAccount(_ account: OTPAccount) {
        let selected = selection == account.persistentModelID
        do {
            try withAnimation(.smooth(duration: 0.35)) {
                try vault.remove(account)
            }
            if selected { selection = nil }
        } catch {
            showingSaveError = true
        }
    }

    private func reorderAccount(_ original: [PersistentIdentifier], from source: Int, to destination: Int) {
        // A sync update may have reordered the rows during the drag.
        var reordered = accounts
        guard reordered.map(\.persistentModelID) == original,
              reordered.allSatisfy({ $0.vaultSecret != nil }),
              source != destination else { return }

        reordered.move(fromOffsets: IndexSet(integer: source),
                       toOffset: destination > source ? destination + 1 : destination)
        do {
            try vault.reorder(reordered)
        } catch {
            showingSaveError = true
        }
    }
}

#Preview {
    DesktopAccountListView(showingAddSheet: .constant(false))
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
#endif
