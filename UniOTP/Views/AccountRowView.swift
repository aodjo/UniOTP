//
//  AccountRowView.swift
//  UniOTP
//
//  A single account row: issuer/account, live code, and a countdown ring.
//

import SwiftUI

struct AccountRowView: View {
    let account: OTPAccount
    var onCopy: (String) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            let code = account.code(at: now)
            let remaining = account.secondsRemaining(at: now)
            let progress = account.progress(at: now)

            Button {
                onCopy(code)
            } label: {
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
                            .foregroundStyle(remaining <= 5 ? Color.red : Color.accentColor)
                            .contentTransition(.numericText())
                            .animation(.default, value: code)
                    }

                    Spacer()

                    countdown(remaining: remaining, progress: progress)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private var monogram: some View {
        let letter = account.displayName.first.map(String.init)?.uppercased() ?? "?"
        return Circle()
            .fill(Color.accentColor.opacity(0.15))
            .frame(width: 40, height: 40)
            .overlay(
                Text(letter)
                    .font(.headline)
                    .foregroundStyle(Color.accentColor)
            )
    }

    private func countdown(remaining: Int, progress: Double) -> some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.001, 1 - progress))
                .stroke(
                    remaining <= 5 ? Color.red : Color.accentColor,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            Text("\(remaining)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(width: 30, height: 30)
    }
}
