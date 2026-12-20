//
//  QRImageDecoderTests.swift
//  UniOTPTests
//
//  The Mac has no camera path, so reading a QR out of a still image is the
//  only way an account gets added by scanning. Cover it.
//

#if os(macOS)
import Testing
import Foundation
import AppKit
import CoreImage
@testable import UniOTP

struct QRImageDecoderTests {
    private static let sampleURI =
        "otpauth://totp/Example%20Corp:mac@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example%20Corp&digits=6&period=30"

    // MARK: - Helpers

    /// Renders `message` as a QR code, scaled up so the detector has pixels to work with.
    private func qrImage(_ message: String, scale: CGFloat = 8) throws -> NSImage {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(message.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let output = try #require(filter.outputImage)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return nsImage(from: output)
    }

    private func nsImage(from ciImage: CIImage) -> NSImage {
        let rep = NSCIImageRep(ciImage: ciImage)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    private func writePNG(_ image: NSImage, named name: String) throws -> URL {
        let tiff = try #require(image.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        let url = URL.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString).png")
        try png.write(to: url)
        return url
    }

    // MARK: - Tests

    @Test func decodesKeyURIFromImage() throws {
        let payload = try #require(QRImageDecoder.decode(qrImage(Self.sampleURI)))
        #expect(payload == Self.sampleURI)

        let parsed = try #require(OTPAuthURI(string: payload))
        #expect(parsed.issuer == "Example Corp")
        #expect(parsed.account == "mac@example.com")
        #expect(parsed.digits == 6)
        #expect(parsed.period == 30)
    }

    @Test func decodesKeyURIFromFileOnDisk() throws {
        let url = try writePNG(try qrImage(Self.sampleURI), named: "key-uri")
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(QRImageDecoder.decode(contentsOf: url) == Self.sampleURI)
    }

    @Test func returnsNilWhenImageHasNoQRCode() throws {
        let blank = NSImage(size: NSSize(width: 200, height: 200))
        blank.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 200, height: 200).fill()
        blank.unlockFocus()

        #expect(QRImageDecoder.decode(blank) == nil)
    }

    @Test func returnsNilForAFileThatIsNotAnImage() throws {
        let url = URL.temporaryDirectory.appending(path: "not-an-image-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(QRImageDecoder.decode(contentsOf: url) == nil)
    }

    /// A screenshot of a setup page often catches more than one code; the key
    /// URI is the one worth importing, wherever it happens to sit.
    @Test func prefersTheKeyURIWhenTheImageHoldsSeveralCodes() throws {
        let decoy = try qrImage("https://example.com/help")
        let key = try qrImage(Self.sampleURI)

        let canvas = NSImage(size: NSSize(width: decoy.size.width + key.size.width + 40,
                                          height: max(decoy.size.height, key.size.height)))
        canvas.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: canvas.size).fill()
        // Decoy first, so a naive "first feature wins" would pick the wrong one.
        decoy.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        key.draw(at: NSPoint(x: decoy.size.width + 40, y: 0),
                 from: .zero, operation: .sourceOver, fraction: 1)
        canvas.unlockFocus()

        #expect(QRImageDecoder.decode(canvas) == Self.sampleURI)
    }
}
#endif
