//
//  AppSettings.swift
//  UniOTP
//
//  Shared keys and defaults for user-configurable app preferences.
//

import Foundation

enum AppSettings {
    static let requiresAuthenticationKey = "requiresAuthentication"
    static let clearsClipboardKey = "clearsClipboardAutomatically"
    static let clipboardClearDelayKey = "clipboardClearDelay"
    static let iCloudKeychainBackupKey = "iCloudKeychainBackup"
    static let hasCompletedOnboardingKey = "hasCompletedOnboarding"

    static let defaultClipboardClearDelay = 30

    static var isICloudKeychainBackupEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: iCloudKeychainBackupKey) != nil else {
            return true
        }
        return defaults.bool(forKey: iCloudKeychainBackupKey)
    }
}
