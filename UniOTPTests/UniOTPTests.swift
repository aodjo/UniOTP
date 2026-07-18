//
//  UniOTPTests.swift
//  UniOTPTests
//
//  Created by aodjo on 7/18/26.
//

import Testing
import Foundation
@testable import UniOTP

struct UniOTPTests {

    // MARK: - Base32

    @Test func base32DecodesKnownVector() throws {
        // "Hello!\xDE\xAD\xBE\xEF" is the canonical RFC 4648 example "JBSWY3DPEHPK3PXP".
        let data = try #require(Base32.decode("JBSWY3DPEHPK3PXP"))
        #expect(Array(data) == [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x21, 0xDE, 0xAD, 0xBE, 0xEF])
    }

    @Test func base32IgnoresFormattingAndCase() throws {
        let a = try #require(Base32.decode("jbsw y3dp ehpk 3pxp"))
        let b = try #require(Base32.decode("JBSWY3DPEHPK3PXP"))
        #expect(a == b)
    }

    @Test func base32RejectsInvalidCharacters() {
        #expect(Base32.decode("0189") == nil) // 0, 1, 8, 9 are outside the alphabet
    }

    @Test func base32RoundTrip() throws {
        let secret = Data((0..<20).map { _ in UInt8.random(in: 0...255) })
        let encoded = Base32.encode(secret)
        let decoded = try #require(Base32.decode(encoded))
        #expect(decoded == secret)
    }

    // MARK: - TOTP (RFC 6238 Appendix B test vectors)

    /// The RFC 6238 seed is the ASCII string "12345678901234567890".
    private let sha1Seed = Data("12345678901234567890".utf8)

    @Test(arguments: [
        (59 as TimeInterval, "94287082"),
        (1111111109, "07081804"),
        (1111111111, "14050471"),
        (1234567890, "89005924"),
        (2000000000, "69279037"),
        (20000000000, "65353130"),
    ])
    func totpMatchesRFC6238(time: TimeInterval, expected: String) {
        let code = OTPGenerator.totp(
            secret: sha1Seed,
            date: Date(timeIntervalSince1970: time),
            period: 30,
            digits: 8,
            algorithm: .sha1
        )
        #expect(code == expected)
    }

    @Test func secondsRemainingWrapsWithinPeriod() {
        let atStart = OTPGenerator.secondsRemaining(date: Date(timeIntervalSince1970: 0), period: 30)
        #expect(atStart == 30)
        let midway = OTPGenerator.secondsRemaining(date: Date(timeIntervalSince1970: 10), period: 30)
        #expect(midway == 20)
    }

    // MARK: - otpauth:// URI parsing

    @Test func parsesFullOTPAuthURI() throws {
        let uri = try #require(OTPAuthURI(string:
            "otpauth://totp/GitHub:octocat@example.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&algorithm=SHA256&digits=7&period=45"
        ))
        #expect(uri.type == .totp)
        #expect(uri.issuer == "GitHub")
        #expect(uri.account == "octocat@example.com")
        #expect(uri.algorithm == .sha256)
        #expect(uri.digits == 7)
        #expect(uri.period == 45)
        #expect(uri.secret == Base32.decode("JBSWY3DPEHPK3PXP"))
    }

    @Test func fallsBackToDefaultsAndLabelIssuer() throws {
        let uri = try #require(OTPAuthURI(string:
            "otpauth://totp/ACME%20Co:alice?secret=JBSWY3DPEHPK3PXP"
        ))
        #expect(uri.issuer == "ACME Co")
        #expect(uri.account == "alice")
        #expect(uri.algorithm == .sha1)
        #expect(uri.digits == 6)
        #expect(uri.period == 30)
    }

    @Test func rejectsNonOTPAuthAndMissingSecret() {
        #expect(OTPAuthURI(string: "https://example.com") == nil)
        #expect(OTPAuthURI(string: "otpauth://totp/NoSecret?issuer=Test") == nil)
    }

    // MARK: - Model

    @Test func accountProducesCodeFromURI() throws {
        let uri = try #require(OTPAuthURI(string:
            "otpauth://totp/Test:me?secret=JBSWY3DPEHPK3PXP&digits=6&period=30"
        ))
        let account = OTPAccount(uri: uri)
        let code = account.code(at: Date(timeIntervalSince1970: 0))
        let allDigits = code.allSatisfy { $0.isNumber }
        #expect(code.count == 6)
        #expect(allDigits)
    }
}
