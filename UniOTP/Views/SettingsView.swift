//
//  SettingsView.swift
//  UniOTP
//
//  App-wide security and clipboard preferences.
//

import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \OTPAccount.sortIndex) private var accounts: [OTPAccount]

    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true

    @AppStorage(AppSettings.clearsClipboardKey)
    private var clearsClipboardAutomatically = true

    @AppStorage(AppSettings.clipboardClearDelayKey)
    private var clipboardClearDelay = AppSettings.defaultClipboardClearDelay

    @AppStorage(AppSettings.iCloudKeychainBackupKey)
    private var iCloudKeychainBackup = true

    #if os(macOS)
    @AppStorage(AppSettings.showsMenuBarExtraKey)
    private var showsMenuBarExtra = true
    #endif

    @State private var showingDisableBackupAlert = false
    @State private var backupErrorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                #if os(macOS)
                Section {
                    Toggle(isOn: $showsMenuBarExtra) {
                        Label("Show in Menu Bar", systemImage: "menubar.arrow.up.rectangle")
                    }
                } header: {
                    Text("General")
                } footer: {
                    Text("Keeps your codes one click away from the status bar.")
                }
                #endif

                Section {
                    Toggle(isOn: $requiresAuthentication) {
                        Label("Require Authentication", systemImage: "lock.shield")
                    }

                    Toggle(isOn: $clearsClipboardAutomatically) {
                        Label("Clear Clipboard Automatically", systemImage: "clipboard")
                    }

                    if clearsClipboardAutomatically {
                        Picker("Clear After", selection: $clipboardClearDelay) {
                            Text("30 Seconds").tag(30)
                            Text("1 Minute").tag(60)
                            Text("2 Minutes").tag(120)
                        }
                    }
                } header: {
                    Text("Security")
                } footer: {
                    #if os(macOS)
                    Text("Authentication uses Touch ID or your Mac password. Clipboard contents are only cleared if they have not changed.")
                    #else
                    Text("Authentication uses Face ID, Touch ID, or your device passcode. Clipboard contents are only cleared if they have not changed.")
                    #endif
                }

                Section("동기화") {
                    NavigationLink {
                        AppleVaultView()
                    } label: {
                        Label("UniOTP 보관함", systemImage: "person.badge.key")
                    }
                    Text(AppleVault.shared.active ? "Apple 계정 연결됨" : "iCloud 목록 사용 중")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(isOn: iCloudKeychainBackupBinding) {
                        Label("iCloud Keychain Backup", systemImage: "key.icloud")
                    }
                    .disabled(AppleVault.shared.active)
                    .alert(
                        "Turn Off iCloud Keychain Backup?",
                        isPresented: $showingDisableBackupAlert
                    ) {
                        Button("Turn Off", role: .destructive) {
                            updateICloudKeychainBackup(false)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Secret keys will be removed from iCloud Keychain and kept only on this device. Other devices may lose access to these accounts.")
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Back up secret keys with iCloud Keychain so they are available on your Apple devices. When off, secret keys remain only on this device; account names can still sync through CloudKit.")
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
            .alert(
                "Couldn’t Change Backup Setting",
                isPresented: backupErrorBinding
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(backupErrorMessage ?? "")
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            #elseif os(macOS)
            .formStyle(.grouped)
            .frame(width: 420, height: 420)
            #endif
        }
    }

    private var iCloudKeychainBackupBinding: Binding<Bool> {
        Binding {
            iCloudKeychainBackup
        } set: { isEnabled in
            if isEnabled {
                updateICloudKeychainBackup(true)
            } else {
                showingDisableBackupAlert = true
            }
        }
    }

    private var backupErrorBinding: Binding<Bool> {
        Binding {
            backupErrorMessage != nil
        } set: { isPresented in
            if !isPresented {
                backupErrorMessage = nil
            }
        }
    }

    private func updateICloudKeychainBackup(_ isEnabled: Bool) {
        do {
            try KeychainStore.setSynchronizable(
                isEnabled,
                ids: accounts.map(\.secretID)
            )
            iCloudKeychainBackup = isEnabled
        } catch {
            backupErrorMessage = error.localizedDescription
        }
    }

    private var version: String {
        let rawVersion =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0"
        let components = rawVersion.split(separator: ".").map(String.init)
        let padded = components + Array(
            repeating: "0",
            count: max(0, 3 - components.count)
        )
        return padded.prefix(3).joined(separator: ".")
    }
}

#Preview {
    SettingsView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
