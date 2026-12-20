//
//  MenuBarCodesView.swift
//  UniOTP
//
//  The status-bar popover: the reason to have an authenticator on a Mac at all.
//  Codes stay one click away without switching apps.
//

#if os(macOS)
import SwiftUI
import SwiftData

struct MenuBarCodesView: View {
    @Binding var isUnlocked: Bool

    @Environment(\.openWindow) private var openWindow
    private let vault = AccountVault.shared
    private var accounts: [OTPAccount] { vault.linked ? vault.rows : [] }

    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true

    @State private var copier = CodeCopier()
    @State private var listContentHeight: CGFloat = 0

    /// Past this the list scrolls instead of growing.
    private let maxListHeight: CGFloat = 320

    private var isLocked: Bool {
        requiresAuthentication && !isUnlocked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isLocked {
                lockedState
            } else if !vault.linked {
                SignInShortcut()
            } else if accounts.isEmpty {
                emptyState
            } else {
                codeList
            }

            Divider()
            footer
        }
        .frame(width: 280)
        .task(id: !isLocked && vault.linked) {
            if !isLocked && vault.linked { await vault.refreshWhileVisible() }
        }
    }

    private var codeList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(accounts) { account in
                    MenuBarCodeRow(account: account, isCopied: copier.isCopied(account)) { code in
                        copier.copy(code, for: account)
                    }
                }
            }
            .padding(6)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ContentHeightKey.self,
                        value: proxy.size.height
                    )
                }
            )
        }
        // A ScrollView has no height of its own, and the menu bar window sizes
        // itself to its content — left alone the list collapses to nothing.
        // Measure the rows and grow to fit them, up to a sensible maximum.
        .frame(height: min(max(listContentHeight, 1), maxListHeight))
        .onPreferenceChange(ContentHeightKey.self) { height in
            listContentHeight = height
        }
    }

    private var lockedState: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.title)
                .foregroundStyle(.secondary)
            Text("UniOTP Locked")
                .font(.headline)
            Button("Unlock") {
                openMainWindow()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.title)
                .foregroundStyle(.secondary)
            Text("No Accounts")
                .font(.headline)
            Text("Add your first account to start generating verification codes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 24)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button("Open UniOTP") {
                openMainWindow()
            }
            .buttonStyle(.plain)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: UniOTPApp.mainWindowID)
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A compact row for the popover — the full `AccountRowView` is too tall here.
private struct MenuBarCodeRow: View {
    let account: OTPAccount
    let isCopied: Bool
    let onCopy: (String) -> Void

    @State private var isHovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let code = account.code(at: now)
            let remaining = account.secondsRemaining(at: now)

            Button {
                onCopy(code)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.displayName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        if !account.account.isEmpty && !account.issuer.isEmpty {
                            Text(account.account)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if isCopied {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    } else {
                        Text(account.formattedCode(at: now))
                            .font(.system(.body, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(remaining <= 5 ? Color.red : Color.accentColor)
                            .contentTransition(.numericText())
                            .animation(.default, value: code)

                        Text("\(remaining)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 16, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isHovering ? Color.primary.opacity(0.08) : .clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy Code")
        }
        .onHover { isHovering = $0 }
    }
}
#endif
