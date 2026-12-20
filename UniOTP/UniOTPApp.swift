//
//  UniOTPApp.swift
//  UniOTP
//
//  Created by aodjo on 7/18/26.
//

import SwiftUI
import SwiftData
import LocalAuthentication

@main
struct UniOTPApp: App {
    #if os(macOS)
    /// One window, addressable from the menu bar item.
    static let mainWindowID = "main"
    @NSApplicationDelegateAdaptor(DesktopSyncDelegate.self) private var syncDelegate
    #elseif os(iOS)
    @UIApplicationDelegateAdaptor(MobileSyncDelegate.self) private var syncDelegate
    #endif

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true
    @AppStorage(AppSettings.hasCompletedOnboardingKey)
    private var hasCompletedOnboarding = false

    @State private var isUnlocked = false

    #if os(macOS)
    @AppStorage(AppSettings.showsMenuBarExtraKey)
    private var showsMenuBarExtra = true
    /// Lives on the app so File ▸ New Account can open the sheet in the window.
    @State private var showingAddSheet = false
    #endif

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            OTPAccount.self,
        ])

        // Account metadata syncs across the user's devices via CloudKit; the
        // secrets themselves ride iCloud Keychain (see KeychainStore).
        let cloudConfiguration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .automatic
        )

        do {
            return try ModelContainer(for: schema, configurations: [cloudConfiguration])
        } catch {
            // Fall back to a local-only store so the app still works when
            // CloudKit is unavailable (e.g. no iCloud account signed in).
            let localConfiguration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            do {
                return try ModelContainer(for: schema, configurations: [localConfiguration])
            } catch {
                fatalError("Could not create ModelContainer: \(error)")
            }
        }
    }()

    var body: some Scene {
        #if os(macOS)
        Window("UniOTP", id: Self.mainWindowID) {
            rootView
                .frame(minWidth: 380, minHeight: 440)
        }
        .modelContainer(sharedModelContainer)
        .defaultSize(width: 420, height: 580)
        .commands { desktopCommands }

        Settings {
            VStack(spacing: 0) {
                if isLockedOut {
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
            } else if isUnlocked || !requiresAuthentication {
                mainContent
            } else {
                LockScreenView(isUnlocked: $isUnlocked)
            }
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
            Button("New Account") {
                showingAddSheet = true
            }
            .keyboardShortcut("n")
            .disabled(!hasCompletedOnboarding || isLockedOut)
        }

        CommandGroup(after: .newItem) {
            Divider()
            Button("Lock Now") {
                isUnlocked = false
            }
            .keyboardShortcut("l")
            .disabled(!requiresAuthentication || isLockedOut)
        }
    }

    /// True while the lock screen is covering the window.
    private var isLockedOut: Bool {
        requiresAuthentication && !isUnlocked
    }
    #endif
}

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
