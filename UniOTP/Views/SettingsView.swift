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
    @AppStorage(AppSettings.requiresAuthenticationKey)
    private var requiresAuthentication = true

    @AppStorage(AppSettings.clearsClipboardKey)
    private var clearsClipboardAutomatically = true

    @AppStorage(AppSettings.clipboardClearDelayKey)
    private var clipboardClearDelay = AppSettings.defaultClipboardClearDelay

    #if os(macOS)
    @AppStorage(AppSettings.showsMenuBarExtraKey)
    private var showsMenuBarExtra = true
    #endif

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

                Section {
                    NavigationLink {
                        AccountVaultView()
                    } label: {
                        Label("UniOTP 보관함", systemImage: "person.badge.key")
                    }
                } header: {
                    Text("동기화")
                } footer: {
                    Text("연결된 기기에서 인증 코드가 자동으로 동기화돼요.")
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
            #endif
        }
        .modifier(DeviceApprovalPrompt())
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
