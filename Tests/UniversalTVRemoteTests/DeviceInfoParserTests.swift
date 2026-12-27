import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class DeviceInfoParserTests: XCTestCase {

    // MARK: - Device Info JSON Fixtures

    private let samsung2022TizenJSON = """
    {
      "id": "uuid:2d694f3a-0000-1000-8000-aabbccddeeff",
      "name": "[TV] Samsung QN90B 65",
      "version": "2.0.25",
      "type": "Samsung SmartTV",
      "device": {
        "FrameTVSupport": "false",
        "GamePadSupport": "true",
        "ImeSyncedSupport": "true",
        "Language": "en_US",
        "OS": "Tizen",
        "PowerState": "on",
        "TokenAuthSupport": "true",
        "VoiceSupport": "true",
        "WallScreenRatio": "0",
        "WallService": "false",
        "countryCode": "US",
        "description": "Samsung DTV RCR",
        "developerIP": "0.0.0.0",
        "developerMode": "0",
        "duid": "uuid:2d694f3a-0000-1000-8000-aabbccddeeff",
        "firmwareVersion": "Unknown",
        "id": "uuid:2d694f3a-0000-1000-8000-aabbccddeeff",
        "ip": "192.168.1.42",
        "model": "22_PONTUSM_QTV",
        "modelName": "QN65QN90BAFXZA",
        "name": "[TV] Samsung QN90B 65",
        "networkType": "wireless",
        "resolution": "3840x2160",
        "smartHubAgreement": "true",
        "type": "Samsung SmartTV",
        "udn": "uuid:2d694f3a-0000-1000-8000-aabbccddeeff",
        "wifiMac": "aa:bb:cc:dd:ee:ff"
      }
    }
    """

    private let samsung2016LegacyJSON = """
    {
      "id": "uuid:legacy-ks8000-001122334455",
      "name": "Living Room KS8000",
      "version": "2.0.0",
      "device": {
        "OS": "Tizen",
        "model": "16_JAZZM_UHD",
        "modelName": "UN55KS8000FXZA",
        "name": "Living Room KS8000",
        "networkType": "wired",
        "tokenAuthSupport": "false",
        "wifiMac": "00-11-22-33-44-55"
      }
    }
    """

    // MARK: - parseInfo & toTVDevice

    func testParseInfoAndToTVDeviceFor2022TizenTV() throws {
        let data = try XCTUnwrap(samsung2022TizenJSON.data(using: .utf8))
        let info = try SamsungDeviceInfoParser.parseInfo(from: data)

        XCTAssertEqual(info.id, "uuid:2d694f3a-0000-1000-8000-aabbccddeeff")
        XCTAssertEqual(info.name, "[TV] Samsung QN90B 65")
        XCTAssertEqual(info.modelName, "QN65QN90BAFXZA")
        XCTAssertEqual(info.model, "22_PONTUSM_QTV")
        XCTAssertEqual(info.os, "Tizen")
        XCTAssertEqual(info.powerState, "on")
        XCTAssertTrue(info.tokenAuthSupport)
        XCTAssertFalse(info.frameTVSupport)
        XCTAssertEqual(info.networkType, "wireless")
        XCTAssertEqual(info.wifiMac, "aa:bb:cc:dd:ee:ff")

        let device = try SamsungDeviceInfoParser.toTVDevice(data: data, host: "192.168.1.42")
        XCTAssertEqual(device.id, "uuid:2d694f3a-0000-1000-8000-aabbccddeeff")
        XCTAssertEqual(device.name, "[TV] Samsung QN90B 65")
        XCTAssertEqual(device.host, "192.168.1.42")
        XCTAssertEqual(device.port, 8002)
        XCTAssertEqual(device.platform, .samsungTizen)
        XCTAssertTrue(device.useSecureTransport)
        XCTAssertEqual(device.modelName, "QN65QN90BAFXZA")
        XCTAssertEqual(device.manufacturer, "Samsung")
        XCTAssertEqual(device.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(device.osVersion, "Tizen")
    }

    func testParseInfoAndToTVDeviceFor2016LegacyTV() throws {
        let data = try XCTUnwrap(samsung2016LegacyJSON.data(using: .utf8))
        let info = try SamsungDeviceInfoParser.parseInfo(from: data)

        XCTAssertEqual(info.id, "uuid:legacy-ks8000-001122334455")
        XCTAssertEqual(info.name, "Living Room KS8000")
        XCTAssertEqual(info.modelName, "UN55KS8000FXZA")
        XCTAssertFalse(info.tokenAuthSupport)
        XCTAssertEqual(info.networkType, "wired")

        let device = try SamsungDeviceInfoParser.toTVDevice(data: data, host: "192.168.1.77")
        XCTAssertEqual(device.host, "192.168.1.77")
        XCTAssertEqual(device.port, 8001)
        XCTAssertFalse(device.useSecureTransport)
        XCTAssertEqual(device.platform, .samsungTizen)
        XCTAssertEqual(device.macAddress, "00:11:22:33:44:55")
    }

    func testParseInfoRejectsInvalidOrEmptyJSON() throws {
        let invalidData = try XCTUnwrap("{not valid json}".data(using: .utf8))
        XCTAssertThrowsError(try SamsungDeviceInfoParser.parseInfo(from: invalidData))

        let unrelatedData = try XCTUnwrap("{\"hello\":\"world\"}".data(using: .utf8))
        XCTAssertThrowsError(try SamsungDeviceInfoParser.parseInfo(from: unrelatedData))
    }

    // MARK: - parseServerEvent

    func testParseServerEventConnectedWithToken() {
        let payload = """
        {
          "event": "ms.channel.connect",
          "data": {
            "id": "client-123",
            "token": "12345678",
            "clients": [
              {"id": "client-123", "attributes": {"name": "aVBob25l"}}
            ]
          }
        }
        """

        let event = SamsungDeviceInfoParser.parseServerEvent(jsonString: payload)
        XCTAssertEqual(event, .connected(token: "12345678", clientsCount: 1))
    }

    func testParseServerEventConnectedWithIntegerToken() {
        let payload = """
        {
          "event": "ms.channel.connect",
          "data": {
            "token": 87654321,
            "clients": []
          }
        }
        """

        let event = SamsungDeviceInfoParser.parseServerEvent(jsonString: payload)
        XCTAssertEqual(event, .connected(token: "87654321", clientsCount: 0))
    }

    func testParseServerEventUnauthorized() {
        let payload = """
        {
          "event": "ms.channel.unauthorized",
          "data": {
            "message": "User denied access"
          }
        }
        """

        let event = SamsungDeviceInfoParser.parseServerEvent(jsonString: payload)
        XCTAssertEqual(event, .unauthorized(message: "User denied access"))
    }

    func testParseServerEventTimedOutAndUnknown() {
        let timeoutPayload = """
        {"event":"ms.channel.timeOut","data":"Approval timed out"}
        """
        XCTAssertEqual(
            SamsungDeviceInfoParser.parseServerEvent(jsonString: timeoutPayload),
            .timedOut(message: "Approval timed out")
        )

        let unknownPayload = "not-json"
        XCTAssertEqual(
            SamsungDeviceInfoParser.parseServerEvent(jsonString: unknownPayload),
            .unknown(raw: unknownPayload)
        )
    }
}
