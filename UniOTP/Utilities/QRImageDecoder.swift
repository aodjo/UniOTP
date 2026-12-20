//
//  QRImageDecoder.swift
//  UniOTP
//
//  Reads QR codes out of still images. The Mac has no camera path for setup,
//  so accounts arrive as a screenshot, a saved image, or a pasted picture.
//

#if os(macOS)
import AppKit
import CoreImage
import UniformTypeIdentifiers

enum QRImageDecoder {
    /// Image types we accept from the file importer and drag-and-drop.
    static let supportedTypes: [UTType] = [.image]

    /// Decodes the first usable QR payload in `image`.
    static func decode(_ image: NSImage) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return decode(CIImage(cgImage: cgImage))
    }

    /// Decodes a QR payload from an image file, honouring the sandbox's
    /// security-scoped access for user-selected files.
    static func decode(contentsOf url: URL) -> String? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let image = CIImage(contentsOf: url) else { return nil }
        return decode(image)
    }

    /// Decodes a QR payload from an image sitting on the pasteboard, so a
    /// screenshot taken with ⌘⇧4 can be pasted straight in.
    static func decodeFromPasteboard() -> String? {
        guard let image = NSImage(pasteboard: .general) else { return nil }
        return decode(image)
    }

    /// True when the pasteboard carries an image we could try to decode.
    static var pasteboardHasImage: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private static func decode(_ image: CIImage) -> String? {
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let messages = (detector?.features(in: image) as? [CIQRCodeFeature] ?? [])
            .compactMap(\.messageString)

        // A screenshot may catch more than one code; prefer an actual key URI.
        return messages.first { OTPAuthURI(string: $0) != nil } ?? messages.first
    }
}
#endif
