import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class WakeOnLANTests: XCTestCase {

    // MARK: - WakeOnLANService.buildMagicPacket

    func testBuildMagicPacketColonFormat() throws {
        let packet = try WakeOnLANService.buildMagicPacket(macAddress: "AA:BB:CC:DD:EE:FF")
        assertValidMagicPacket(packet, expectedMac: [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
    }

    func testBuildMagicPacketDashFormatLowercase() throws {
        let packet = try WakeOnLANService.buildMagicPacket(macAddress: "01-23-45-ab-cd-ef")
        assertValidMagicPacket(packet, expectedMac: [0x01, 0x23, 0x45, 0xAB, 0xCD, 0xEF])
    }

    func testBuildMagicPacketBareHexFormat() throws {
        let packet = try WakeOnLANService.buildMagicPacket(macAddress: "deadbeef0011")
        assertValidMagicPacket(packet, expectedMac: [0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x11])
    }

    func testBuildMagicPacketRejectsInvalidMacAddresses() {
        let invalidInputs = [
            "",
            "AA:BB:CC:DD:EE",
            "AA:BB:CC:DD:EE:FF:00",
            "ZZ:BB:CC:DD:EE:FF",
            "not-a-mac-address",
            "12345"
        ]
        for mac in invalidInputs {
            XCTAssertThrowsError(try WakeOnLANService.buildMagicPacket(macAddress: mac)) { error in
                guard case TVDeviceError.invalidMacAddress = error else {
                    XCTFail("Expected TVDeviceError.invalidMacAddress for '\(mac)', got \(error)")
                    return
                }
            }
        }
    }

    // MARK: - TVInputValidator

    func testValidatorIPv4Addresses() {
        XCTAssertTrue(TVInputValidator.isValidIPv4("192.168.1.42"))
        XCTAssertTrue(TVInputValidator.isValidIPv4("10.0.0.1"))
        XCTAssertTrue(TVInputValidator.isValidIPv4("0.0.0.0"))
        XCTAssertTrue(TVInputValidator.isValidIPv4("255.255.255.255"))

        XCTAssertFalse(TVInputValidator.isValidIPv4(""))
        XCTAssertFalse(TVInputValidator.isValidIPv4("192.168.1"))
        XCTAssertFalse(TVInputValidator.isValidIPv4("192.168.1.256"))
        XCTAssertFalse(TVInputValidator.isValidIPv4("192.168.1.1.1"))
        XCTAssertFalse(TVInputValidator.isValidIPv4("192.168.one.1"))
        XCTAssertFalse(TVInputValidator.isValidIPv4("192.168.-1.1"))
    }

    func testValidatorHostnames() {
        XCTAssertTrue(TVInputValidator.isValidHost("192.168.1.50"))
        XCTAssertTrue(TVInputValidator.isValidHost("  10.0.1.9  "))
        XCTAssertTrue(TVInputValidator.isValidHost("livingroom.local"))
        XCTAssertTrue(TVInputValidator.isValidHost("samsung-tv-01"))
        XCTAssertTrue(TVInputValidator.isValidHost("fe80::1"))

        XCTAssertFalse(TVInputValidator.isValidHost(""))
        XCTAssertFalse(TVInputValidator.isValidHost("http://192.168.1.50"))
        XCTAssertFalse(TVInputValidator.isValidHost("192.168.1.50/api"))
        XCTAssertFalse(TVInputValidator.isValidHost("my living room tv"))
        XCTAssertFalse(TVInputValidator.isValidHost("-invalid-.local"))
    }

    func testValidatorPairingCodes() {
        XCTAssertEqual(TVInputValidator.normalizePairingCode("a1-b2 c3"), "A1B2C3")
        XCTAssertEqual(TVInputValidator.normalizePairingCode("ff00aa99"), "FF00AA")
        XCTAssertTrue(TVInputValidator.isValidPairingCode("a1b2c3"))
        XCTAssertTrue(TVInputValidator.isValidPairingCode("12 34 AB"))
        XCTAssertFalse(TVInputValidator.isValidPairingCode("12345"))
        XCTAssertFalse(TVInputValidator.isValidPairingCode("12345G"))
        XCTAssertFalse(TVInputValidator.isValidPairingCode(""))
    }

    func testValidatorMacNormalization() {
        XCTAssertEqual(TVInputValidator.normalizeMacAddress("aa-bb-cc-dd-ee-ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(TVInputValidator.normalizeMacAddress("001122334455"), "00:11:22:33:44:55")
        XCTAssertEqual(TVInputValidator.normalizeMacAddress("aa:bb:cc:dd:ee:ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertNil(TVInputValidator.normalizeMacAddress("aa:bb:cc"))
        XCTAssertNil(TVInputValidator.normalizeMacAddress("zz:bb:cc:dd:ee:ff"))
    }

    // MARK: - Helpers

    private func assertValidMagicPacket(_ packet: Data, expectedMac: [UInt8], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(packet.count, 102, "Magic packet must be exactly 102 bytes", file: file, line: line)
        let bytes = Array(packet)
        XCTAssertEqual(Array(bytes[0..<6]), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], "First 6 bytes must be 0xFF", file: file, line: line)
        for repetition in 0..<16 {
            let start = 6 + (repetition * 6)
            let end = start + 6
            XCTAssertEqual(
                Array(bytes[start..<end]),
                expectedMac,
                "MAC repetition #\(repetition) mismatch",
                file: file,
                line: line
            )
        }
    }
}
