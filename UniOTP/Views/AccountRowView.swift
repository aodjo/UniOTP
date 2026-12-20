//
//  AccountRowView.swift
//  UniOTP
//
//  A single account row: issuer/account, live code, and a countdown ring.
//  On Mac the copy indicator and countdown have separate, stable positions.
//

import SwiftUI

struct AccountRowView: View {
    let account: OTPAccount
    /// Shows a short confirmation after a copy.
    var isCopied: Bool = false
    /// Set for the highlighted row of a selectable list, where the accent
    /// colour would otherwise sit on the accent-coloured selection fill.
    var isOnSelectionFill: Bool = false
    var onCopy: (String) -> Void

    // Rebuilding the row after selection or sync must not shift its tick.
    private static let tickStart = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))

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
        TimelineView(.periodic(from: Self.tickStart, by: 1)) { context in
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
                    HStack(spacing: 7) {
                        Text(account.formattedCode(at: now))
                            .font(.system(.title2, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(codeColor(remaining: remaining))
                            .contentTransition(.numericText())
                            .animation(.default, value: code)
                        #if os(macOS)
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isCopied ? accentOnBackground : accentOnBackground.opacity(0.72))
                            .frame(width: 16, height: 16)
                            .accessibilityLabel(isCopied ? "Copied" : "Copy Code")
                        #endif
                    }
                }

                Spacer()

                #if os(macOS)
                countdown(remaining: remaining, progress: progress)
                #else
                if isCopied {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                        .frame(width: 30, height: 30)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Copied")
                } else {
                    countdown(remaining: remaining, progress: progress)
                }
                #endif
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
        .help("Copy Code")
        #endif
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
