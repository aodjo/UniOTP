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
    /// macOS only: whether the status-bar item is installed.
    static let showsMenuBarExtraKey = "showsMenuBarExtra"

    static let defaultClipboardClearDelay = 30

    static var isICloudKeychainBackupEnabled: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: iCloudKeychainBackupKey) != nil else {
            return true
        }
        return defaults.bool(forKey: iCloudKeychainBackupKey)
    }

    static var clearsClipboardAutomatically: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: clearsClipboardKey) != nil else {
            return true
        }
        return defaults.bool(forKey: clearsClipboardKey)
    }

    static var clipboardClearDelay: Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: clipboardClearDelayKey) != nil else {
            return defaultClipboardClearDelay
        }
        return defaults.integer(forKey: clipboardClearDelayKey)
    }

    static var requiresAuthentication: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: requiresAuthenticationKey) != nil else {
            return true
        }
        return defaults.bool(forKey: requiresAuthenticationKey)
    }
}
