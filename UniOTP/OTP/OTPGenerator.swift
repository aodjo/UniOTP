//
//  OTPGenerator.swift
//  UniOTP
//
//  HOTP (RFC 4226) and TOTP (RFC 6238) code generation using CryptoKit.
//

import Foundation
import CryptoKit

enum OTPAlgorithm: String, Codable, CaseIterable, Identifiable {
    case sha1 = "SHA1"
    case sha256 = "SHA256"
    case sha512 = "SHA512"

    var id: String { rawValue }
}

enum OTPGenerator {
    /// RFC 4226 HMAC-based one-time password.
    static func hotp(
        secret: Data,
        counter: UInt64,
        digits: Int,
        algorithm: OTPAlgorithm
    ) -> String {
        var bigEndianCounter = counter.bigEndian
        let counterData = withUnsafeBytes(of: &bigEndianCounter) { Data($0) }
        let key = SymmetricKey(data: secret)

        let digest: Data
        switch algorithm {
        case .sha1:
            digest = Data(HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: key))
        case .sha256:
            digest = Data(HMAC<SHA256>.authenticationCode(for: counterData, using: key))
        case .sha512:
            digest = Data(HMAC<SHA512>.authenticationCode(for: counterData, using: key))
        }

        // Dynamic truncation (RFC 4226 §5.3).
        let offset = Int(digest[digest.count - 1] & 0x0F)
        let binary =
            (UInt32(digest[offset] & 0x7F) << 24) |
            (UInt32(digest[offset + 1]) << 16) |
            (UInt32(digest[offset + 2]) << 8) |
            UInt32(digest[offset + 3])

        let clampedDigits = min(max(digits, 1), 9)
        let modulus = UInt32(pow(10, Double(clampedDigits)))
        let code = binary % modulus

        return String(format: "%0\(clampedDigits)d", code)
    }

    /// RFC 6238 time-based one-time password.
    static func totp(
        secret: Data,
        date: Date = Date(),
        period: TimeInterval = 30,
        digits: Int = 6,
        algorithm: OTPAlgorithm = .sha1
    ) -> String {
        let step = period > 0 ? period : 30
        let counter = UInt64(floor(date.timeIntervalSince1970 / step))
        return hotp(secret: secret, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// Seconds remaining in the current TOTP window for `date`.
    static func secondsRemaining(
        date: Date = Date(),
        period: TimeInterval = 30
    ) -> TimeInterval {
        let step = period > 0 ? period : 30
        let elapsed = date.timeIntervalSince1970.truncatingRemainder(dividingBy: step)
        return step - elapsed
    }
}
