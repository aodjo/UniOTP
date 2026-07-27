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

    @State private var currentPage = 0

    private let pageCount = 2

    var body: some View {
        ZStack {
            systemBackground

            VStack(spacing: 12) {
                pagedContent

                pageIndicator
                primaryButton
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var pagedContent: some View {
        #if os(iOS)
        TabView(selection: $currentPage) {
            onboardingPage(0)
                .tag(0)

            onboardingPage(1)
                .tag(1)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        #else
        onboardingPage(currentPage)
            .id(currentPage)
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        if value.translation.width < -40 {
                            moveToPage(currentPage + 1)
                        } else if value.translation.width > 40 {
                            moveToPage(currentPage - 1)
                        }
                    }
            )
        #endif
    }

    private func onboardingPage(_ page: Int) -> some View {
        GeometryReader { geometry in
            if geometry.size.width > geometry.size.height * 1.15 {
                horizontalContent(page: page, in: geometry.size)
            } else {
                verticalContent(page: page, in: geometry.size)
            }
        }
    }

    private func verticalContent(page: Int, in size: CGSize) -> some View {
        ViewThatFits(in: .vertical) {
            onboardingContent(
                page: page,
                phoneWidth: min(size.width * 0.52, 205),
                isCompact: false
            )
            .padding(.vertical, 12)

            onboardingContent(
                page: page,
                phoneWidth: min(size.width * 0.45, 176),
                isCompact: true
            )
            .padding(.vertical, 8)

            onboardingContent(
                page: page,
                phoneWidth: min(size.width * 0.31, 112),
                isCompact: true
            )
            .padding(.vertical, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func horizontalContent(page: Int, in size: CGSize) -> some View {
        let phoneAspectRatio: CGFloat = 884 / 430
        let phoneWidth = min(
            size.width * 0.26,
            (size.height - 24) / phoneAspectRatio,
            228
        )

        return HStack(spacing: 28) {
            OnboardingPhonePreview(
                highlightsAddButton: page == 1,
                showsAccounts: page == 0
            )
                .frame(width: phoneWidth)

            VStack(spacing: 14) {
                explanation(page: page, isCompact: true)

                Text(supplementalText(for: page))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 430)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func onboardingContent(
        page: Int,
        phoneWidth: CGFloat,
        isCompact: Bool
    ) -> some View {
        VStack(spacing: isCompact ? 10 : 20) {
            explanation(page: page, isCompact: isCompact)

            OnboardingPhonePreview(
                highlightsAddButton: page == 1,
                showsAccounts: page == 0
            )
                .frame(width: phoneWidth)

            Text(supplementalText(for: page))
                .font(isCompact ? .caption : .subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
    }

    private func explanation(page: Int, isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 6 : 12) {
            Text(title(for: page))
                .font(isCompact ? .title2.bold() : .largeTitle.bold())
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)

            Text(description(for: page))
                .font(isCompact ? .subheadline : .body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
        }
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
        .animation(.smooth(duration: 0.25), value: currentPage)
    }

    private var primaryButton: some View {
        Button {
            if currentPage == pageCount - 1 {
                onContinue()
            } else {
                withAnimation(.smooth(duration: 0.45)) {
                    currentPage += 1
                }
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

    private func moveToPage(_ page: Int) {
        let destination = min(max(page, 0), pageCount - 1)
        guard destination != currentPage else { return }

        withAnimation(.smooth(duration: 0.35)) {
            currentPage = destination
        }
    }

    private func title(for page: Int) -> LocalizedStringKey {
        page == 0 ? "What is UniOTP?" : "Add an Account"
    }

    private func description(for page: Int) -> LocalizedStringKey {
        if page == 0 {
            "UniOTP is an authenticator app that creates and manages the one-time verification codes used for two-factor authentication."
        } else {
            "Tap the + button in the top-right corner to add an account."
        }
    }

    private func supplementalText(for page: Int) -> LocalizedStringKey {
        if page == 0 {
            "Codes refresh automatically. Tap a code to copy it."
        } else {
            "Add an account by scanning its QR code or entering the setup key."
        }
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
    var highlightsAddButton = false
    var showsAccounts = true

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
                    previewToolbarButton(
                        systemImage: "plus",
                        isHighlighted: highlightsAddButton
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
                } else {
                    emptyState
                        .padding(.top, 92)
                }

                Spacer()
            }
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
