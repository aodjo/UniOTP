//
//  AccountRowView.swift
//  UniOTP
//
//  A single account row: issuer/account, live code, and a countdown ring.
//  On the Mac the row also reacts to the pointer, since "tap the code to copy"
//  isn't a discoverable affordance with a cursor.
//

import SwiftUI

struct AccountRowView: View {
    let account: OTPAccount
    /// Shows a confirmation in place of the countdown right after a copy.
    var isCopied: Bool = false
    /// Set for the highlighted row of a selectable list, where the accent
    /// colour would otherwise sit on the accent-coloured selection fill.
    var isOnSelectionFill: Bool = false
    var onCopy: (String) -> Void

    #if os(macOS)
    @State private var isHovering = false
    #endif

    private func codeColor(remaining: Int) -> Color {
        if isOnSelectionFill {
            return .white
        }
        return remaining <= 5 ? .red : .accentColor
    }

    private var accentOnBackground: Color {
        isOnSelectionFill ? .white : .accentColor
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let code = account.code(at: now)
            let remaining = account.secondsRemaining(at: now)
            let progress = account.progress(at: now)

            HStack(spacing: 16) {
                monogram

                VStack(alignment: .leading, spacing: 4) {
                    Text(account.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if !account.account.isEmpty && !account.issuer.isEmpty {
                        Text(account.account)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(account.formattedCode(at: now))
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(codeColor(remaining: remaining))
                        .contentTransition(.numericText())
                        .animation(.default, value: code)
                }

                Spacer()

                trailingAccessory(remaining: remaining, progress: progress, code: code)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onCopy(code)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onCopy(code)
            }
        }
        .padding(.vertical, 6)
        #if os(macOS)
        .onHover { isHovering = $0 }
        #endif
    }

    @ViewBuilder
    private func trailingAccessory(
        remaining: Int,
        progress: Double,
        code: String
    ) -> some View {
        if isCopied {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
                .frame(width: 30, height: 30)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("Copied")
        } else {
            #if os(macOS)
            if isHovering {
                Button {
                    onCopy(code)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentOnBackground)
                .help("Copy Code")
                .accessibilityLabel("Copy Code")
            } else {
                countdown(remaining: remaining, progress: progress)
            }
            #else
            countdown(remaining: remaining, progress: progress)
            #endif
        }
    }

    private var monogram: some View {
        let letter = account.displayName.first.map(String.init)?.uppercased() ?? "?"
        return Circle()
            .fill(accentOnBackground.opacity(isOnSelectionFill ? 0.3 : 0.15))
            .frame(width: 40, height: 40)
            .overlay(
                Text(letter)
                    .font(.headline)
                    .foregroundStyle(accentOnBackground)
            )
    }

    private func countdown(remaining: Int, progress: Double) -> some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.001, 1 - progress))
                .stroke(
                    codeColor(remaining: remaining),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            Text("\(remaining)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(width: 30, height: 30)
        .accessibilityLabel("\(remaining) seconds remaining")
    }
}
