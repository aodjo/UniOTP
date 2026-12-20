//
//  UniOTPApp.swift
//  UniOTP
//
//  Created by aodjo on 7/18/26.
//

import SwiftUI
import SwiftData
import LocalAuthentication
#if os(macOS)
import AppKit

private final class DesktopAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Load the bundled artwork directly when the Dock cached a generic icon.
        guard let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = Bundle.main.url(forResource: name, withExtension: "icns"),
              let icon = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = icon
    }
}
#endif

@main
struct UniOTPApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(DesktopAppDelegate.self) private var desktopDelegate

    /// One window, addressable from the menu bar item.
    static let mainWindowID = "main"
    #endif

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true
    @AppStorage(AppSettings.hasCompletedOnboardingKey)
    private var hasCompletedOnboarding = false

    @State private var isUnlocked = false
    private let vault = AccountVault.shared

    #if os(macOS)
    @AppStorage(AppSettings.showsMenuBarExtraKey)
    private var showsMenuBarExtra = true
    /// Lives on the app so File ▸ New Verification Code can open the sheet in the window.
    @State private var showingAddSheet = false
    #endif

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            OTPAccount.self,
        ])

        // Reopen the same SwiftData store locally. Never erase it during migration.
        let local = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none)
        do { return try ModelContainer(for: schema, configurations: [local]) }
        catch { fatalError("Could not open UniOTP data: \(error)") }
    }()

    var body: some Scene {
        #if os(macOS)
        Window("UniOTP", id: Self.mainWindowID) {
            rootView
                .frame(minWidth: 380, minHeight: 440)
        }
        .modelContainer(sharedModelContainer)
        .defaultSize(width: 480, height: 640)
        .commands { desktopCommands }

        Settings {
            VStack(spacing: 0) {
                if !vault.linked {
                    SignInShortcut()
                } else if isLockedOut {
                    LockScreenView(isUnlocked: $isUnlocked)
                } else {
                    SettingsView()
                }
            }
            .frame(width: 420)
            .frame(minHeight: 340, idealHeight: 580, maxHeight: .infinity)
            .modelContainer(sharedModelContainer)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 420, height: 580)
        .onChange(of: vault.linked) { _, linked in
            // Settings can sign out even when the main window is closed.
            if !linked { isUnlocked = false }
        }

        MenuBarExtra(
            "UniOTP",
            systemImage: "lock.shield.fill",
            isInserted: $showsMenuBarExtra
        ) {
            MenuBarCodesView(isUnlocked: $isUnlocked)
                .modelContainer(sharedModelContainer)
        }
        .menuBarExtraStyle(.window)
        #else
        WindowGroup {
            rootView
        }
        .modelContainer(sharedModelContainer)
        #endif
    }

    @ViewBuilder
    private var rootView: some View {
        Group {
            if !hasCompletedOnboarding {
                onboarding
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if !vault.linked {
                NavigationStack {
                    AccountVaultView(setupUnlock: requiresAuthentication ? $isUnlocked : .constant(true))
                }
            } else if isLockedOut {
                LockScreenView(isUnlocked: $isUnlocked)
            } else {
                mainContent
            }
        }
        .onChange(of: vault.linked) { _, linked in
            if !linked { isUnlocked = false }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && requiresAuthentication {
                isUnlocked = false
            }
        }
        .onAppear {
            if !requiresAuthentication {
                isUnlocked = true
            }
        }
        .onChange(of: requiresAuthentication) { _, isRequired in
            if !isRequired {
                isUnlocked = true
            }
        }
    }

    @ViewBuilder
    private var onboarding: some View {
        let finish = {
            withAnimation(.smooth(duration: 0.45)) {
                hasCompletedOnboarding = true
            }
        }
        #if os(macOS)
        DesktopOnboardingView(onContinue: finish)
        #else
        OnboardingView(onContinue: finish)
        #endif
    }

    @ViewBuilder
    private var mainContent: some View {
        #if os(macOS)
        DesktopAccountListView(showingAddSheet: $showingAddSheet)
        #else
        AccountListView()
        #endif
    }

    #if os(macOS)
    /// Desktop apps are expected to work from the keyboard and the menu bar.
    @CommandsBuilder
    private var desktopCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Verification Code") {
                showingAddSheet = true
            }
            .keyboardShortcut("n")
            .disabled(!hasCompletedOnboarding || isLockedOut || !vault.linked)
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Lock Now") {
                isUnlocked = false
            }
            .keyboardShortcut("l")
            .disabled(!vault.linked || !requiresAuthentication || isLockedOut)
        }
    }
    #endif

    private var isLockedOut: Bool {
        requiresAuthentication && !isUnlocked
    }
}

#if os(macOS)
struct SignInShortcut: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing:14) {
            Label("UniOTP",systemImage:"lock.shield").font(.headline)
            Button("로그인 또는 회원가입") {
                NSApp.activate(ignoringOtherApps:true)
                openWindow(id:UniOTPApp.mainWindowID)
            }
            .buttonStyle(.borderedProminent)
        }.frame(maxWidth:.infinity).padding(24)
    }
}
#endif

struct LockScreenView: View {
    @Binding var isUnlocked: Bool
    @State private var errorMsg: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 80))
                .foregroundColor(.accentColor)
                .padding(.bottom, 8)

            Text(String(localized: "UniOTP Locked"))
                .font(.title2.bold())

            if let errorMsg {
                Text(errorMsg)
                    .foregroundColor(.red)
                    .multilineTextAlignment(.center)
                    .font(.subheadline)
                    .padding(.horizontal, 32)
            }

            Button {
                authenticate()
            } label: {
                Label(String(localized: "Unlock"), systemImage: authenticationSystemImage)
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if os(iOS)
        .background(Color(uiColor: .systemBackground))
        #else
        .background(Color(nsColor: .windowBackgroundColor))
        #endif
        .onAppear(perform: authenticate)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active && !isUnlocked {
                authenticate()
            }
        }
    }

    private var authenticationSystemImage: String {
        #if os(macOS)
        "touchid"
        #else
        "faceid"
        #endif
    }

    private func authenticate() {
        let context = LAContext()
        var error: NSError?

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            let reason = String(localized: "Unlock UniOTP to view your verification codes.")

            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, authenticationError in
                DispatchQueue.main.async {
                    if success {
                        isUnlocked = true
                    } else {
                        errorMsg = authenticationError?.localizedDescription ?? String(localized: "Authentication failed")
                    }
                }
            }
        } else {
            // Fallback if no biometrics/passcode is set on device
            DispatchQueue.main.async {
                isUnlocked = true
            }
        }
    }
}
