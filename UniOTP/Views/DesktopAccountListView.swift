//
//  DesktopAccountListView.swift
//  UniOTP
//
//  A macOS-specific two-column layout for browsing and using OTP accounts.
//

#if os(macOS)
import SwiftUI
import SwiftData

struct DesktopAccountListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]

    @State private var selectedAccountID: PersistentIdentifier?
    @State private var showingAddSheet = false
    @State private var accountToDelete: OTPAccount?
    @State private var showingDeleteAlert = false
    @State private var copiedAccountID: PersistentIdentifier?
    @State private var copyResetTask: Task<Void, Never>?

    private var selectedAccount: OTPAccount? {
        accounts.first { $0.persistentModelID == selectedAccountID }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 360)
        } detail: {
            detail
        }
        .navigationTitle("UniOTP")
        .toolbar {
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
                .frame(minWidth: 520, minHeight: 580)
        }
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
        .overlay(alignment: .bottom) {
            if copiedAccountID != nil {
                copiedToast
            }
        }
        .onAppear(perform: ensureSelection)
        .onChange(of: accounts.map(\.persistentModelID)) { _, _ in
            ensureSelection()
        }
    }

    private var sidebar: some View {
        List(selection: $selectedAccountID) {
            ForEach(accounts) { account in
                DesktopAccountSidebarRow(account: account)
                    .tag(account.persistentModelID)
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
        .overlay {
            if accounts.isEmpty {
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
                .padding()
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let account = selectedAccount {
            DesktopAccountDetailView(
                account: account,
                onCopy: { code in
                    copy(code, for: account)
                },
                onDelete: {
                    promptDelete(account)
                }
            )
        } else {
            ContentUnavailableView(
                "Select an Account",
                systemImage: "sidebar.left",
                description: Text("Choose an account from the sidebar to view its verification code.")
            )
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

    private func ensureSelection() {
        if let selectedAccountID,
           accounts.contains(where: { $0.persistentModelID == selectedAccountID }) {
            return
        }
        selectedAccountID = accounts.first?.persistentModelID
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

private struct DesktopAccountSidebarRow: View {
    let account: OTPAccount

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let remaining = account.secondsRemaining(at: now)

            HStack(spacing: 12) {
                monogram

                VStack(alignment: .leading, spacing: 3) {
                    Text(account.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    if !account.account.isEmpty && !account.issuer.isEmpty {
                        Text(account.account)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(account.formattedCode(at: now))
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(remaining <= 5 ? Color.red : Color.accentColor)
                }

                Spacer(minLength: 8)

                Text("\(remaining)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= 5 ? Color.red : Color.secondary)
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
    }

    private var monogram: some View {
        let letter = account.displayName.first.map(String.init)?.uppercased() ?? "?"
        return Circle()
            .fill(Color.accentColor.opacity(0.15))
            .frame(width: 36, height: 36)
            .overlay {
                Text(letter)
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
            }
    }
}

private struct DesktopAccountDetailView: View {
    let account: OTPAccount
    var onCopy: (String) -> Void
    var onDelete: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let code = account.code(at: now)
            let remaining = account.secondsRemaining(at: now)
            let progress = account.progress(at: now)

            VStack(spacing: 28) {
                monogram

                VStack(spacing: 6) {
                    Text(account.displayName)
                        .font(.largeTitle.bold())
                    if !account.account.isEmpty && !account.issuer.isEmpty {
                        Text(account.account)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(account.formattedCode(at: now))
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(remaining <= 5 ? Color.red : Color.accentColor)
                    .contentTransition(.numericText())
                    .animation(.default, value: code)

                countdown(remaining: remaining, progress: progress)

                HStack(spacing: 12) {
                    Button {
                        onCopy(code)
                    } label: {
                        Label("Copy Code", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)

                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: 620)
            .padding(44)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.primary.opacity(0.08))
            }
            .shadow(color: .black.opacity(0.08), radius: 24, y: 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var monogram: some View {
        let letter = account.displayName.first.map(String.init)?.uppercased() ?? "?"
        return Circle()
            .fill(Color.accentColor.opacity(0.15))
            .frame(width: 76, height: 76)
            .overlay {
                Text(letter)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
            }
    }

    private func countdown(remaining: Int, progress: Double) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: max(0.001, 1 - progress))
                    .stroke(
                        remaining <= 5 ? Color.red : Color.accentColor,
                        style: StrokeStyle(lineWidth: 4, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: progress)
                Text("\(remaining)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 48, height: 48)

            Text("seconds remaining")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    DesktopAccountListView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
#endif
