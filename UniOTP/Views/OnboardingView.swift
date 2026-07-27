//
//  OnboardingView.swift
//  UniOTP
//
//  First-launch explanation with a proportionally scaled app preview.
//

import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct OnboardingView: View {
    var onContinue: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                systemBackground

                if geometry.size.width > geometry.size.height * 1.15 {
                    horizontalContent(in: geometry.size)
                } else {
                    verticalContent(in: geometry.size)
                }
            }
        }
    }

    private func verticalContent(in size: CGSize) -> some View {
        ViewThatFits(in: .vertical) {
            onboardingContent(
                phoneWidth: min(size.width * 0.52, 205),
                isCompact: false
            )
            .padding(.vertical, 16)

            onboardingContent(
                phoneWidth: min(size.width * 0.45, 176),
                isCompact: true
            )
            .padding(.vertical, 10)

            onboardingContent(
                phoneWidth: min(size.width * 0.31, 112),
                isCompact: true
            )
            .padding(.vertical, 8)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func horizontalContent(in size: CGSize) -> some View {
        let phoneAspectRatio: CGFloat = 884 / 430
        let phoneWidth = min(
            size.width * 0.26,
            (size.height - 48) / phoneAspectRatio,
            228
        )

        return HStack(spacing: 28) {
            OnboardingPhonePreview()
                .frame(width: phoneWidth)

            VStack(spacing: 14) {
                explanation(isCompact: true)
                continueButton(isCompact: true)
            }
            .frame(maxWidth: 430)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func onboardingContent(
        phoneWidth: CGFloat,
        isCompact: Bool
    ) -> some View {
        VStack(spacing: isCompact ? 10 : 20) {
            explanation(isCompact: isCompact)

            OnboardingPhonePreview()
                .frame(width: phoneWidth)

            Text("Add an account by scanning its QR code or entering the setup key.")
                .font(isCompact ? .caption : .subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)

            continueButton(isCompact: isCompact)
        }
    }

    private func explanation(isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 6 : 12) {
            Text("What is UniOTP?")
                .font(isCompact ? .title2.bold() : .largeTitle.bold())
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)

            Text("UniOTP is an authenticator app that creates and manages the one-time verification codes used for two-factor authentication.")
                .font(isCompact ? .subheadline : .body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
    }

    private func continueButton(isCompact: Bool) -> some View {
        Button(action: onContinue) {
            Text("Continue")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, isCompact ? 5 : 7)
        }
        .buttonStyle(.glassProminent)
        .frame(maxWidth: 430)
    }

    private var systemBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.black
        #endif
    }
}

private struct OnboardingPhonePreview: View {
    private let referenceWidth: CGFloat = 430
    private let referenceHeight: CGFloat = 884

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / referenceWidth

            phone
                .frame(width: referenceWidth, height: referenceHeight)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .aspectRatio(referenceWidth / referenceHeight, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var phone: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 86, style: .continuous)
                .fill(Color.black)

            appScreen
                .frame(width: 410, height: 864)
                .clipShape(
                    RoundedRectangle(cornerRadius: 76, style: .continuous)
                )
                .padding(10)

            Capsule()
                .fill(Color.black)
                .frame(width: 126, height: 36)
                .padding(.top, 23)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 86, style: .continuous)
                .stroke(Color.white.opacity(0.15), lineWidth: 2)
        }
        .shadow(color: Color.black.opacity(0.24), radius: 28, y: 18)
    }

    private var appScreen: some View {
        ZStack {
            previewBackground

            VStack(spacing: 0) {
                Color.clear
                    .frame(height: 64)

                HStack {
                    previewToolbarButton(systemImage: "gearshape")
                    Spacer()
                    previewToolbarButton(systemImage: "plus")
                }
                .padding(.horizontal, 22)
                .frame(height: 52)

                HStack {
                    Text("UniOTP")
                        .font(.system(size: 34, weight: .bold))
                    Spacer()
                }
                .padding(.horizontal, 26)
                .padding(.top, 6)
                .padding(.bottom, 20)

                VStack(spacing: 0) {
                    previewAccount(
                        issuer: "Parsec",
                        account: "me@junx.dev",
                        code: "794 475",
                        letter: "P",
                        remaining: 22,
                        progress: 0.73
                    )

                    Divider()
                        .padding(.leading, 80)

                    previewAccount(
                        issuer: "Microsoft",
                        account: "work@example.com",
                        code: "376 521",
                        letter: "M",
                        remaining: 14,
                        progress: 0.46
                    )
                }
                .background(
                    previewRowBackground,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .padding(.horizontal, 18)

                Spacer()
            }
        }
    }

    private func previewToolbarButton(systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .frame(width: 42, height: 42)
            .background(.thinMaterial, in: Circle())
    }

    private func previewAccount(
        issuer: String,
        account: String,
        code: String,
        letter: String,
        remaining: Int,
        progress: Double
    ) -> some View {
        HStack(spacing: 16) {
            Circle()
                .fill(Color.accentColor.opacity(0.15))
                .frame(width: 40, height: 40)
                .overlay {
                    Text(letter)
                        .font(.headline)
                        .foregroundStyle(Color.accentColor)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(issuer)
                    .font(.headline)
                    .lineLimit(1)

                Text(account)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(verbatim: code)
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.20), lineWidth: 3)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        Color.accentColor,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))

                Text(verbatim: "\(remaining)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 30, height: 30)
        }
        .padding(.horizontal, 16)
        .frame(height: 104)
    }

    private var previewBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color.black
        #endif
    }

    private var previewRowBackground: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #elseif os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.primary.opacity(0.08)
        #endif
    }
}

#Preview {
    OnboardingView {}
}
