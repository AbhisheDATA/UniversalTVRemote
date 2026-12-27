import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class SamsungProtocolTests: XCTestCase {

    // MARK: - Key Payload

    func testKeyPayloadJSONStructure() throws {
        let jsonString = try SamsungKeyMap.keyPayload(keyCode: "KEY_VOLUP")
        let root = try decodeJSONObject(jsonString)

        XCTAssertEqual(root["method"] as? String, "ms.remote.control")

        let params = try XCTUnwrap(root["params"] as? [String: Any])
        XCTAssertEqual(params["Cmd"] as? String, "Click")
        XCTAssertEqual(params["DataOfCmd"] as? String, "KEY_VOLUP")
        XCTAssertEqual(params["Option"] as? String, "false")
        XCTAssertEqual(params["TypeOfRemote"] as? String, "SendRemoteKey")
    }

    func testKeyPayloadCustomCommandDirection() throws {
        let pressCmd = SamsungKeyMap.samsungCommandName(for: .pressDown)
        let releaseCmd = SamsungKeyMap.samsungCommandName(for: .pressUp)
        XCTAssertEqual(pressCmd, "Press")
        XCTAssertEqual(releaseCmd, "Release")

        let jsonString = try SamsungKeyMap.keyPayload(keyCode: "KEY_UP", cmd: pressCmd)
        let root = try decodeJSONObject(jsonString)
        let params = try XCTUnwrap(root["params"] as? [String: Any])
        XCTAssertEqual(params["Cmd"] as? String, "Press")
        XCTAssertEqual(params["DataOfCmd"] as? String, "KEY_UP")
    }

    func testKeyPayloadRejectsEmptyKeyCode() {
        XCTAssertThrowsError(try SamsungKeyMap.keyPayload(keyCode: "   ")) { error in
            guard case TVDeviceError.protocolError = error else {
                XCTFail("Expected TVDeviceError.protocolError, got \(error)")
                return
            }
        }
    }

    // MARK: - Text Payload

    func testTextPayloadBase64Encoding() throws {
        let input = "Breaking Bad: S1/E2?"
        let expectedBase64 = Data(input.utf8).base64EncodedString()

        let jsonString = try SamsungKeyMap.textPayload(input)
        let root = try decodeJSONObject(jsonString)

        XCTAssertEqual(root["method"] as? String, "ms.remote.control")

        let params = try XCTUnwrap(root["params"] as? [String: Any])
        XCTAssertEqual(params["Cmd"] as? String, expectedBase64)
        XCTAssertEqual(params["DataOfCmd"] as? String, "base64")
        XCTAssertEqual(params["TypeOfRemote"] as? String, "SendInputString")

        let decodedData = try XCTUnwrap(Data(base64Encoded: expectedBase64))
        XCTAssertEqual(String(data: decodedData, encoding: .utf8), input)
    }

    // MARK: - App Launch Payload

    func testLaunchAppPayloadUsesEdAppsLaunch() throws {
        let appId = "11101200001"
        let jsonString = try SamsungKeyMap.launchAppPayload(appId: appId)
        let root = try decodeJSONObject(jsonString)

        XCTAssertEqual(root["method"] as? String, "ms.channel.emit")

        let params = try XCTUnwrap(root["params"] as? [String: Any])
        XCTAssertEqual(params["event"] as? String, "ed.apps.launch")
        XCTAssertEqual(params["to"] as? String, "host")

        let data = try XCTUnwrap(params["data"] as? [String: Any])
        XCTAssertEqual(data["appId"] as? String, appId)
        XCTAssertEqual(data["action_type"] as? String, "DEEP_LINK")
    }

    func testLaunchAppPayloadRejectsEmptyAppId() {
        XCTAssertThrowsError(try SamsungKeyMap.launchAppPayload(appId: "")) { error in
            guard case TVDeviceError.protocolError = error else {
                XCTFail("Expected TVDeviceError.protocolError, got \(error)")
                return
            }
        }
    }

    // MARK: - WebSocket URL Construction

    func testBuildWebSocketURLSecureWithTokenAndEncodedBase64() throws {
        // Choose an app name whose Base64 includes `+`, `/`, or `=` characters.
        let appName = "My TV Remote?>~"
        let rawBase64 = Data(appName.utf8).base64EncodedString()
        XCTAssertTrue(
            rawBase64.contains("+") || rawBase64.contains("/") || rawBase64.contains("="),
            "Test fixture should produce base64 special characters, got \(rawBase64)"
        )

        let url = try SamsungKeyMap.buildWebSocketURL(
            host: "192.168.1.42",
            port: 8002,
            secure: true,
            appName: appName,
            token: "98765432+/"
        )

        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "192.168.1.42")
        XCTAssertEqual(url.port, 8002)
        XCTAssertEqual(url.path, "/api/v2/channels/samsung.remote.control")

        let rawQuery = try XCTUnwrap(url.query)
        XCTAssertFalse(rawQuery.contains("+"), "Base64 '+' must be percent-encoded in query string: \(rawQuery)")
        XCTAssertFalse(rawQuery.contains("/"), "Base64 '/' must be percent-encoded in query string: \(rawQuery)")
        XCTAssertTrue(rawQuery.contains("name="))
        XCTAssertTrue(rawQuery.contains("token=98765432%2B%2F"))

        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let nameItem = components.queryItems?.first(where: { $0.name == "name" })?.value
        let tokenItem = components.queryItems?.first(where: { $0.name == "token" })?.value
        XCTAssertEqual(nameItem, rawBase64)
        XCTAssertEqual(tokenItem, "98765432+/")
    }

    func testBuildWebSocketURLInsecureWithoutToken() throws {
        let url = try SamsungKeyMap.buildWebSocketURL(
            host: "192.168.1.88",
            port: 8001,
            secure: false,
            appName: "iPhone",
            token: nil
        )

        XCTAssertEqual(url.scheme, "ws")
        XCTAssertEqual(url.host, "192.168.1.88")
        XCTAssertEqual(url.port, 8001)
        XCTAssertEqual(url.path, "/api/v2/channels/samsung.remote.control")

        let expectedEncodedName = Data("iPhone".utf8).base64EncodedString()
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "name" })?.value, expectedEncodedName)
        XCTAssertNil(components.queryItems?.first(where: { $0.name == "token" }))
    }

    func testBuildWebSocketURLRejectsInvalidHost() {
        XCTAssertThrowsError(
            try SamsungKeyMap.buildWebSocketURL(
                host: "http://bad host/path",
                port: 8002,
                secure: true,
                appName: "Remote",
                token: nil
            )
        ) { error in
            guard case TVDeviceError.invalidHost = error else {
                XCTFail("Expected TVDeviceError.invalidHost, got \(error)")
                return
            }
        }
    }

    // MARK: - Helpers

    private func decodeJSONObject(_ jsonString: String) throws -> [String: Any] {
        let data = try XCTUnwrap(jsonString.data(using: .utf8))
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        return try XCTUnwrap(object as? [String: Any])
    }
}
