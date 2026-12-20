//
//  CodeCopier.swift
//  UniOTP
//
//  Copying a code means the same thing everywhere: put it on the clipboard,
//  flash a confirmation, and wipe the clipboard again a little later. The list,
//  the desktop list and the menu bar all share this one implementation.
//

import Foundation
import SwiftData

@MainActor
@Observable
final class CodeCopier {
    /// The account whose code was copied most recently, while the
    /// confirmation is still on screen.
    private(set) var copiedAccountID: PersistentIdentifier?

    private var confirmationTask: Task<Void, Never>?
    private var clipboardClearTask: Task<Void, Never>?

    /// How long the "Copied" confirmation stays up.
    private let confirmationDuration: Duration = .seconds(1.6)

    func copy(_ code: String, for account: OTPAccount) {
        let changeCount = Clipboard.copy(code)
        copiedAccountID = account.persistentModelID

        confirmationTask?.cancel()
        confirmationTask = Task { [confirmationDuration] in
            try? await Task.sleep(for: confirmationDuration)
            guard !Task.isCancelled else { return }
            copiedAccountID = nil
        }

        scheduleClipboardClear(changeCount: changeCount)
    }

    func isCopied(_ account: OTPAccount) -> Bool {
        copiedAccountID == account.persistentModelID
    }

    private func scheduleClipboardClear(changeCount: Int) {
        clipboardClearTask?.cancel()
        guard AppSettings.clearsClipboardAutomatically else { return }

        let delay = AppSettings.clipboardClearDelay
        clipboardClearTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            Clipboard.clear(ifUnchanged: changeCount)
        }
    }
}
