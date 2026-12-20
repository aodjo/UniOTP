//
//  DesktopOnboardingView.swift
//  UniOTP
//
//  First-launch welcome for the Mac. The iOS onboarding walks through a phone
//  mock-up with tap and swipe instructions, none of which apply here, so the
//  desktop gets its own single-screen introduction.
//

#if os(macOS)
import SwiftUI

struct DesktopOnboardingView: View {
    var onContinue: () -> Void

    private struct Highlight: Identifiable {
        let id = UUID()
        let symbol: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    private let highlights: [Highlight] = [
        Highlight(
            symbol: "cursorarrow.click",
            title: "Click to copy",
            detail: "Click any code to copy it. The clipboard clears itself afterwards."
        ),
        Highlight(
            symbol: "menubar.arrow.up.rectangle",
            title: "Right in the menu bar",
            detail: "Your codes stay one click away, without leaving the app you're in."
        ),
        Highlight(
            symbol: "qrcode.viewfinder",
            title: "Add from a screenshot",
            detail: "Drop in a QR code image, or paste one you just captured."
        ),
        Highlight(
            symbol: "lock.icloud",
            title: "Synced and locked",
            detail: "Secret keys ride iCloud Keychain, behind Touch ID on this Mac."
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 44)
                .padding(.bottom, 32)

            VStack(alignment: .leading, spacing: 22) {
                ForEach(highlights) { highlight in
                    row(for: highlight)
                }
            }
            .padding(.horizontal, 44)

            Spacer(minLength: 32)

            Button(action: onContinue) {
                Text("Get Started")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .keyboardShortcut(.defaultAction)
            .padding(.horizontal, 44)
            .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 52))
                .foregroundStyle(Color.accentColor)

            Text("Welcome to UniOTP")
                .font(.largeTitle.bold())

            Text("Two-factor codes for your Mac.")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
    }

    private func row(for highlight: Highlight) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: highlight.symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, alignment: .center)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(highlight.title)
                    .font(.headline)
                Text(highlight.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

#Preview {
    DesktopOnboardingView {}
        .frame(width: 520, height: 620)
}
#endif
