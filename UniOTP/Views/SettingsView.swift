//
//  SettingsView.swift
//  UniOTP
//
//  App-wide security and clipboard preferences.
//

import SwiftUI
import SwiftData

#if os(iOS)
struct PrivacyPolicyLink: View {
    var body: some View {
        Link("개인정보 처리방침", destination: URL(string: "https://uniotp-sync.aod-jo.workers.dev/privacy")!)
    }
}
#endif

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
                    ReleaseSettings()
                    #if os(iOS)
                    PrivacyPolicyLink()
                    #endif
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

}

#Preview {
    SettingsView()
        .modelContainer(for: OTPAccount.self, inMemory: true)
}
