import XCTest
#if canImport(UniversalTVRemoteCore)
@testable import UniversalTVRemoteCore
#else
@testable import UniversalTVRemote
#endif

final class KeyMapTests: XCTestCase {

    // MARK: - Samsung Key Map

    func testSamsungCoreNavigationAndPowerKeys() {
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .power), "KEY_POWER")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .powerOff), "KEY_POWEROFF")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .source), "KEY_SOURCE")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .up), "KEY_UP")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .down), "KEY_DOWN")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .left), "KEY_LEFT")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .right), "KEY_RIGHT")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .ok), "KEY_ENTER")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .back), "KEY_RETURN")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .home), "KEY_HOME")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .menu), "KEY_MENU")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .info), "KEY_INFO")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .guide), "KEY_GUIDE")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .exit), "KEY_EXIT")
    }

    func testSamsungVolumeChannelAndMediaKeys() {
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .volumeUp), "KEY_VOLUP")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .volumeDown), "KEY_VOLDOWN")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .mute), "KEY_MUTE")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .channelUp), "KEY_CHUP")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .channelDown), "KEY_CHDOWN")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .previousChannel), "KEY_PRECH")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .channelList), "KEY_CH_LIST")

        XCTAssertEqual(SamsungKeyMap.keyCode(for: .play), "KEY_PLAY")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .pause), "KEY_PAUSE")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .stop), "KEY_STOP")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .rewind), "KEY_REWIND")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .fastForward), "KEY_FF")
    }

    func testSamsungDigitsZeroThroughNine() {
        for digit in 0...9 {
            guard let command = TVRemoteCommand.digit(digit) else {
                XCTFail("Expected TVRemoteCommand.digit(\(digit)) to be non-nil")
                continue
            }
            XCTAssertEqual(SamsungKeyMap.keyCode(for: command), "KEY_\(digit)")
        }
    }

    func testSamsungColorKeysBlueMapsToCyan() {
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .red), "KEY_RED")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .green), "KEY_GREEN")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .yellow), "KEY_YELLOW")
        XCTAssertEqual(SamsungKeyMap.keyCode(for: .blue), "KEY_CYAN")
    }

    func testSamsungKeyCodesHaveExpectedPrefix() {
        let coreCommands: [TVRemoteCommand] = [
            .power, .source, .up, .down, .left, .right, .ok, .back, .home,
            .menu, .info, .guide, .exit, .volumeUp, .volumeDown, .mute,
            .channelUp, .channelDown, .play, .pause, .stop, .rewind, .fastForward,
            .digit0, .digit1, .digit2, .digit3, .digit4, .digit5,
            .digit6, .digit7, .digit8, .digit9,
            .red, .green, .yellow, .blue
        ]
        for command in coreCommands {
            guard let code = SamsungKeyMap.keyCode(for: command) else {
                XCTFail("SamsungKeyMap returned nil for core command \(command.rawValue)")
                continue
            }
            XCTAssertTrue(code.hasPrefix("KEY_"), "Expected KEY_ prefix for \(command.rawValue), got \(code)")
        }
    }

    // MARK: - Android TV Key Map

    func testAndroidTVCriticalKeyCodes() {
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .up), 19)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .down), 20)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .left), 21)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .right), 22)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .ok), 23)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .home), 3)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .back), 4)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .volumeUp), 24)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .volumeDown), 25)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .power), 26)
    }

    func testAndroidTVChannelMediaDigitsAndColorKeys() {
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .mute), 164)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .channelUp), 166)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .channelDown), 167)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .playPause), 85)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .stop), 86)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .nextTrack), 87)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .previousTrack), 88)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .rewind), 89)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .fastForward), 90)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .play), 126)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .pause), 127)

        for digit in 0...9 {
            guard let command = TVRemoteCommand.digit(digit) else {
                XCTFail("Expected TVRemoteCommand.digit(\(digit)) to be non-nil")
                continue
            }
            // KEYCODE_0 == 7 through KEYCODE_9 == 16
            XCTAssertEqual(AndroidTVKeyMap.keyCode(for: command), Int32(7 + digit))
        }

        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .red), 183)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .green), 184)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .yellow), 185)
        XCTAssertEqual(AndroidTVKeyMap.keyCode(for: .blue), 186)
    }

    func testAndroidTVCoreCommandsAreAllMapped() {
        let coreCommands: [TVRemoteCommand] = [
            .power, .up, .down, .left, .right, .ok, .back, .home,
            .menu, .volumeUp, .volumeDown, .mute, .channelUp, .channelDown,
            .play, .pause, .playPause, .stop, .rewind, .fastForward,
            .digit0, .digit1, .digit2, .digit3, .digit4, .digit5,
            .digit6, .digit7, .digit8, .digit9,
            .red, .green, .yellow, .blue, .backspace
        ]
        for command in coreCommands {
            let code = AndroidTVKeyMap.keyCode(for: command)
            XCTAssertNotNil(code, "AndroidTVKeyMap returned nil for core command \(command.rawValue)")
            if let code {
                XCTAssertGreaterThan(code, 0, "Expected positive key code for \(command.rawValue)")
            }
        }
    }
}
