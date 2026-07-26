//
//  Clipboard.swift
//  UniOTP
//
//  Cross-platform clipboard helper.
//

import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum Clipboard {
    @discardableResult
    static func copy(_ string: String) -> Int {
        #if canImport(UIKit)
        UIPasteboard.general.string = string
        return UIPasteboard.general.changeCount
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        return NSPasteboard.general.changeCount
        #else
        return 0
        #endif
    }

    static func clear(ifUnchanged changeCount: Int) {
        #if canImport(UIKit)
        guard UIPasteboard.general.changeCount == changeCount else { return }
        UIPasteboard.general.items = []
        #elseif canImport(AppKit)
        guard NSPasteboard.general.changeCount == changeCount else { return }
        NSPasteboard.general.clearContents()
        #endif
    }

    static func paste() -> String? {
        #if canImport(UIKit)
        return UIPasteboard.general.string
        #elseif canImport(AppKit)
        return NSPasteboard.general.string(forType: .string)
        #else
        return nil
        #endif
    }
}
