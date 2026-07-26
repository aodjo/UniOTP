//
//  SettingsView.swift
//  UniOTP
//
//  App-wide security and clipboard preferences.
//

import SwiftUI

enum AppSettings {
    static let requiresAuthenticationKey = "requiresAuthentication"
    static let clearsClipboardKey = "clearsClipboardAutomatically"
    static let clipboardClearDelayKey = "clipboardClearDelay"

    static let defaultClipboardClearDelay = 30
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true

    @AppStorage(AppSettings.clearsClipboardKey)
    private var clearsClipboardAutomatically = true

    @AppStorage(AppSettings.clipboardClearDelayKey)
    private var clipboardClearDelay = AppSettings.defaultClipboardClearDelay

    var body: some View {
        NavigationStack {
            Form {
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
                    Text("Authentication uses Face ID, Touch ID, or your device passcode. Clipboard contents are only cleared if they have not changed.")
                }

                Section("Data") {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Protected by iCloud")
                            Text("Account information syncs with CloudKit, while secret keys are stored in iCloud Keychain.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "key.icloud")
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                }
            }
            .navigationTitle("Settings")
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

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}

#Preview {
    SettingsView()
}
