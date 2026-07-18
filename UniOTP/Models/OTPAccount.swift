//
//  OTPAccount.swift
//  UniOTP
//
//  Persistent record for a single time-based OTP account.
//

import Foundation
import SwiftData

@Model
final class OTPAccount {
    /// Service name, e.g. "GitHub".
    var issuer: String
    /// User identifier within the service, e.g. "you@example.com".
    var account: String
    /// Raw (Base32-decoded) shared secret bytes.
    var secret: Data
    /// Stored raw value of `OTPAlgorithm`.
    var algorithmRaw: String
    var digits: Int
    var period: Int
    var createdAt: Date
    /// Manual ordering index for the list.
    var sortIndex: Int

    init(
        issuer: String,
        account: String,
        secret: Data,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30,
        sortIndex: Int = 0,
        createdAt: Date = Date()
    ) {
        self.issuer = issuer
        self.account = account
        self.secret = secret
        self.algorithmRaw = algorithm.rawValue
        self.digits = digits
        self.period = period
        self.sortIndex = sortIndex
        self.createdAt = createdAt
    }

    var algorithm: OTPAlgorithm {
        get { OTPAlgorithm(rawValue: algorithmRaw) ?? .sha1 }
        set { algorithmRaw = newValue.rawValue }
    }

    /// A user-facing title, falling back to the account when no issuer is set.
    var displayName: String {
        issuer.isEmpty ? account : issuer
    }

    /// The current TOTP code at `date`.
    func code(at date: Date = Date()) -> String {
        OTPGenerator.totp(
            secret: secret,
            date: date,
            period: TimeInterval(period),
            digits: digits,
            algorithm: algorithm
        )
    }

    /// The code with a thin space grouping it into halves for readability.
    func formattedCode(at date: Date = Date()) -> String {
        let raw = code(at: date)
        let middle = raw.index(raw.startIndex, offsetBy: raw.count / 2)
        return raw[..<middle] + "\u{2009}" + raw[middle...]
    }

    /// Seconds left before the code rotates.
    func secondsRemaining(at date: Date = Date()) -> Int {
        Int(ceil(OTPGenerator.secondsRemaining(date: date, period: TimeInterval(period))))
    }

    /// Progress through the current window, 0...1 (0 = just rotated).
    func progress(at date: Date = Date()) -> Double {
        let step = TimeInterval(period > 0 ? period : 30)
        let remaining = OTPGenerator.secondsRemaining(date: date, period: step)
        return 1 - (remaining / step)
    }
}

extension OTPAccount {
    /// Builds an account from a parsed `otpauth://` URI.
    convenience init(uri: OTPAuthURI, sortIndex: Int = 0) {
        self.init(
            issuer: uri.issuer,
            account: uri.account,
            secret: uri.secret,
            algorithm: uri.algorithm,
            digits: uri.digits,
            period: uri.period,
            sortIndex: sortIndex
        )
    }
}
