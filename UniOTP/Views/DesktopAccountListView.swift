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
    /// Owned by the app so the File ▸ New Account command can open the sheet.
    @Binding var showingAddSheet: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \OTPAccount.sortIndex) private var storedAccounts: [OTPAccount]
    private let updates = CloudAccountUpdates.shared
    private var accounts: [OTPAccount] { updates.visible(storedAccounts) }

    @State private var copier = CodeCopier()
    @State private var selection: PersistentIdentifier?
    @State private var accountToDelete: OTPAccount?
    @State private var showingDeleteAlert = false
    @State private var showingSaveError = false
    @State private var targetID: String?
    @State private var draggingID: String?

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
                if scenePhase == .active { await updates.refreshWhileVisible() }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        updates.refresh()
                    } label: {
                        Label("Refresh from iCloud", systemImage: updates.failed ? "icloud.slash" : "arrow.clockwise")
                    }
                    .disabled(updates.refreshing)
                    .keyboardShortcut("r", modifiers: .command)
                    .help(updates.failed ? "iCloud unavailable. Try again." : "Refresh from iCloud")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Label("Add Account", systemImage: "plus")
                    }
                    .help("Add Account")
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
                if copier.copiedAccountID != nil {
                    copiedToast
                }
            }
            .animation(.smooth(duration: 0.25), value: copier.copiedAccountID)
            .background(copyCommand)
        }
    }

    private var accountList: some View {
        let rows = accounts
        return List(selection: $selection) {
            ForEach(rows) { account in
                AccountRowView(
                    account: account,
                    isCopied: copier.isCopied(account),
                    isOnSelectionFill: selection == account.persistentModelID
                ) { code in
                    copier.copy(code, for: account)
                }
                .tag(account.persistentModelID)
                .modifier(AccountDragSource(account: account))
                .onDragSessionUpdated { session in
                    switch session.phase {
                    case .initial, .active: draggingID = account.secretID
                    case .ended, .dataTransferCompleted:
                        draggingID = nil
                        targetID = nil
                    default: break
                    }
                }
                .dropDestination(for: String.self, action: { ids, _ in
                    guard let id = ids.first else { return false }
                    return reorderAccount(withID: id, relativeTo: account)
                }, isTargeted: { isTarget in
                    if isTarget { targetID = account.secretID }
                    else if targetID == account.secretID { targetID = nil }
                })
                .overlay {
                    if targetID == account.secretID,
                       let source = rows.firstIndex(where: { $0.secretID == draggingID }),
                       let index = rows.firstIndex(where: { $0 === account }), index != source {
                        Capsule().fill(Color.accentColor)
                            .frame(height: 3)
                            .frame(maxHeight: .infinity, alignment: index > source ? .bottom : .top)
                            .allowsHitTesting(false)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: targetID)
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
                    .disabled(account.modelContext == nil)
                }
            }
        }
        .onDeleteCommand {
            guard let selectedAccount else { return }
            promptDelete(selectedAccount)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: rows.map(\.persistentModelID))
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
        guard account.modelContext != nil else { return }
        accountToDelete = account
        showingDeleteAlert = true
    }

    private func deleteAccount(_ account: OTPAccount) {
        let id = account.secretID
        let selected = selection == account.persistentModelID
        do {
            try withAnimation(.smooth(duration: 0.35)) {
                try account.deleteAndSave(in: modelContext)
            }
            if selected { selection = nil }
            updates.deletedLocally(id)
        } catch {
            showingSaveError = true
        }
    }

    private func reorderAccount(withID id: String, relativeTo target: OTPAccount) -> Bool {
        // A CloudKit update may have reordered the rows during the drag.
        var reordered = accounts
        guard reordered.allSatisfy({ $0.modelContext === modelContext }),
              let source = reordered.firstIndex(where: { $0.secretID == id }),
              let destination = reordered.firstIndex(where: { $0.secretID == target.secretID }),
              source != destination else { return false }

        reordered.move(fromOffsets: IndexSet(integer: source),
                       toOffset: destination > source ? destination + 1 : destination)
        do {
            try OTPAccount.saveOrder(reordered, in: modelContext)
            updates.reorderedLocally(reordered)
            return true
        } catch {
            showingSaveError = true
            return false
        }
    }
}

private struct AccountDragSource: ViewModifier {
    let account: OTPAccount
    @State private var rowSize: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { rowSize = $0 }
            .draggable(account.secretID) {
                AccountRowView(account: account) { _ in }
                    .frame(width: rowSize.width, height: rowSize.height)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 13))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
                    }
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.2), radius: 7, y: 3)
                    .padding(10)
            }
            .dragConfiguration(.init(
                operationsWithinApp: .init(allowMove: true),
                operationsOutsideApp: .init(allowCopy: false)
            ))
    }
}

#Preview {
    DesktopAccountListView(showingAddSheet: .constant(false))
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
#endif
