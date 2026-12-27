import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class ProtobufCodecTests: XCTestCase {

    // MARK: - Varint Encoding / Decoding

    func testVarintSingleAndMultiByteRoundTrip() throws {
        let cases: [(UInt64, [UInt8])] = [
            (0, [0x00]),
            (1, [0x01]),
            (127, [0x7F]),
            (128, [0x80, 0x01]),
            (300, [0xAC, 0x02]),
            (16_383, [0xFF, 0x7F]),
            (16_384, [0x80, 0x80, 0x01]),
            (UInt64(UInt32.max), [0xFF, 0xFF, 0xFF, 0xFF, 0x0F]),
            (UInt64.max, [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01])
        ]

        for (value, expectedBytes) in cases {
            var writer = ProtobufWriter()
            writer.writeRawVarint(value)
            let encoded = writer.build()
            XCTAssertEqual(Array(encoded), expectedBytes, "Encoding mismatch for varint \(value)")

            let decoded = try ProtobufReader.readVarint(from: encoded, at: 0)
            XCTAssertEqual(decoded.value, value, "Decoding mismatch for varint \(value)")
            XCTAssertEqual(decoded.nextOffset, expectedBytes.count)
        }
    }

    func testVarintOverflowAndTruncationThrow() {
        // Continuation bit still set at EOF.
        let truncated = Data([0x80, 0x80])
        XCTAssertThrowsError(try ProtobufReader.readVarint(from: truncated, at: 0)) { error in
            guard case TVDeviceError.protocolError = error else {
                XCTFail("Expected TVDeviceError.protocolError, got \(error)")
                return
            }
        }

        // 10th byte > 0x01 overflows UInt64.
        let overflow = Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x02])
        XCTAssertThrowsError(try ProtobufReader.readVarint(from: overflow, at: 0)) { error in
            guard case TVDeviceError.protocolError = error else {
                XCTFail("Expected TVDeviceError.protocolError, got \(error)")
                return
            }
        }

        // Empty input at offset 0.
        XCTAssertThrowsError(try ProtobufReader.readVarint(from: Data(), at: 0))
    }

    // MARK: - String, Bytes, Int32, Bool & Nested Messages

    func testFieldsAndNestedMessageRoundTrip() throws {
        var nested = ProtobufWriter()
        nested.writeString(1, "OLED 65")
        nested.writeInt32(2, -42)
        nested.writeBool(3, true)
        nested.writeBytes(4, Data([0xDE, 0xAD, 0xBE, 0xEF]))

        var root = ProtobufWriter()
        root.writeVarint(1, 200)
        root.writeString(2, "UniversalTV")
        root.writeMessage(10, nested.build())
        root.writeBytes(11, Data([0x01, 0x02, 0x03]))
        root.writeBytes(11, Data([0x04, 0x05]))

        let encoded = root.build()
        let reader = try ProtobufReader(data: encoded)

        XCTAssertTrue(reader.has(field: 1))
        XCTAssertFalse(reader.has(field: 99))
        XCTAssertEqual(reader.varint(field: 1), 200)
        XCTAssertEqual(reader.string(field: 2), "UniversalTV")
        XCTAssertEqual(reader.allBytes(field: 11), [Data([0x01, 0x02, 0x03]), Data([0x04, 0x05])])

        let nestedReader = try XCTUnwrap(try reader.decodedMessage(field: 10))
        XCTAssertEqual(nestedReader.string(field: 1), "OLED 65")
        XCTAssertEqual(nestedReader.int32(field: 2), -42)
        XCTAssertEqual(nestedReader.bool(field: 3), true)
        XCTAssertEqual(nestedReader.bytes(field: 4), Data([0xDE, 0xAD, 0xBE, 0xEF]))
    }

    // MARK: - Unknown Wire Field Skipping

    func testUnknownWireTypesAreSkippedWithoutBreakingKnownFields() throws {
        var raw = Data()

        // Unknown field 50, wire type 0 (varint = 300)
        var varintWriter = ProtobufWriter()
        varintWriter.writeVarint(50, 300)
        raw.append(varintWriter.build())
        // Unknown field 51, wire type 1 (fixed64)
        var fixed64Writer = ProtobufWriter()
        fixed64Writer.writeRawVarint((51 << 3) | 1)
        raw.append(fixed64Writer.build())
        raw.append(contentsOf: [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])
        // Unknown field 52, wire type 2 (length-delimited "skip")
        var bytesWriter = ProtobufWriter()
        bytesWriter.writeString(52, "skip")
        raw.append(bytesWriter.build())
        // Unknown field 53, wire type 3 (start group) containing field 1 varint 7, then wire type 4 (end group)
        var groupStart = ProtobufWriter()
        groupStart.writeRawVarint((53 << 3) | 3)
        groupStart.writeVarint(1, 7)
        groupStart.writeRawVarint((53 << 3) | 4)
        raw.append(groupStart.build())
        // Unknown field 54, wire type 5 (fixed32)
        var fixed32Writer = ProtobufWriter()
        fixed32Writer.writeRawVarint((54 << 3) | 5)
        raw.append(fixed32Writer.build())
        raw.append(contentsOf: [0xAA, 0xBB, 0xCC, 0xDD])

        // Known trailing field 2 = "alive"
        var knownWriter = ProtobufWriter()
        knownWriter.writeString(2, "alive")
        raw.append(knownWriter.build())

        let reader = try ProtobufReader(data: raw)
        XCTAssertEqual(reader.string(field: 2), "alive")
        XCTAssertEqual(reader.varint(field: 50), 300)
        XCTAssertEqual(reader.values(field: 51), [.fixed64(0x8877_6655_4433_2211)])
        XCTAssertEqual(reader.string(field: 52), "skip")
        XCTAssertEqual(reader.values(field: 54), [.fixed32(0xDDCC_BBAA)])
    }

    func testTruncatedAndInvalidWireFramesThrow() {
        // Length-delimited field claiming 10 bytes but only 3 present.
        let truncatedLD = Data([(1 << 3) | 2, 10, 0x01, 0x02, 0x03])
        XCTAssertThrowsError(try ProtobufReader(data: truncatedLD))

        // Truncated fixed64 (only 4 bytes).
        let truncatedF64 = Data([(1 << 3) | 1, 0x01, 0x02, 0x03, 0x04])
        XCTAssertThrowsError(try ProtobufReader(data: truncatedF64))

        // Truncated fixed32 (only 2 bytes).
        let truncatedF32 = Data([(1 << 3) | 5, 0x01, 0x02])
        XCTAssertThrowsError(try ProtobufReader(data: truncatedF32))

        // Unsupported wire type 6.
        let invalidWireType = Data([(1 << 3) | 6])
        XCTAssertThrowsError(try ProtobufReader(data: invalidWireType))
    }

    func testReaderHandlesNonZeroStartIndexSlice() throws {
        var writer = ProtobufWriter()
        writer.writeString(1, "sliced")
        let inner = writer.build()

        var padded = Data([0xFF, 0xFE, 0xFD])
        padded.append(inner)
        padded.append(contentsOf: [0xFC, 0xFB])

        let slice = padded[3..<(3 + inner.count)]
        XCTAssertNotEqual(slice.startIndex, 0)

        let reader = try ProtobufReader(data: slice)
        XCTAssertEqual(reader.string(field: 1), "sliced")
    }

    // MARK: - ProtobufFrameDecoder

    func testFrameDecoderSplitChunkMultiByteVarint() {
        // Payload of 300 bytes produces a 2-byte length varint [0xAC, 0x02].
        let payload = Data((0..<300).map { UInt8($0 & 0xFF) })
        var writer = ProtobufWriter()
        writer.writeRawVarint(UInt64(payload.count))
        var framed = writer.build()
        framed.append(payload)

        XCTAssertEqual(framed[0], 0xAC)
        XCTAssertEqual(framed[1], 0x02)

        var decoder = ProtobufFrameDecoder()

        // Split right in the middle of the varint length prefix.
        XCTAssertEqual(decoder.append(Data([framed[0]])), [])
        XCTAssertEqual(decoder.bufferedByteCount, 1)

        XCTAssertEqual(decoder.append(Data([framed[1]])), [])
        XCTAssertEqual(decoder.bufferedByteCount, 2)

        // Feed partial payload.
        XCTAssertEqual(decoder.append(Data(framed[2..<150])), [])
        XCTAssertEqual(decoder.bufferedByteCount, 150)

        // Feed final chunk.
        let frames = decoder.append(Data(framed[150..<framed.count]))
        XCTAssertEqual(frames, [payload])
        XCTAssertEqual(decoder.bufferedByteCount, 0)
    }

    func testFrameDecoderBackToBackMultiFrameStreaming() {
        var msg1 = ProtobufWriter()
        msg1.writeVarint(1, 10)
        var msg2 = ProtobufWriter()
        msg2.writeString(2, "second-frame")
        var msg3 = ProtobufWriter()
        msg3.writeBytes(3, Data(repeating: 0x5A, count: 160))

        let p1 = msg1.build()
        let p2 = msg2.build()
        let p3 = msg3.build()

        var combined = Data()
        combined.append(msg1.buildDelimited())
        combined.append(msg2.buildDelimited())
        combined.append(msg3.buildDelimited())

        var decoder = ProtobufFrameDecoder()
        let frames = decoder.append(combined)

        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames, [p1, p2, p3])
        XCTAssertEqual(decoder.bufferedByteCount, 0)
    }

    func testFrameDecoderPartialTrailingFrameAndReset() {
        var msg1 = ProtobufWriter()
        msg1.writeString(1, "alpha")
        var msg2 = ProtobufWriter()
        msg2.writeString(1, "beta-gamma")

        let d1 = msg1.buildDelimited()
        let d2 = msg2.buildDelimited()

        var stream = d1
        stream.append(d2.prefix(3))

        var decoder = ProtobufFrameDecoder()
        XCTAssertEqual(decoder.append(stream), [msg1.build()])
        XCTAssertEqual(decoder.bufferedByteCount, 3)

        XCTAssertEqual(decoder.append(Data(d2.dropFirst(3))), [msg2.build()])
        XCTAssertEqual(decoder.bufferedByteCount, 0)

        // Oversized length prefix resets buffer cleanly.
        var tinyDecoder = ProtobufFrameDecoder(maxFrameSize: 16)
        var oversized = ProtobufWriter()
        oversized.writeRawVarint(32)
        XCTAssertEqual(tinyDecoder.append(oversized.build()), [])
        XCTAssertEqual(tinyDecoder.bufferedByteCount, 0)
    }
}
