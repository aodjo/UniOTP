//
//  OTPAuthURI.swift
//  UniOTP
//
//  Parser for the `otpauth://` Key URI format used by QR codes and shared links.
//  https://github.com/google/google-authenticator/wiki/Key-Uri-Format
//

import Foundation

struct OTPAuthURI {
    enum OTPType: String {
        case totp
        case hotp
    }

    var type: OTPType
    var issuer: String
    var account: String
    var secret: Data
    var algorithm: OTPAlgorithm
    var digits: Int
    var period: Int
    var counter: UInt64

    init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        self.init(url: url)
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == "otpauth" else { return nil }
        guard let host = url.host?.lowercased(), let type = OTPType(rawValue: host) else { return nil }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let queryItems = components.queryItems ?? []
        func query(_ name: String) -> String? {
            queryItems.first { $0.name.lowercased() == name }?.value
        }

        // The label is "Issuer:Account" (issuer optional). It arrives percent-encoded.
        let label = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        var labelIssuer: String?
        var labelAccount = label
        if let separator = label.range(of: ":") {
            labelIssuer = String(label[..<separator.lowerBound]).trimmingCharacters(in: .whitespaces)
            labelAccount = String(label[separator.upperBound...]).trimmingCharacters(in: .whitespaces)
        }

        guard let secretString = query("secret"),
              let secretData = Base32.decode(secretString),
              !secretData.isEmpty else {
            return nil
        }

        self.type = type
        self.secret = secretData
        self.issuer = query("issuer") ?? labelIssuer ?? ""
        self.account = labelAccount
        self.algorithm = query("algorithm").flatMap { OTPAlgorithm(rawValue: $0.uppercased()) } ?? .sha1
        self.digits = query("digits").flatMap(Int.init) ?? 6
        self.period = query("period").flatMap(Int.init) ?? 30
        self.counter = query("counter").flatMap(UInt64.init) ?? 0
    }
}
