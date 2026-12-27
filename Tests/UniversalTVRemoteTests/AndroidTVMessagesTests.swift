import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class AndroidTVMessagesTests: XCTestCase {

    // MARK: - Helpers

    /// Strips the leading varint length prefix using `ProtobufFrameDecoder` to verify framing.
    private func unwrapSingleFrame(_ delimited: Data, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        var decoder = ProtobufFrameDecoder()
        let frames = decoder.append(delimited)
        XCTAssertEqual(frames.count, 1, "Expected exactly 1 length-delimited protobuf frame", file: file, line: line)
        XCTAssertEqual(decoder.bufferedByteCount, 0, "Expected no trailing bytes", file: file, line: line)
        return try XCTUnwrap(frames.first, file: file, line: line)
    }

    // MARK: - Pairing Builders & Field Numbers

    func testPairingRequestFieldNumbers() throws {
        let framed = AndroidTVMessages.pairingRequest(serviceName: "androidtvremote2", clientName: "iPhone Remote")
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        XCTAssertEqual(reader.int32(field: 1), 2, "protocol_version must be field 1 = 2")
        XCTAssertEqual(reader.int32(field: 2), 200, "status must be field 2 = 200 (OK)")

        let body = try XCTUnwrap(try reader.decodedMessage(field: 10), "pairing_request must be field 10")
        XCTAssertEqual(body.string(field: 1), "androidtvremote2")
        XCTAssertEqual(body.string(field: 2), "iPhone Remote")
    }

    func testPairingOptionFieldNumbersAndParseRoundTrip() throws {
        let framed = AndroidTVMessages.pairingOption()
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        XCTAssertEqual(reader.int32(field: 1), 2)
        XCTAssertEqual(reader.int32(field: 2), 200)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 20), "pairing_option must be field 20")
        let encoding = try XCTUnwrap(try body.decodedMessage(field: 1), "input_encodings must be field 1")
        XCTAssertEqual(encoding.int32(field: 1), AndroidTVMessages.encodingTypeHexadecimal)
        XCTAssertEqual(encoding.int32(field: 2), 6)
        XCTAssertEqual(body.int32(field: 3), AndroidTVMessages.roleTypeInput)

        let parsed = try AndroidTVMessages.parsePairingMessage(payload)
        XCTAssertEqual(parsed.protocolVersion, 2)
        XCTAssertEqual(parsed.status, .ok)
        XCTAssertEqual(parsed.kind, .pairingOption)
    }

    func testPairingConfigurationFieldNumbers() throws {
        let framed = AndroidTVMessages.pairingConfiguration()
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        XCTAssertEqual(reader.int32(field: 1), 2)
        XCTAssertEqual(reader.int32(field: 2), 200)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 30), "pairing_configuration must be field 30")
        let encoding = try XCTUnwrap(try body.decodedMessage(field: 1), "encoding must be field 1")
        XCTAssertEqual(encoding.int32(field: 1), AndroidTVMessages.encodingTypeHexadecimal)
        XCTAssertEqual(encoding.int32(field: 2), 6)
        XCTAssertEqual(body.int32(field: 2), AndroidTVMessages.roleTypeInput)
    }

    func testPairingSecretFieldNumbers() throws {
        let secret = Data(repeating: 0xAB, count: 32)
        let framed = AndroidTVMessages.pairingSecret(secret)
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        XCTAssertEqual(reader.int32(field: 1), 2)
        XCTAssertEqual(reader.int32(field: 2), 200)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 40), "pairing_secret must be field 40")
        XCTAssertEqual(body.bytes(field: 1), secret)
    }

    func testParsePairingServerAckMessages() throws {
        // PairingRequestAck (field 11)
        var reqAckBody = ProtobufWriter()
        reqAckBody.writeString(1, "Living Room Shield")
        var reqAck = ProtobufWriter()
        reqAck.writeInt32(1, 2)
        reqAck.writeInt32(2, 200)
        reqAck.writeMessage(11, reqAckBody.build())
        let decodedReqAck = try AndroidTVMessages.parsePairingMessage(reqAck.build())
        XCTAssertEqual(decodedReqAck.status, .ok)
        XCTAssertEqual(decodedReqAck.kind, .pairingRequestAck(serverName: "Living Room Shield"))

        // PairingConfigurationAck (field 31)
        var cfgAck = ProtobufWriter()
        cfgAck.writeInt32(1, 2)
        cfgAck.writeInt32(2, 200)
        cfgAck.writeMessage(31, Data())
        let decodedCfgAck = try AndroidTVMessages.parsePairingMessage(cfgAck.build())
        XCTAssertEqual(decodedCfgAck.kind, .pairingConfigurationAck)

        // PairingSecretAck (field 41)
        let ackDigest = Data((0..<32).map(UInt8.init))
        var secAckBody = ProtobufWriter()
        secAckBody.writeBytes(1, ackDigest)
        var secAck = ProtobufWriter()
        secAck.writeInt32(1, 2)
        secAck.writeInt32(2, 200)
        secAck.writeMessage(41, secAckBody.build())
        let decodedSecAck = try AndroidTVMessages.parsePairingMessage(secAck.build())
        XCTAssertEqual(decodedSecAck.kind, .pairingSecretAck(secret: ackDigest))

        // Bad secret status (402)
        var badSecret = ProtobufWriter()
        badSecret.writeInt32(1, 2)
        badSecret.writeInt32(2, 402)
        let decodedErr = try AndroidTVMessages.parsePairingMessage(badSecret.build())
        XCTAssertEqual(decodedErr.status, .badSecret)
        XCTAssertEqual(decodedErr.rawStatus, 402)
    }

    // MARK: - Remote Builders & Field Numbers

    func testRemoteConfigureRoundTrip() throws {
        let framed = AndroidTVMessages.remoteConfigure(
            model: "iPhone15,2",
            vendor: "Apple",
            packageName: "com.universaltv.remote",
            appVersion: "1.2.3"
        )
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)
        XCTAssertTrue(reader.has(field: 1), "remote_configure must be field 1")

        let decoded = try AndroidTVMessages.parseRemoteMessage(payload)
        XCTAssertEqual(
            decoded,
            .configure(
                code1: AndroidTVMessages.remoteActiveCode,
                deviceInfo: RemoteDeviceInfo(
                    model: "iPhone15,2",
                    vendor: "Apple",
                    packageName: "com.universaltv.remote",
                    appVersion: "1.2.3"
                )
            )
        )
    }

    func testRemoteSetActiveRoundTrip() throws {
        let framed = AndroidTVMessages.remoteSetActive(active: 622)
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)
        XCTAssertTrue(reader.has(field: 2), "remote_set_active must be field 2")

        let decoded = try AndroidTVMessages.parseRemoteMessage(payload)
        XCTAssertEqual(decoded, .setActive(active: 622))
    }

    func testRemotePingResponseFieldNumbers() throws {
        let framed = AndroidTVMessages.remotePingResponse(val1: 9876)
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 9), "remote_ping_response must be field 9")
        XCTAssertEqual(body.int32(field: 1), 9876)
    }

    func testRemoteKeyInjectFieldNumbers() throws {
        let framed = AndroidTVMessages.remoteKeyInject(keyCode: 19, direction: 3)
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 10), "remote_key_inject must be field 10")
        XCTAssertEqual(body.int32(field: 1), 19, "key_code must be field 1")
        XCTAssertEqual(body.int32(field: 2), 3, "direction must be field 2")
    }

    func testRemoteAppLinkLaunchFieldNumbers() throws {
        let link = "https://www.youtube.com/tv"
        let framed = AndroidTVMessages.remoteAppLinkLaunch(appLink: link)
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 90), "remote_app_link_launch_request must be field 90")
        XCTAssertEqual(body.string(field: 1), link)
    }

    func testRemoteImeBatchEditFieldNumbersAndParseRoundTrip() throws {
        let framed = AndroidTVMessages.remoteImeBatchEdit(
            imeCounter: 4,
            fieldCounter: 7,
            text: "Interstellar",
            start: 0,
            end: 12
        )
        let payload = try unwrapSingleFrame(framed)
        let reader = try ProtobufReader(data: payload)

        let body = try XCTUnwrap(try reader.decodedMessage(field: 21), "remote_ime_batch_edit must be field 21")
        XCTAssertEqual(body.int32(field: 1), 4)
        XCTAssertEqual(body.int32(field: 2), 7)

        let editInfo = try XCTUnwrap(try body.decodedMessage(field: 3), "edit_info must be field 3")
        XCTAssertEqual(editInfo.int32(field: 1), 1, "insert action must be field 1 = 1")
        let status = try XCTUnwrap(try editInfo.decodedMessage(field: 2), "text_field_status must be field 2")
        XCTAssertEqual(status.int32(field: 1), 0)
        XCTAssertEqual(status.int32(field: 2), 12)
        XCTAssertEqual(status.string(field: 3), "Interstellar")

        let decoded = try AndroidTVMessages.parseRemoteMessage(payload)
        XCTAssertEqual(decoded, .imeBatchEdit(imeCounter: 4, fieldCounter: 7))
    }

    func testParseRemoteServerEvents() throws {
        // Ping request (field 8)
        var pingBody = ProtobufWriter()
        pingBody.writeInt32(1, 55)
        pingBody.writeInt32(2, 66)
        var pingMsg = ProtobufWriter()
        pingMsg.writeMessage(8, pingBody.build())
        XCTAssertEqual(
            try AndroidTVMessages.parseRemoteMessage(pingMsg.build()),
            .pingRequest(val1: 55, val2: 66)
        )

        // Start (field 40)
        var startBody = ProtobufWriter()
        startBody.writeBool(1, true)
        var startMsg = ProtobufWriter()
        startMsg.writeMessage(40, startBody.build())
        XCTAssertEqual(
            try AndroidTVMessages.parseRemoteMessage(startMsg.build()),
            .start(started: true)
        )

        // Volume (field 50)
        var volBody = ProtobufWriter()
        volBody.writeString(3, "Soundbar")
        volBody.writeInt32(6, 100)
        volBody.writeInt32(7, 34)
        volBody.writeBool(8, true)
        var volMsg = ProtobufWriter()
        volMsg.writeMessage(50, volBody.build())
        XCTAssertEqual(
            try AndroidTVMessages.parseRemoteMessage(volMsg.build()),
            .volume(RemoteVolumeInfo(playerModel: "Soundbar", volumeMax: 100, volumeLevel: 34, volumeMuted: true))
        )
    }

    // MARK: - Pairing Hash Helpers

    func testPairingHashHelpersStripLeadingZerosAndVerifyDigest() throws {
        XCTAssertEqual(AndroidTVMessages.stripLeadingZeros(Data([0x00, 0x00, 0x8F, 0x01])), Data([0x8F, 0x01]))
        XCTAssertEqual(AndroidTVMessages.stripLeadingZeros(Data([0x00, 0x00])), Data([0x00]))

        let parsedCode = try AndroidTVMessages.parsePairingCodeBytes("a1-b2 c3")
        XCTAssertEqual(Array(parsedCode), [0xA1, 0xB2, 0xC3])
        XCTAssertThrowsError(try AndroidTVMessages.parsePairingCodeBytes("12345"))
        XCTAssertThrowsError(try AndroidTVMessages.parsePairingCodeBytes("12345Z"))

        let hashInput = AndroidTVMessages.pairingHashInput(
            clientModulus: Data([0x00, 0xAA]),
            clientExponent: Data([0x00, 0x01, 0x00, 0x01]),
            serverModulus: Data([0x00, 0xBB]),
            serverExponent: Data([0x03]),
            secretSuffix: Data([0x00, 0xC3])
        )
        XCTAssertEqual(Array(hashInput), [0xAA, 0x01, 0x00, 0x01, 0xBB, 0x03, 0x00, 0xC3])

        let fakeDigest = Data([0xA1] + Array(repeating: UInt8(0x22), count: 31))
        let result = try AndroidTVMessages.computePairingHashBytes(
            code: "A1B2C3",
            clientModulus: Data([0xAA]),
            clientExponent: Data([0x01]),
            serverModulus: Data([0xBB]),
            serverExponent: Data([0x03]),
            sha256: { _ in fakeDigest }
        )
        XCTAssertEqual(result, fakeDigest)

        XCTAssertThrowsError(
            try AndroidTVMessages.computePairingHashBytes(
                code: "FFB2C3",
                clientModulus: Data([0xAA]),
                clientExponent: Data([0x01]),
                serverModulus: Data([0xBB]),
                serverExponent: Data([0x03]),
                sha256: { _ in fakeDigest }
            )
        )
    }
}
