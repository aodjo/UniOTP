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
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true
    @AppStorage(AppSettings.hasCompletedOnboardingKey)
    private var hasCompletedOnboarding = false

    @State private var isUnlocked = false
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
        WindowGroup {
            Group {
                if !hasCompletedOnboarding {
                    OnboardingView {
                        withAnimation(.smooth(duration: 0.45)) {
                            hasCompletedOnboarding = true
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    #if os(macOS)
                    if isUnlocked || !requiresAuthentication {
                        DesktopAccountListView()
                    } else {
                        DesktopLockScreenView(isUnlocked: $isUnlocked)
                    }
                    #else
                    if isUnlocked || !requiresAuthentication {
                        AccountListView()
                    } else {
                        LockScreenView(isUnlocked: $isUnlocked)
                    }
                    #endif
                }
            }
            #if os(macOS)
            .frame(minWidth: 360, maxWidth: 360, minHeight: 520, maxHeight: 520)
            #endif
            .onChange(of: scenePhase) { oldPhase, newPhase in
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
        .modelContainer(sharedModelContainer)
        #if os(macOS)
        .defaultSize(width: 360, height: 520)
        .windowResizability(.contentSize)
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .modelContainer(sharedModelContainer)
        }
        #endif
    }
}

#if os(macOS)
private struct DesktopLockScreenView: View {
    @Binding var isUnlocked: Bool

    var body: some View {
        NavigationStack {
            LockScreenView(isUnlocked: $isUnlocked)
                .navigationTitle("UniOTP")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {} label: {
                            Label("Add Account", systemImage: "plus")
                        }
                        .hidden()
                        .disabled(true)
                        .accessibilityHidden(true)
                    }
                }
        }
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
        #endif
        .onAppear(perform: authenticate)
        .onChange(of: scenePhase) { oldPhase, newPhase in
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
