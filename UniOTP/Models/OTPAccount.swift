//
//  OTPAccount.swift
//  UniOTP
//
//  Persistent record for a single time-based OTP account. The shared secret
//  itself lives in the Keychain (see `KeychainStore`); this model only stores
//  the `secretID` that points at it.
//

import Foundation
import SwiftData

@Model
final class OTPAccount {
    // NOTE: Every stored property has a default value. CloudKit-backed SwiftData
    // stores require all non-optional attributes to be optional or defaulted.
    /// Service name, e.g. "GitHub".
    // Linked rows exist only in memory and are never saved to the iCloud model.
    @Transient var vaultSecret: Data? = nil
    var issuer: String = ""
    /// User identifier within the service, e.g. "you@example.com".
    var account: String = ""
    /// Keychain item identifier for the raw shared secret.
    var secretID: String = ""
    /// Stored raw value of `OTPAlgorithm`.
    var algorithmRaw: String = OTPAlgorithm.sha1.rawValue
    var digits: Int = 6
    var period: Int = 30
    var createdAt: Date = Date()
    /// Manual ordering index for the list.
    var sortIndex: Int = 0

    init(
        issuer: String,
        account: String,
        secretID: String,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30,
        sortIndex: Int = 0,
        createdAt: Date = Date()
    ) {
        self.issuer = issuer
        self.account = account
        self.secretID = secretID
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

    /// The shared secret, fetched from the Keychain. Empty if it can't be read.
    var secret: Data {
        vaultSecret ?? KeychainStore.load(id: secretID) ?? Data()
    }

    /// A user-facing title, falling back to the account when no issuer is set.
    var displayName: String {
        issuer.isEmpty ? account : issuer
    }

    /// The current TOTP code at `date`, or a placeholder if the secret is missing.
    func code(at date: Date = Date()) -> String {
        let secret = self.secret
        guard !secret.isEmpty else {
            return String(repeating: "•", count: max(digits, 1))
        }
        return OTPGenerator.totp(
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

// MARK: - Keychain-backed lifecycle

extension OTPAccount {
    /// Creates an account, saving its secret to the Keychain and inserting the
    /// model into `context`. Throws if the secret can't be stored.
    @discardableResult
    static func create(
        secret: Data,
        issuer: String,
        account: String,
        algorithm: OTPAlgorithm = .sha1,
        digits: Int = 6,
        period: Int = 30,
        sortIndex: Int = 0,
        in context: ModelContext
    ) throws -> OTPAccount {
        let secretID = UUID().uuidString
        try KeychainStore.save(secret, id: secretID)

        let model = OTPAccount(
            issuer: issuer,
            account: account,
            secretID: secretID,
            algorithm: algorithm,
            digits: digits,
            period: period,
            sortIndex: sortIndex
        )
        context.insert(model)
        do {
            // Hand the change to CloudKit mirroring before dismissing the sheet.
            try context.save()
        } catch {
            context.delete(model)
            KeychainStore.delete(id: secretID)
            throw error
        }
        return model
    }

    /// Creates an account from a parsed `otpauth://` URI.
    @discardableResult
    static func create(
        uri: OTPAuthURI,
        sortIndex: Int = 0,
        in context: ModelContext
    ) throws -> OTPAccount {
        try create(
            secret: uri.secret,
            issuer: uri.issuer,
            account: uri.account,
            algorithm: uri.algorithm,
            digits: uri.digits,
            period: uri.period,
            sortIndex: sortIndex,
            in: context
        )
    }

    func deleteAndSave(in context: ModelContext) throws {
        guard modelContext === context else { return }
        let id = secretID
        if context.hasChanges { try context.save() }
        do {
            context.delete(self)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        KeychainStore.delete(id: id)
    }

    static func saveOrder(_ accounts: [OTPAccount], in context: ModelContext) throws {
        if context.hasChanges { try context.save() }
        do {
            for (index, account) in accounts.enumerated() where account.sortIndex != index {
                account.sortIndex = index
            }
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
    }
}
