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
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]

    @State private var showingAddSheet = false
    @State private var copiedAccountID: PersistentIdentifier?
    @State private var copyResetTask: Task<Void, Never>?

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
            }
            .onDelete(perform: deleteAccounts)
            .onMove(perform: moveAccounts)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
            #endif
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

    private func deleteAccounts(at offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                modelContext.delete(accounts[index])
            }
        }
    }

    private func moveAccounts(from source: IndexSet, to destination: Int) {
        var reordered = accounts
        reordered.move(fromOffsets: source, toOffset: destination)
        for (index, account) in reordered.enumerated() {
            account.sortIndex = index
        }
    }
}

#Preview {
    AccountListView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
