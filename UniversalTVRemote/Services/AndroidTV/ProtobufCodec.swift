import Foundation

/// Wire-level protobuf writer for Android TV Remote v2 framing.
/// Pure Foundation implementation with zero third-party dependencies.
public struct ProtobufWriter: Sendable {
    private var data: Data

    public init() {
        self.data = Data()
    }

    /// Encodes an unsigned 64-bit integer using base-128 protobuf varint encoding.
    public mutating func writeRawVarint(_ value: UInt64) {
        var remaining = value
        while remaining >= 0x80 {
            data.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        data.append(UInt8(remaining))
    }

    /// Writes a varint-encoded field (wire type 0).
    public mutating func writeVarint(_ field: Int, _ value: UInt64) {
        guard field > 0 else { return }
        writeTag(field: field, wireType: 0)
        writeRawVarint(value)
    }

    /// Writes a signed 32-bit integer field (wire type 0, sign-extended to 64-bit two's complement).
    public mutating func writeInt32(_ field: Int, _ value: Int32) {
        writeVarint(field, UInt64(bitPattern: Int64(value)))
    }

    /// Writes a boolean field (wire type 0: 0 or 1).
    public mutating func writeBool(_ field: Int, _ value: Bool) {
        writeVarint(field, value ? 1 : 0)
    }

    /// Writes a UTF-8 string field (wire type 2).
    public mutating func writeString(_ field: Int, _ value: String) {
        writeBytes(field, Data(value.utf8))
    }

    /// Writes raw bytes as a length-delimited field (wire type 2).
    public mutating func writeBytes(_ field: Int, _ bytes: Data) {
        guard field > 0 else { return }
        writeTag(field: field, wireType: 2)
        writeRawVarint(UInt64(bytes.count))
        data.append(bytes)
    }

    /// Writes a nested serialized protobuf message as a length-delimited field (wire type 2).
    public mutating func writeMessage(_ field: Int, _ body: Data) {
        writeBytes(field, body)
    }

    /// Returns the raw encoded protobuf message bytes (without length prefix).
    public func build() -> Data {
        data
    }

    /// Returns the message prefixed with its byte length encoded as a protobuf varint.
    public func buildDelimited() -> Data {
        var framed = ProtobufWriter()
        framed.writeRawVarint(UInt64(data.count))
        framed.data.append(data)
        return framed.data
    }

    private mutating func writeTag(field: Int, wireType: UInt64) {
        let tag = (UInt64(field) << 3) | (wireType & 0x07)
        writeRawVarint(tag)
    }
}

/// Decoded wire value stored per field number by `ProtobufReader`.
public enum ProtobufWireValue: Equatable, Sendable {
    case varint(UInt64)
    case fixed64(UInt64)
    case lengthDelimited(Data)
    case fixed32(UInt32)
}

/// Slice-safe protobuf wire-format decoder.
public struct ProtobufReader: Sendable {
    public let fields: [Int: [ProtobufWireValue]]

    private static let maxGroupDepth = 64

    public init(data: Data) throws {
        self.fields = try Self.decodeFields(data)
    }

    public init(fields: [Int: [ProtobufWireValue]]) {
        self.fields = fields
    }

    /// Decodes a single protobuf message payload into a map of field number to wire values.
    /// Unknown field numbers with standard wire types are preserved; truncated or malformed
    /// encodings throw `TVDeviceError.protocolError`.
    public static func decodeFields(_ data: Data) throws -> [Int: [ProtobufWireValue]] {
        var result: [Int: [ProtobufWireValue]] = [:]
        let base = data.startIndex
        let count = data.count
        var offset = 0

        while offset < count {
            let (tag, afterTag) = try readVarint(from: data, at: offset)
            offset = afterTag

            let fieldNumberU64 = tag >> 3
            guard fieldNumberU64 > 0, fieldNumberU64 <= UInt64(Int32.max) else {
                throw TVDeviceError.protocolError("Invalid protobuf field number: \(fieldNumberU64).")
            }
            let fieldNumber = Int(fieldNumberU64)
            let wireType = tag & 0x07

            switch wireType {
            case 0: // Varint
                let (value, next) = try readVarint(from: data, at: offset)
                offset = next
                result[fieldNumber, default: []].append(.varint(value))

            case 1: // 64-bit fixed (little-endian)
                guard offset <= count - 8 else {
                    throw TVDeviceError.protocolError("Truncated fixed64 value for field \(fieldNumber).")
                }
                var value: UInt64 = 0
                for byteIndex in 0..<8 {
                    value |= UInt64(data[base + offset + byteIndex]) << (UInt64(byteIndex) * 8)
                }
                offset += 8
                result[fieldNumber, default: []].append(.fixed64(value))

            case 2: // Length-delimited
                let (lengthU64, afterLength) = try readVarint(from: data, at: offset)
                let remaining = count - afterLength
                guard lengthU64 <= UInt64(remaining) else {
                    throw TVDeviceError.protocolError("Truncated length-delimited value for field \(fieldNumber).")
                }
                let length = Int(lengthU64)
                let sliceStart = base + afterLength
                let sliceEnd = sliceStart + length
                let payload = Data(data[sliceStart..<sliceEnd])
                offset = afterLength + length
                result[fieldNumber, default: []].append(.lengthDelimited(payload))

            case 3: // Deprecated start group — skip until matching end group (wire type 4)
                offset = try skipGroup(in: data, at: offset, expectedField: fieldNumber, depth: 1)

            case 5: // 32-bit fixed (little-endian)
                guard offset <= count - 4 else {
                    throw TVDeviceError.protocolError("Truncated fixed32 value for field \(fieldNumber).")
                }
                var value: UInt32 = 0
                for byteIndex in 0..<4 {
                    value |= UInt32(data[base + offset + byteIndex]) << (UInt32(byteIndex) * 8)
                }
                offset += 4
                result[fieldNumber, default: []].append(.fixed32(value))

            default:
                throw TVDeviceError.protocolError("Unsupported protobuf wire type \(wireType) for field \(fieldNumber).")
            }
        }

        return result
    }

    /// Reads an unsigned base-128 varint starting at relative `offset` (0-based within `data`).
    public static func readVarint(from data: Data, at offset: Int) throws -> (value: UInt64, nextOffset: Int) {
        let count = data.count
        guard offset >= 0, offset < count else {
            throw TVDeviceError.protocolError("Truncated protobuf varint.")
        }

        let base = data.startIndex
        var pos = offset
        var shift: UInt64 = 0
        var result: UInt64 = 0

        while pos < count {
            if shift >= 64 {
                throw TVDeviceError.protocolError("Protobuf varint exceeds 64 bits.")
            }
            let byte = data[base + pos]
            pos += 1

            if shift == 63 && byte > 1 {
                throw TVDeviceError.protocolError("Protobuf varint overflow.")
            }

            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return (result, pos)
            }
            shift += 7
        }

        throw TVDeviceError.protocolError("Truncated protobuf varint.")
    }

    /// Returns true if the decoded message contains at least one entry for `field`.
    public func has(field: Int) -> Bool {
        guard let values = fields[field] else { return false }
        return !values.isEmpty
    }

    /// Returns all raw wire values decoded for `field` in wire order.
    public func values(field: Int) -> [ProtobufWireValue] {
        fields[field] ?? []
    }

    /// Returns the last varint value recorded for `field`, if present.
    public func varint(field: Int) -> UInt64? {
        guard let values = fields[field] else { return nil }
        for value in values.reversed() {
            if case .varint(let number) = value {
                return number
            }
        }
        return nil
    }

    /// Returns the last varint value for `field` reinterpreted as `Int32`.
    public func int32(field: Int) -> Int32? {
        varint(field: field).map { Int32(truncatingIfNeeded: Int64(bitPattern: $0)) }
    }

    /// Returns the last varint value for `field` interpreted as `Bool`.
    public func bool(field: Int) -> Bool? {
        varint(field: field).map { $0 != 0 }
    }

    /// Returns the last length-delimited byte payload for `field`, if present.
    public func bytes(field: Int) -> Data? {
        guard let values = fields[field] else { return nil }
        for value in values.reversed() {
            if case .lengthDelimited(let payload) = value {
                return payload
            }
        }
        return nil
    }

    /// Returns all length-delimited byte payloads recorded for a repeated field.
    public func allBytes(field: Int) -> [Data] {
        guard let values = fields[field] else { return [] }
        return values.compactMap { value in
            if case .lengthDelimited(let payload) = value {
                return payload
            }
            return nil
        }
    }

    /// Returns the last length-delimited value for `field` decoded as UTF-8.
    public func string(field: Int) -> String? {
        bytes(field: field).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Returns a parsed nested `ProtobufReader` for `field`, or `nil` if absent or invalid.
    public func message(field: Int) -> ProtobufReader? {
        guard let payload = bytes(field: field) else { return nil }
        return try? ProtobufReader(data: payload)
    }

    /// Returns a parsed nested `ProtobufReader` for `field`, throwing on corrupt nested bytes.
    public func decodedMessage(field: Int) throws -> ProtobufReader? {
        guard let payload = bytes(field: field) else { return nil }
        return try ProtobufReader(data: payload)
    }

    private static func skipGroup(
        in data: Data,
        at startOffset: Int,
        expectedField: Int,
        depth: Int
    ) throws -> Int {
        guard depth <= maxGroupDepth else {
            throw TVDeviceError.protocolError("Protobuf group nesting exceeds limit.")
        }

        let count = data.count
        var offset = startOffset

        while offset < count {
            let (tag, afterTag) = try readVarint(from: data, at: offset)
            offset = afterTag

            let fieldNumberU64 = tag >> 3
            guard fieldNumberU64 > 0, fieldNumberU64 <= UInt64(Int32.max) else {
                throw TVDeviceError.protocolError("Invalid protobuf field number inside group: \(fieldNumberU64).")
            }
            let fieldNumber = Int(fieldNumberU64)
            let wireType = tag & 0x07

            switch wireType {
            case 0:
                let (_, next) = try readVarint(from: data, at: offset)
                offset = next
            case 1:
                guard offset <= count - 8 else {
                    throw TVDeviceError.protocolError("Truncated fixed64 inside group.")
                }
                offset += 8
            case 2:
                let (lengthU64, afterLength) = try readVarint(from: data, at: offset)
                guard lengthU64 <= UInt64(count - afterLength) else {
                    throw TVDeviceError.protocolError("Truncated length-delimited field inside group.")
                }
                offset = afterLength + Int(lengthU64)
            case 3:
                offset = try skipGroup(in: data, at: offset, expectedField: fieldNumber, depth: depth + 1)
            case 4:
                guard fieldNumber == expectedField else {
                    throw TVDeviceError.protocolError("Mismatched protobuf end-group tag \(fieldNumber).")
                }
                return offset
            case 5:
                guard offset <= count - 4 else {
                    throw TVDeviceError.protocolError("Truncated fixed32 inside group.")
                }
                offset += 4
            default:
                throw TVDeviceError.protocolError("Unsupported protobuf wire type \(wireType) inside group.")
            }
        }

        throw TVDeviceError.protocolError("Unterminated protobuf group for field \(expectedField).")
    }
}

/// Incremental TCP stream decoder for varint-length-prefixed protobuf frames.
/// Handles arbitrary chunk fragmentation, including split length varints.
public struct ProtobufFrameDecoder: Sendable {
    private var buffer: Data
    private let maxFrameSize: Int

    public init(maxFrameSize: Int = 1_048_576) {
        self.buffer = Data()
        self.maxFrameSize = max(1, maxFrameSize)
    }

    public var bufferedByteCount: Int {
        buffer.count
    }

    /// Appends raw bytes from the socket and returns all complete message frames decoded so far.
    /// If a malformed or oversized length prefix is encountered, the internal buffer is reset.
    public mutating func append(_ chunk: Data) -> [Data] {
        if !chunk.isEmpty {
            buffer.append(chunk)
        }

        var frames: [Data] = []
        while !buffer.isEmpty {
            switch readLengthPrefix() {
            case .incomplete:
                return frames
            case .invalid:
                reset()
                return frames
            case .value(let frameLength, let headerLength):
                guard frameLength <= maxFrameSize else {
                    reset()
                    return frames
                }
                let availablePayload = buffer.count - headerLength
                guard availablePayload >= frameLength else {
                    return frames
                }

                let base = buffer.startIndex
                let frameStart = base + headerLength
                let frameEnd = frameStart + frameLength
                frames.append(Data(buffer[frameStart..<frameEnd]))

                if frameEnd == buffer.endIndex {
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer = Data(buffer[frameEnd..<buffer.endIndex])
                }
            }
        }

        return frames
    }

    /// Clears any buffered partial bytes.
    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    private enum LengthPrefixResult {
        case incomplete
        case invalid
        case value(length: Int, headerLength: Int)
    }

    private func readLengthPrefix() -> LengthPrefixResult {
        let base = buffer.startIndex
        let count = buffer.count
        var pos = 0
        var shift: UInt64 = 0
        var result: UInt64 = 0

        while pos < count {
            if shift >= 64 {
                return .invalid
            }
            let byte = buffer[base + pos]
            pos += 1

            if shift == 63 && byte > 1 {
                return .invalid
            }

            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                guard let length = Int(exactly: result) else {
                    return .invalid
                }
                return .value(length: length, headerLength: pos)
            }
            shift += 7
        }

        return .incomplete
    }
}
