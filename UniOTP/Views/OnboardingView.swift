//
//  OnboardingView.swift
//  UniOTP
//
//  Four-step first-launch guide with an animated device preview.
//

import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct OnboardingView: View {
    var onContinue: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage = 0
    @GestureState private var dragOffset: CGFloat = 0

    private let pageCount = 4

    var body: some View {
        ZStack {
            systemBackground

            VStack(spacing: 12) {
                GeometryReader { geometry in
                    stage(in: geometry.size)
                        .contentShape(Rectangle())
                        .gesture(pagingGesture(in: geometry.size.width))
                }

                pageIndicator
                primaryButton
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func stage(in size: CGSize) -> some View {
        if size.width > size.height * 1.15 {
            horizontalStage(in: size)
        } else {
            verticalStage(in: size)
        }
    }

    private func verticalStage(in size: CGSize) -> some View {
        ViewThatFits(in: .vertical) {
            verticalPage(
                phoneWidth: min(size.width * 0.58, 200),
                isCompact: false,
                in: size
            )
            .padding(.vertical, 10)

            verticalPage(
                phoneWidth: min(size.width * 0.46, 160),
                isCompact: true,
                in: size
            )
            .padding(.vertical, 6)

            verticalPage(
                phoneWidth: min(size.width * 0.32, 110),
                isCompact: true,
                in: size
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func verticalPage(
        phoneWidth: CGFloat,
        isCompact: Bool,
        in size: CGSize
    ) -> some View {
        VStack(spacing: isCompact ? 10 : 18) {
            explanation(isCompact: isCompact)
            movingPhone(width: phoneWidth, in: size)
        }
    }

    private func horizontalStage(in size: CGSize) -> some View {
        let phoneAspectRatio: CGFloat = 900 / 446
        let phoneWidth = min(
            size.width * 0.27,
            (size.height - 16) / phoneAspectRatio,
            210
        )

        return HStack(spacing: 30) {
            movingPhone(width: phoneWidth, in: size)

            explanation(isCompact: true)
                .frame(maxWidth: 430)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func movingPhone(width: CGFloat, in size: CGSize) -> some View {
        let transform = phoneTransform(in: size)
        let dragProgress = dragOffset / max(size.width, 1)

        return OnboardingPhonePreview(step: currentPage)
            .frame(width: width)
            .compositingGroup()
            .scaleEffect(reduceMotion ? 1 : transform.scale)
            .rotation3DEffect(
                .degrees(
                    reduceMotion
                        ? 0
                        : transform.pitch + dragProgress * 5
                ),
                axis: (x: 1, y: 0, z: 0),
                perspective: 0.72
            )
            .rotation3DEffect(
                .degrees(
                    reduceMotion
                        ? 0
                        : transform.yaw - dragProgress * 24
                ),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.72
            )
            .rotationEffect(
                .degrees(reduceMotion ? 0 : transform.roll - dragProgress * 9)
            )
            .offset(
                x: reduceMotion
                    ? 0
                    : transform.x + dragOffset * 0.2,
                y: reduceMotion ? 0 : transform.y
            )
    }

    private func explanation(isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 7 : 12) {
            Text(title(for: currentPage))
                .font(isCompact ? .title2.bold() : .largeTitle.bold())
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.82)

            Text(description(for: currentPage))
                .font(isCompact ? .subheadline : .body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
        .id(currentPage)
        .transition(
            reduceMotion
                ? .opacity
                : .opacity.combined(with: .scale(scale: 0.97))
        )
        .animation(pageAnimation, value: currentPage)
    }

    private var pageIndicator: some View {
        HStack(spacing: 7) {
            ForEach(0..<pageCount, id: \.self) { page in
                Button {
                    moveToPage(page)
                } label: {
                    Capsule()
                        .fill(
                            page == currentPage
                                ? Color.accentColor
                                : Color.secondary.opacity(0.28)
                        )
                        .frame(
                            width: page == currentPage ? 20 : 7,
                            height: 7
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    Text(verbatim: "\(page + 1) / \(pageCount)")
                )
            }
        }
        .animation(pageAnimation, value: currentPage)
    }

    private var primaryButton: some View {
        Button {
            if currentPage == pageCount - 1 {
                onContinue()
            } else {
                moveToPage(currentPage + 1)
            }
        } label: {
            Text(primaryButtonTitle)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
        }
        .buttonStyle(.glassProminent)
        .frame(maxWidth: 430)
    }

    private var primaryButtonTitle: LocalizedStringKey {
        currentPage == pageCount - 1 ? "Get Started" : "Next"
    }

    private func title(for page: Int) -> LocalizedStringKey {
        return switch page {
        case 0:
            "What is UniOTP?"
        case 1:
            "Main Screen"
        case 2:
            "Add an Account"
        default:
            "Settings"
        }
    }

    private func description(for page: Int) -> LocalizedStringKey {
        return switch page {
        case 0:
            "UniOTP is an authenticator app that creates and manages the one-time verification codes used for two-factor authentication."
        case 1:
            "Tap a code to copy it. Press and hold an account to reorder it, or swipe to delete it."
        case 2:
            "Tap + to scan a QR code, or choose manual entry to add a setup key."
        default:
            "Require authentication, manage iCloud Keychain backup, and choose when copied codes are cleared."
        }
    }

    private func phoneTransform(in size: CGSize) -> PhoneTransform {
        let travel = min(size.width * 0.14, 56)

        return switch currentPage {
        case 1:
            PhoneTransform(
                x: -travel,
                y: 8,
                scale: 0.97,
                roll: -9,
                pitch: 4,
                yaw: -21
            )
        case 2:
            PhoneTransform(
                x: travel,
                y: -5,
                scale: 1,
                roll: 9,
                pitch: -4,
                yaw: 21
            )
        case 3:
            PhoneTransform(
                x: -travel * 0.55,
                y: 7,
                scale: 0.96,
                roll: -7,
                pitch: 5,
                yaw: -16
            )
        default:
            PhoneTransform(
                x: 0,
                y: 0,
                scale: 1,
                roll: 0,
                pitch: 0,
                yaw: 0
            )
        }
    }

    private func pagingGesture(in width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .updating($dragOffset) { value, state, _ in
                state = value.translation.width
            }
            .onEnded { value in
                let threshold = max(46, width * 0.14)
                let translation = value.predictedEndTranslation.width

                if translation < -threshold {
                    moveToPage(currentPage + 1)
                } else if translation > threshold {
                    moveToPage(currentPage - 1)
                }
            }
    }

    private func moveToPage(_ page: Int) {
        let destination = min(max(page, 0), pageCount - 1)
        guard destination != currentPage else { return }

        withAnimation(pageAnimation) {
            currentPage = destination
        }
    }

    private var pageAnimation: Animation? {
        reduceMotion
            ? nil
            : .spring(
                response: 0.72,
                dampingFraction: 0.86,
                blendDuration: 0.12
            )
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

private struct PhoneTransform {
    let x: CGFloat
    let y: CGFloat
    let scale: CGFloat
    let roll: Double
    let pitch: Double
    let yaw: Double
}

private enum OnboardingPhoneScreen: Int {
    case accounts
    case addAccount
    case settings
}

private struct OnboardingPhonePreview: View {
    let step: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let referenceWidth: CGFloat = 446
    private let referenceHeight: CGFloat = 900

    private var screen: OnboardingPhoneScreen {
        return switch step {
        case 2:
            .addAccount
        case 3:
            .settings
        default:
            .accounts
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / referenceWidth

            device
                .frame(width: referenceWidth, height: referenceHeight)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .aspectRatio(referenceWidth / referenceHeight, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var device: some View {
        ZStack(alignment: .top) {
            hardwareButtons

            deviceBody
                .frame(width: 430, height: 884)
                .padding(.top, 8)

            RoundedRectangle(cornerRadius: 83, style: .continuous)
                .fill(Color.black)
                .frame(width: 424, height: 878)
                .padding(.top, 11)

            appScreen
                .frame(width: 410, height: 864)
                .clipShape(
                    RoundedRectangle(cornerRadius: 76, style: .continuous)
                )
                .padding(.top, 18)

            dynamicIsland
                .padding(.top, 31)
        }
        .frame(width: referenceWidth, height: referenceHeight)
        .shadow(color: Color.black.opacity(0.26), radius: 28, y: 18)
    }

    private var deviceBody: some View {
        RoundedRectangle(cornerRadius: 88, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.34, green: 0.35, blue: 0.37),
                        Color(red: 0.10, green: 0.11, blue: 0.12),
                        Color(red: 0.40, green: 0.41, blue: 0.43),
                        Color(red: 0.12, green: 0.13, blue: 0.14)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 88, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.65),
                                Color.white.opacity(0.08),
                                Color.black.opacity(0.60)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2
                    )
            }
    }

    private var hardwareButtons: some View {
        ZStack(alignment: .top) {
            hardwareButton(width: 5, height: 34)
                .offset(x: -218, y: 164)

            hardwareButton(width: 5, height: 66)
                .offset(x: -218, y: 221)

            hardwareButton(width: 5, height: 66)
                .offset(x: -218, y: 301)

            hardwareButton(width: 5, height: 102)
                .offset(x: 218, y: 238)
        }
        .frame(width: referenceWidth, height: referenceHeight)
    }

    private func hardwareButton(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.34, green: 0.35, blue: 0.37),
                        Color(red: 0.08, green: 0.09, blue: 0.10)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: width, height: height)
    }

    private var dynamicIsland: some View {
        Capsule()
            .fill(Color.black)
            .frame(width: 126, height: 36)
            .overlay(alignment: .trailing) {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.10, green: 0.19, blue: 0.28),
                                Color.black
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 6
                        )
                    )
                    .frame(width: 10, height: 10)
                    .padding(.trailing, 11)
            }
    }

    private var appScreen: some View {
        ZStack {
            previewBackground

            Group {
                switch screen {
                case .accounts:
                    accountScreen(showsAccounts: true)
                case .addAccount:
                    accountScreen(showsAccounts: false)
                case .settings:
                    settingsScreen
                }
            }
            .id(screen.rawValue)
            .transition(.opacity)
        }
        .animation(
            reduceMotion
                ? nil
                : .spring(response: 0.48, dampingFraction: 0.86),
            value: screen
        )
    }

    private func accountScreen(showsAccounts: Bool) -> some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 64)

            HStack {
                previewToolbarButton(systemImage: "gearshape")
                Spacer()
                previewToolbarButton(
                    systemImage: "plus",
                    isHighlighted: screen == .addAccount
                )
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

            if showsAccounts {
                accountList
            } else {
                emptyState
                    .padding(.top, 92)
            }

            Spacer()
        }
    }

    private var accountList: some View {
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
        .overlay {
            if step == 1 {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.78), lineWidth: 3)
            }
        }
        .padding(.horizontal, 18)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)

            Text("No Accounts")
                .font(.title3.bold())

            Text("Add your first account to start generating verification codes.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 270)
        }
        .frame(maxWidth: .infinity)
    }

    private var settingsScreen: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 64)

            ZStack {
                Text("Settings")
                    .font(.headline)

                HStack {
                    Spacer()
                    Text("Done")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 22)
            .frame(height: 52)

            VStack(spacing: 18) {
                settingsSection("Security") {
                    settingsToggleRow(
                        "Require Authentication",
                        systemImage: "lock.shield"
                    )
                    settingsDivider
                    settingsToggleRow(
                        "Clear Clipboard Automatically",
                        systemImage: "clipboard"
                    )
                    settingsDivider
                    settingsValueRow("Clear After", value: "30 Seconds")
                }

                settingsSection("Data") {
                    settingsToggleRow(
                        "iCloud Keychain Backup",
                        systemImage: "key.icloud"
                    )
                }

                settingsSection("About") {
                    settingsValueRow("Version", value: "1.0.0")
                }
            }
            .padding(.horizontal, 18)

            Spacer()
        }
    }

    private func settingsSection<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.leading, 14)

            VStack(spacing: 0) {
                content()
            }
            .background(
                previewRowBackground,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
    }

    private func settingsToggleRow(
        _ title: LocalizedStringKey,
        systemImage: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)

            Text(title)
                .font(.system(size: 16))

            Spacer()
            previewToggle
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private func settingsValueRow(
        _ title: LocalizedStringKey,
        value: LocalizedStringKey
    ) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 16))
            Spacer()
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private var settingsDivider: some View {
        Divider()
            .padding(.leading, 50)
    }

    private var previewToggle: some View {
        Capsule()
            .fill(Color.green)
            .frame(width: 48, height: 29)
            .overlay(alignment: .trailing) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 25, height: 25)
                    .padding(.trailing, 2)
                    .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
            }
    }

    private func previewToolbarButton(
        systemImage: String,
        isHighlighted: Bool = false
    ) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(isHighlighted ? Color.white : Color.primary)
            .frame(width: 42, height: 42)
            .background {
                if isHighlighted {
                    Circle()
                        .fill(Color.accentColor)
                } else {
                    Circle()
                        .fill(.thinMaterial)
                }
            }
            .overlay {
                if isHighlighted {
                    Circle()
                        .stroke(Color.accentColor.opacity(0.28), lineWidth: 10)
                        .scaleEffect(1.25)
                }
            }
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
