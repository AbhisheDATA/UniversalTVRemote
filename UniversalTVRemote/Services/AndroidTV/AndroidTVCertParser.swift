import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Parsed metadata and RSA public key extracted from an Android TV server X.509 certificate.
public struct AndroidTVCertInfo: Equatable, Sendable {
    public let commonName: String?
    public let model: String?
    public let macAddress: String?
    public let rsaModulus: Data
    public let rsaExponent: Data
    public let sha256Fingerprint: String

    public init(
        commonName: String?,
        model: String?,
        macAddress: String?,
        rsaModulus: Data,
        rsaExponent: Data,
        sha256Fingerprint: String
    ) {
        self.commonName = commonName
        self.model = model
        self.macAddress = macAddress
        self.rsaModulus = rsaModulus
        self.rsaExponent = rsaExponent
        self.sha256Fingerprint = sha256Fingerprint
    }
}

/// Self-contained DER X.509 certificate parser for Android TV Remote v2 certificates.
public enum AndroidTVCertParser {
    // OID 2.5.4.3 (id-at-commonName)
    private static let commonNameOID: [UInt8] = [0x55, 0x04, 0x03]
    // OID 1.2.840.113549.1.1.1 (rsaEncryption)
    private static let rsaEncryptionOID: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]

    private static let hexDigits: [Character] = Array("0123456789abcdef")

    /// Parses a DER-encoded X.509 certificate to extract subject CN metadata,
    /// RSA public key modulus/exponent (leading 0x00 stripped), and SHA-256 fingerprint.
    public static func parseCertificateDER(_ der: Data) throws -> AndroidTVCertInfo {
        guard !der.isEmpty else {
            throw TVDeviceError.certificateError("Certificate data is empty.")
        }

        var rootCursor = DERCursor(der)
        let certificateBytes = try rootCursor.expect(0x30, context: "X.509 Certificate")

        var certCursor = DERCursor(certificateBytes)
        let tbsBytes = try certCursor.expect(0x30, context: "TBSCertificate")

        var tbsCursor = DERCursor(tbsBytes)
        // Optional version field: [0] EXPLICIT Version DEFAULT v1
        if tbsCursor.peekTag() == 0xA0 {
            try tbsCursor.skip(context: "TBSCertificate.version")
        }

        _ = try tbsCursor.expect(0x02, context: "TBSCertificate.serialNumber")
        _ = try tbsCursor.expect(0x30, context: "TBSCertificate.signature")
        _ = try tbsCursor.expect(0x30, context: "TBSCertificate.issuer")
        _ = try tbsCursor.expect(0x30, context: "TBSCertificate.validity")

        let subjectBytes = try tbsCursor.expect(0x30, context: "TBSCertificate.subject")
        let spkiBytes = try tbsCursor.expect(0x30, context: "TBSCertificate.subjectPublicKeyInfo")

        let commonName = extractCommonName(fromSubjectDER: subjectBytes)
        let (modulus, exponent) = try extractRSAPublicKey(fromSPKIDER: spkiBytes)
        let metadata = commonName.map(parseCommonNameMetadata) ?? (model: nil, mac: nil)
        let fingerprint = sha256Fingerprint(of: der)

        return AndroidTVCertInfo(
            commonName: commonName,
            model: metadata.model,
            macAddress: metadata.mac,
            rsaModulus: modulus,
            rsaExponent: exponent,
            sha256Fingerprint: fingerprint
        )
    }

    /// Parses model and MAC address metadata from an Android TV certificate Common Name.
    /// Typically formatted as `atvremote/<board>/<device>/<model>/<MAC>`.
    public static func parseCommonNameMetadata(_ cn: String) -> (model: String?, mac: String?) {
        let trimmed = cn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }

        let parts = trimmed
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        guard let first = parts.first else { return (nil, nil) }

        if first.lowercased() == "atvremote" {
            if parts.count == 5 {
                let model = parts[3].isEmpty ? nil : parts[3]
                let mac = normalizedMacIfStrictlyFormatted(parts[4])
                return (model, mac)
            } else if parts.count > 5 {
                if let last = parts.last, let mac = normalizedMacIfStrictlyFormatted(last) {
                    let modelJoined = parts[3..<(parts.count - 1)].joined(separator: "/")
                    return (modelJoined.isEmpty ? nil : modelJoined, mac)
                }
                let model = parts[3].isEmpty ? nil : parts[3]
                let mac = parts.reversed().compactMap { normalizedMacIfStrictlyFormatted($0) }.first
                return (model, mac)
            } else if parts.count == 4 {
                if let mac = normalizedMacIfStrictlyFormatted(parts[3]) {
                    let model = parts[2].isEmpty ? nil : parts[2]
                    return (model, mac)
                }
                let model = parts[3].isEmpty ? nil : parts[3]
                return (model, nil)
            } else if parts.count == 3 {
                let model = parts[2].isEmpty ? nil : parts[2]
                return (model, nil)
            } else {
                return (nil, nil)
            }
        }

        if parts.count >= 2, let last = parts.last, let mac = normalizedMacIfStrictlyFormatted(last) {
            let modelJoined = parts[0..<(parts.count - 1)].joined(separator: "/")
            return (modelJoined.isEmpty ? nil : modelJoined, mac)
        }

        return (nil, nil)
    }

    /// Computes a colon-free lowercase hexadecimal SHA-256 fingerprint of raw DER bytes.
    public static func sha256Fingerprint(of der: Data) -> String {
        let digestBytes = computeSHA256(der)
        var output = String()
        output.reserveCapacity(digestBytes.count * 2)
        for byte in digestBytes {
            output.append(hexDigits[Int(byte >> 4)])
            output.append(hexDigits[Int(byte & 0x0F)])
        }
        return output
    }

    // MARK: - X.509 Extraction Helpers

    private static func extractCommonName(fromSubjectDER subjectBytes: Data) -> String? {
        var subjectCursor = DERCursor(subjectBytes)
        while subjectCursor.hasMore {
            guard let rdn = try? subjectCursor.readTLV(), rdn.tag == 0x31 else {
                continue
            }
            var rdnCursor = DERCursor(rdn.value)
            while rdnCursor.hasMore {
                guard let atv = try? rdnCursor.readTLV(), atv.tag == 0x30 else {
                    continue
                }
                var atvCursor = DERCursor(atv.value)
                guard let oidTLV = try? atvCursor.readTLV(),
                      oidTLV.tag == 0x06,
                      Array(oidTLV.value) == commonNameOID,
                      let valueTLV = try? atvCursor.readTLV(),
                      let decoded = decodeASN1String(tag: valueTLV.tag, data: valueTLV.value),
                      !decoded.isEmpty else {
                    continue
                }
                return decoded
            }
        }
        return nil
    }

    private static func decodeASN1String(tag: UInt8, data: Data) -> String? {
        switch tag {
        case 0x0C, 0x13, 0x16: // UTF8String, PrintableString, IA5String
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        case 0x14: // TeletexString (T.61)
            return String(data: data, encoding: .isoLatin1) ?? String(data: data, encoding: .utf8)
        case 0x1E: // BMPString
            return String(data: data, encoding: .utf16BigEndian)
        case 0x1C: // UniversalString
            return String(data: data, encoding: .utf32BigEndian)
        default:
            return String(data: data, encoding: .utf8)
        }
    }

    private static func extractRSAPublicKey(fromSPKIDER spkiBytes: Data) throws -> (modulus: Data, exponent: Data) {
        var spkiCursor = DERCursor(spkiBytes)
        let algorithmBytes = try spkiCursor.expect(0x30, context: "SubjectPublicKeyInfo.algorithm")
        var algCursor = DERCursor(algorithmBytes)
        let algOID = try algCursor.expect(0x06, context: "SubjectPublicKeyInfo.algorithm.oid")
        guard Array(algOID) == rsaEncryptionOID else {
            throw TVDeviceError.certificateError("TV certificate does not contain an RSA public key.")
        }

        let bitString = try spkiCursor.expect(0x03, context: "SubjectPublicKeyInfo.subjectPublicKey")
        guard bitString.count >= 2, bitString[bitString.startIndex] == 0x00 else {
            throw TVDeviceError.certificateError("Invalid RSA public key bit string encoding.")
        }

        let pkcs1Bytes = Data(bitString.dropFirst())
        var pkcs1Cursor = DERCursor(pkcs1Bytes)
        let rsaSeqBytes = try pkcs1Cursor.expect(0x30, context: "RSAPublicKey")

        var rsaCursor = DERCursor(rsaSeqBytes)
        let rawModulus = try rsaCursor.expect(0x02, context: "RSAPublicKey.modulus")
        let rawExponent = try rsaCursor.expect(0x02, context: "RSAPublicKey.publicExponent")

        let modulus = Data(rawModulus.drop(while: { $0 == 0x00 }))
        let exponent = Data(rawExponent.drop(while: { $0 == 0x00 }))

        guard !modulus.isEmpty, !exponent.isEmpty else {
            throw TVDeviceError.certificateError("RSA public key modulus or exponent is empty.")
        }

        return (modulus, exponent)
    }

    private static func normalizedMacIfStrictlyFormatted(_ raw: String) -> String? {
        let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF:-. ")
        guard !raw.isEmpty, raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return TVInputValidator.normalizeMacAddress(raw)
    }

    // MARK: - Minimal Self-Contained DER Cursor

    private struct DERCursor {
        private let bytes: Data
        private var offset: Int = 0

        init(_ data: Data) {
            self.bytes = Data(data)
        }

        var hasMore: Bool {
            offset < bytes.count
        }

        func peekTag() -> UInt8? {
            guard offset < bytes.count else { return nil }
            return bytes[offset]
        }

        mutating func readTLV() throws -> (tag: UInt8, value: Data) {
            guard offset < bytes.count else {
                throw TVDeviceError.certificateError("Unexpected end of DER data.")
            }

            let tag = bytes[offset]
            offset += 1

            guard offset < bytes.count else {
                throw TVDeviceError.certificateError("Truncated DER length byte.")
            }

            let lengthByte = bytes[offset]
            offset += 1

            let length: Int
            if lengthByte < 0x80 {
                length = Int(lengthByte)
            } else if lengthByte == 0x80 {
                throw TVDeviceError.certificateError("Indefinite DER lengths are not supported.")
            } else {
                let octetCount = Int(lengthByte & 0x7F)
                guard octetCount >= 1, octetCount <= 4 else {
                    throw TVDeviceError.certificateError("Unsupported DER length field size.")
                }
                guard octetCount <= bytes.count - offset else {
                    throw TVDeviceError.certificateError("Truncated DER extended length.")
                }
                var accumulated: UInt64 = 0
                for _ in 0..<octetCount {
                    accumulated = (accumulated << 8) | UInt64(bytes[offset])
                    offset += 1
                }
                guard accumulated <= UInt64(Int.max) else {
                    throw TVDeviceError.certificateError("DER length overflows integer bounds.")
                }
                length = Int(accumulated)
            }

            guard length <= bytes.count - offset else {
                throw TVDeviceError.certificateError("DER element length exceeds available bytes.")
            }

            let value = Data(bytes[offset..<(offset + length)])
            offset += length
            return (tag, value)
        }

        mutating func expect(_ expectedTag: UInt8, context: String) throws -> Data {
            let tlv = try readTLV()
            guard tlv.tag == expectedTag else {
                let actualHex = String(format: "0x%02X", tlv.tag)
                let expectedHex = String(format: "0x%02X", expectedTag)
                throw TVDeviceError.certificateError(
                    "Invalid DER tag in \(context): expected \(expectedHex), got \(actualHex)."
                )
            }
            return tlv.value
        }

        mutating func skip(context: String) throws {
            do {
                _ = try readTLV()
            } catch {
                throw TVDeviceError.certificateError("Failed to skip DER field \(context).")
            }
        }
    }

    // MARK: - SHA-256

    private static func computeSHA256(_ data: Data) -> [UInt8] {
        #if canImport(CryptoKit)
        return Array(SHA256.hash(data: data))
        #else
        return pureSwiftSHA256(data)
        #endif
    }

    #if !canImport(CryptoKit)
    private static let sha256InitialHash: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]

    private static let sha256RoundConstants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    private static func rotateRight(_ value: UInt32, by count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static func pureSwiftSHA256(_ data: Data) -> [UInt8] {
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) &* 8
        message.append(0x80)
        while (message.count % 64) != 56 {
            message.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> shift) & 0xFF))
        }

        var h = sha256InitialHash
        var w = [UInt32](repeating: 0, count: 64)

        var chunkOffset = 0
        while chunkOffset < message.count {
            for i in 0..<16 {
                let base = chunkOffset + (i * 4)
                w[i] = (UInt32(message[base]) << 24)
                    | (UInt32(message[base + 1]) << 16)
                    | (UInt32(message[base + 2]) << 8)
                    | UInt32(message[base + 3])
            }
            for i in 16..<64 {
                let s0 = rotateRight(w[i - 15], by: 7) ^ rotateRight(w[i - 15], by: 18) ^ (w[i - 15] >> 3)
                let s1 = rotateRight(w[i - 2], by: 17) ^ rotateRight(w[i - 2], by: 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]

            for i in 0..<64 {
                let s1 = rotateRight(e, by: 6) ^ rotateRight(e, by: 11) ^ rotateRight(e, by: 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ sha256RoundConstants[i] &+ w[i]
                let s0 = rotateRight(a, by: 2) ^ rotateRight(a, by: 13) ^ rotateRight(a, by: 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                hh = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
            h[5] = h[5] &+ f
            h[6] = h[6] &+ g
            h[7] = h[7] &+ hh

            chunkOffset += 64
        }

        var digest = [UInt8]()
        digest.reserveCapacity(32)
        for word in h {
            digest.append(UInt8((word >> 24) & 0xFF))
            digest.append(UInt8((word >> 16) & 0xFF))
            digest.append(UInt8((word >> 8) & 0xFF))
            digest.append(UInt8(word & 0xFF))
        }
        return digest
    }
    #endif
}
