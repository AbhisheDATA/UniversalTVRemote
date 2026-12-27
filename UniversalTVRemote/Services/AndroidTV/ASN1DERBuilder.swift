import Foundation

/// Parsed ASN.1 DER TLV element with slice-safe byte offsets.
public struct DERElement: Equatable, Sendable {
    public let tag: UInt8
    public let headerOffset: Int
    public let contentOffset: Int
    public let contentLength: Int
    public let nextOffset: Int
    public let content: Data
    public let raw: Data

    public var isConstructed: Bool { (tag & 0x20) != 0 }
    public var tagClass: UInt8 { (tag & 0xC0) >> 6 }
    public var tagNumber: UInt8 { tag & 0x1F }

    public init(
        tag: UInt8,
        headerOffset: Int,
        contentOffset: Int,
        contentLength: Int,
        nextOffset: Int,
        content: Data,
        raw: Data
    ) {
        self.tag = tag
        self.headerOffset = headerOffset
        self.contentOffset = contentOffset
        self.contentLength = contentLength
        self.nextOffset = nextOffset
        self.content = content
        self.raw = raw
    }
}

/// Pure-Foundation ASN.1 DER encoder and lightweight reader for X.509 certificates and RSA keys.
public enum ASN1DERBuilder {
    // MARK: - Encoding

    /// Encodes a DER definite length field.
    public static func length(_ count: Int) -> Data {
        let nonNegative = max(0, count)
        if nonNegative < 0x80 {
            return Data([UInt8(nonNegative)])
        }

        var value = nonNegative
        var bytes: [UInt8] = []
        while value > 0 {
            bytes.append(UInt8(value & 0xFF))
            value >>= 8
        }
        bytes.reverse()

        var out = Data([UInt8(0x80 | bytes.count)])
        out.append(contentsOf: bytes)
        return out
    }

    /// Encodes a single-byte-tag DER TLV element.
    public static func tlv(tag: UInt8, content: Data) -> Data {
        var out = Data([tag])
        out.append(length(content.count))
        out.append(content)
        return out
    }

    /// Encodes a non-negative big-endian magnitude as a canonical positive DER INTEGER,
    /// stripping redundant leading zero bytes and prepending `0x00` if the MSB is set.
    public static func integer(_ unsignedBigEndian: Data) -> Data {
        let trimmed = unsignedBigEndian.drop(while: { $0 == 0 })
        var content = trimmed.isEmpty ? Data([0x00]) : Data(trimmed)
        if let first = content.first, (first & 0x80) != 0 {
            content.insert(0x00, at: 0)
        }
        return tlv(tag: 0x02, content: content)
    }

    /// Encodes a signed Swift `Int` as a minimal DER INTEGER (handles positive, zero, and negative values).
    public static func smallInteger(_ value: Int) -> Data {
        if value >= 0 {
            var remaining = UInt64(value)
            var bytes: [UInt8] = []
            repeat {
                bytes.append(UInt8(remaining & 0xFF))
                remaining >>= 8
            } while remaining > 0
            bytes.reverse()
            return integer(Data(bytes))
        }

        let bitPattern = UInt64(bitPattern: Int64(value))
        var bytes: [UInt8] = []
        for shift in stride(from: 56, through: 0, by: -8) {
            bytes.append(UInt8((bitPattern >> UInt64(shift)) & 0xFF))
        }
        while bytes.count > 1 && bytes[0] == 0xFF && (bytes[1] & 0x80) != 0 {
            bytes.removeFirst()
        }
        return tlv(tag: 0x02, content: Data(bytes))
    }

    /// Encodes a DER BIT STRING (`unusedBits` defaults to `0`).
    public static func bitString(_ data: Data, unusedBits: UInt8 = 0) -> Data {
        var content = Data([unusedBits])
        content.append(data)
        return tlv(tag: 0x03, content: content)
    }

    /// Encodes a DER OCTET STRING.
    public static func octetString(_ data: Data) -> Data {
        tlv(tag: 0x04, content: data)
    }

    /// Encodes a DER NULL (`05 00`).
    public static func null() -> Data {
        Data([0x05, 0x00])
    }

    /// Encodes a DER BOOLEAN (`0xFF` for true, `0x00` for false per X.690 DER rules).
    public static func boolean(_ value: Bool) -> Data {
        tlv(tag: 0x01, content: Data([value ? 0xFF : 0x00]))
    }

    /// Encodes a DER UTF8String.
    public static func utf8String(_ string: String) -> Data {
        tlv(tag: 0x0C, content: Data(string.utf8))
    }

    /// Encodes a DER PrintableString.
    public static func printableString(_ string: String) -> Data {
        tlv(tag: 0x13, content: Data(string.utf8))
    }

    /// Encodes an ASN.1 OBJECT IDENTIFIER from its integer arcs (e.g. `[1, 2, 840, 113549, 1, 1, 11]`).
    public static func objectIdentifier(_ arcs: [UInt64]) -> Data {
        guard arcs.count >= 2 else {
            return tlv(tag: 0x06, content: Data())
        }
        let firstArc = arcs[0]
        let secondArc = arcs[1]
        guard firstArc <= 2, (firstArc == 2 || secondArc < 40) else {
            return tlv(tag: 0x06, content: Data())
        }

        var content = Data()
        content.append(contentsOf: encodeBase128(firstArc * 40 + secondArc))
        for arc in arcs.dropFirst(2) {
            content.append(contentsOf: encodeBase128(arc))
        }
        return tlv(tag: 0x06, content: content)
    }

    /// Encodes a UTC timestamp as DER UTCTime (`YYMMDDHHMMSSZ`).
    public static func utcTime(_ date: Date) -> Data {
        let components = utcComponents(from: date)
        let year = (((components.year ?? 0) % 100) + 100) % 100
        let month = components.month ?? 1
        let day = components.day ?? 1
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let second = components.second ?? 0
        let formatted = "\(twoDigit(year))\(twoDigit(month))\(twoDigit(day))\(twoDigit(hour))\(twoDigit(minute))\(twoDigit(second))Z"
        return tlv(tag: 0x17, content: Data(formatted.utf8))
    }

    /// Encodes a UTC timestamp as DER GeneralizedTime (`YYYYMMDDHHMMSSZ`).
    public static func generalizedTime(_ date: Date) -> Data {
        let components = utcComponents(from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let second = components.second ?? 0
        let formatted = "\(fourDigit(year))\(twoDigit(month))\(twoDigit(day))\(twoDigit(hour))\(twoDigit(minute))\(twoDigit(second))Z"
        return tlv(tag: 0x18, content: Data(formatted.utf8))
    }

    /// Encodes an X.509 validity timestamp per RFC 5280 §4.1.2.5
    /// (UTCTime through 2049, GeneralizedTime for 2050 and later).
    public static func x509Time(_ date: Date) -> Data {
        let year = utcComponents(from: date).year ?? 1970
        if (1950...2049).contains(year) {
            return utcTime(date)
        }
        return generalizedTime(date)
    }

    /// Encodes a DER SEQUENCE (`0x30`).
    public static func sequence(_ items: [Data]) -> Data {
        var content = Data()
        let total = items.reduce(0) { $0 + $1.count }
        content.reserveCapacity(total)
        for item in items {
            content.append(item)
        }
        return tlv(tag: 0x30, content: content)
    }

    /// Encodes a DER SET (`0x31`), lexicographically sorting elements per X.690 §11.6.
    public static func set(_ items: [Data]) -> Data {
        let sorted = items.sorted { $0.lexicographicallyPrecedes($1) }
        var content = Data()
        let total = sorted.reduce(0) { $0 + $1.count }
        content.reserveCapacity(total)
        for item in sorted {
            content.append(item)
        }
        return tlv(tag: 0x31, content: content)
    }

    /// Encodes a context-specific DER element (`[tag]` implicit or explicit).
    public static func contextSpecific(tag: Int, constructed: Bool, content: Data) -> Data {
        let safeTag = max(0, tag)
        let classAndForm: UInt8 = 0x80 | (constructed ? 0x20 : 0x00)
        if safeTag < 31 {
            return tlv(tag: classAndForm | UInt8(safeTag), content: content)
        }

        var out = Data([classAndForm | 0x1F])
        out.append(contentsOf: encodeBase128(UInt64(safeTag)))
        out.append(length(content.count))
        out.append(content)
        return out
    }

    // MARK: - Decoding

    /// Parses a single DER TLV element starting at relative `offset` (0-based within `data`).
    public static func parseDERElement(_ data: Data, at offset: Int = 0) throws -> DERElement {
        let count = data.count
        guard offset >= 0, offset < count else {
            throw TVDeviceError.certificateError("Truncated DER element.")
        }

        let base = data.startIndex
        let tag = data[base + offset]
        guard (tag & 0x1F) != 0x1F else {
            throw TVDeviceError.certificateError("Unsupported high-tag-number DER element.")
        }

        guard offset + 1 < count else {
            throw TVDeviceError.certificateError("Truncated DER length.")
        }

        let firstLengthByte = data[base + offset + 1]
        let contentOffset: Int
        let contentLength: Int

        if (firstLengthByte & 0x80) == 0 {
            contentOffset = offset + 2
            contentLength = Int(firstLengthByte)
        } else {
            let lengthByteCount = Int(firstLengthByte & 0x7F)
            guard lengthByteCount > 0, lengthByteCount <= 4 else {
                throw TVDeviceError.certificateError("Invalid DER length encoding.")
            }
            guard offset + 2 <= count - lengthByteCount else {
                throw TVDeviceError.certificateError("Truncated long-form DER length.")
            }

            var lengthValue: UInt64 = 0
            for index in 0..<lengthByteCount {
                lengthValue = (lengthValue << 8) | UInt64(data[base + offset + 2 + index])
            }
            contentOffset = offset + 2 + lengthByteCount
            guard lengthValue <= UInt64(count - contentOffset),
                  let exactLength = Int(exactly: lengthValue) else {
                throw TVDeviceError.certificateError("DER element length exceeds available bytes.")
            }
            contentLength = exactLength
        }

        guard contentLength <= count - contentOffset else {
            throw TVDeviceError.certificateError("Truncated DER element content.")
        }

        let nextOffset = contentOffset + contentLength
        let content = Data(data[(base + contentOffset)..<(base + nextOffset)])
        let raw = Data(data[(base + offset)..<(base + nextOffset)])

        return DERElement(
            tag: tag,
            headerOffset: offset,
            contentOffset: contentOffset,
            contentLength: contentLength,
            nextOffset: nextOffset,
            content: content,
            raw: raw
        )
    }

    /// Parses all consecutive child DER elements contained in `content`.
    public static func parseDERChildren(_ content: Data) throws -> [DERElement] {
        var elements: [DERElement] = []
        var offset = 0
        while offset < content.count {
            let element = try parseDERElement(content, at: offset)
            elements.append(element)
            offset = element.nextOffset
        }
        return elements
    }

    /// Parses a DER SEQUENCE element at `offset` and returns its decoded child elements.
    public static func parseDERSequence(_ data: Data, at offset: Int = 0) throws -> [DERElement] {
        let element = try parseDERElement(data, at: offset)
        guard element.tag == 0x30 else {
            throw TVDeviceError.certificateError("Expected DER SEQUENCE (0x30), got 0x\(String(element.tag, radix: 16)).")
        }
        return try parseDERChildren(element.content)
    }

    /// Extracts an unsigned big-endian integer magnitude from a DER INTEGER element,
    /// stripping any leading `0x00` sign byte.
    public static func parseDERIntegerMagnitude(_ element: DERElement) throws -> Data {
        guard element.tag == 0x02, let first = element.content.first else {
            throw TVDeviceError.certificateError("Expected non-empty DER INTEGER (0x02).")
        }
        guard (first & 0x80) == 0 else {
            throw TVDeviceError.certificateError("Unexpected negative DER INTEGER.")
        }
        let trimmed = element.content.drop(while: { $0 == 0 })
        return trimmed.isEmpty ? Data([0x00]) : Data(trimmed)
    }

    // MARK: - Private Helpers

    private static func encodeBase128(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(value & 0x7F)]
        var remaining = value >> 7
        while remaining > 0 {
            bytes.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        return bytes.reversed()
    }

    private static func utcComponents(from date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        if let utc = TimeZone(secondsFromGMT: 0) {
            calendar.timeZone = utc
        }
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    private static func twoDigit(_ value: Int) -> String {
        let clamped = max(0, min(99, value))
        return clamped < 10 ? "0\(clamped)" : "\(clamped)"
    }

    private static func fourDigit(_ value: Int) -> String {
        let clamped = max(0, min(9999, value))
        if clamped < 10 { return "000\(clamped)" }
        if clamped < 100 { return "00\(clamped)" }
        if clamped < 1000 { return "0\(clamped)" }
        return "\(clamped)"
    }
}
