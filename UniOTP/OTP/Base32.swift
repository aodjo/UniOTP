//
//  Base32.swift
//  UniOTP
//
//  RFC 4648 Base32 encoding/decoding used for OTP shared secrets.
//

import Foundation

enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    private static let lookup: [Character: UInt8] = {
        var map = [Character: UInt8]()
        for (index, character) in alphabet.enumerated() {
            map[character] = UInt8(index)
        }
        return map
    }()

    /// Decodes a Base32 string into raw bytes.
    ///
    /// Whitespace, dashes and `=` padding are ignored, and input is treated
    /// case-insensitively, matching how `otpauth` secrets are shared in the wild.
    /// Returns `nil` if the string contains characters outside the alphabet.
    static func decode(_ string: String) -> Data? {
        let normalized = string
            .uppercased()
            .filter { $0 != " " && $0 != "-" && $0 != "=" }

        guard !normalized.isEmpty else { return nil }

        var buffer: UInt = 0
        var bitsInBuffer = 0
        var output = [UInt8]()
        output.reserveCapacity(normalized.count * 5 / 8)

        for character in normalized {
            guard let value = lookup[character] else { return nil }
            buffer = (buffer << 5) | UInt(value)
            bitsInBuffer += 5
            if bitsInBuffer >= 8 {
                bitsInBuffer -= 8
                output.append(UInt8((buffer >> UInt(bitsInBuffer)) & 0xFF))
            }
        }

        return Data(output)
    }

    /// Encodes raw bytes into an unpadded, uppercase Base32 string.
    static func encode(_ data: Data) -> String {
        guard !data.isEmpty else { return "" }

        var buffer: UInt = 0
        var bitsInBuffer = 0
        var result = ""
        result.reserveCapacity((data.count * 8 + 4) / 5)

        for byte in data {
            buffer = (buffer << 8) | UInt(byte)
            bitsInBuffer += 8
            while bitsInBuffer >= 5 {
                bitsInBuffer -= 5
                let index = Int((buffer >> UInt(bitsInBuffer)) & 0x1F)
                result.append(alphabet[index])
            }
        }

        if bitsInBuffer > 0 {
            let index = Int((buffer << UInt(5 - bitsInBuffer)) & 0x1F)
            result.append(alphabet[index])
        }

        return result
    }
}
