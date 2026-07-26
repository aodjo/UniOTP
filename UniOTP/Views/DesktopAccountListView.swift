//
//  DesktopAccountListView.swift
//  UniOTP
//
//  A compact, single-column macOS layout for OTP accounts.
//

#if os(macOS)
import SwiftUI
import SwiftData

struct DesktopAccountListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]

    @State private var showingAddSheet = false
    @State private var accountToDelete: OTPAccount?
    @State private var showingDeleteAlert = false
    @State private var copiedAccountID: PersistentIdentifier?
    @State private var copyResetTask: Task<Void, Never>?
    @State private var clipboardClearTask: Task<Void, Never>?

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
            .sheet(isPresented: $showingAddSheet) {
                AddAccountView()
                    .frame(minWidth: 340, minHeight: 560)
            }
            .overlay(alignment: .bottom) {
                if copiedAccountID != nil {
                    copiedToast
                }
            }
        }
    }

    private var accountList: some View {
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
                .contextMenu {
                    Button {
                        copy(account.code(), for: account)
                    } label: {
                        Label("Copy Code", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        promptDelete(account)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .animation(.smooth(duration: 0.35), value: accounts.map(\.persistentModelID))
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

    private func promptDelete(_ account: OTPAccount) {
        accountToDelete = account
        showingDeleteAlert = true
    }

    private func deleteAccount(_ account: OTPAccount) {
        account.removeSecret()
        withAnimation(.smooth(duration: 0.35)) {
            modelContext.delete(account)
        }
    }

    private func reorderAccount(withID draggedID: String, relativeTo target: OTPAccount) -> Bool {
        guard let sourceIndex = accounts.firstIndex(where: { $0.secretID == draggedID }),
              let targetIndex = accounts.firstIndex(where: { $0 === target }),
              sourceIndex != targetIndex else {
            return false
        }

        var reordered = accounts
        let destination = targetIndex > sourceIndex ? targetIndex + 1 : targetIndex
        reordered.move(fromOffsets: IndexSet(integer: sourceIndex), toOffset: destination)
        for (index, account) in reordered.enumerated() {
            account.sortIndex = index
        }
        return true
    }
}

#Preview {
    DesktopAccountListView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
#endif
