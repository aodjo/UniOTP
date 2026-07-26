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

    var body: some View {
        VStack(spacing: 0) {
            DesktopWindowHeader()

            Group {
                if accounts.isEmpty {
                    emptyState
                } else {
                    accountList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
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

    private var accountList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(accounts) { account in
                    AccountRowView(account: account) { code in
                        copy(code, for: account)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(
                        .thinMaterial,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.primary.opacity(0.08))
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
            .padding(12)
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
        Clipboard.copy(code)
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

struct DesktopWindowHeader: View {
    var body: some View {
        ZStack {
            Text("UniOTP")
                .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(.ultraThinMaterial)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

#Preview {
    DesktopAccountListView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
#endif
