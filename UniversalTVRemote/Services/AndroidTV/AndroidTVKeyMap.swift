import Foundation

/// Maps brand-neutral `TVRemoteCommand` and `TVKeyDirection` values to
/// Android `KeyEvent` keycodes and Android TV Remote v2 key directions.
public enum AndroidTVKeyMap {
    /// Returns the Android `KeyEvent` integer code for `command`, or `nil` when unsupported.
    public static func keyCode(for command: TVRemoteCommand) -> Int32? {
        switch command {
        // Power & Source
        case .power: return 26            // KEYCODE_POWER
        case .powerOff: return 223        // KEYCODE_SLEEP
        case .wakeUp: return 224          // KEYCODE_WAKEUP
        case .source: return 178          // KEYCODE_TV_INPUT
        case .hdmi1: return 243           // KEYCODE_TV_INPUT_HDMI_1
        case .hdmi2: return 244           // KEYCODE_TV_INPUT_HDMI_2
        case .hdmi3: return 245           // KEYCODE_TV_INPUT_HDMI_3
        case .hdmi4: return 246           // KEYCODE_TV_INPUT_HDMI_4

        // Navigation
        case .up: return 19               // KEYCODE_DPAD_UP
        case .down: return 20             // KEYCODE_DPAD_DOWN
        case .left: return 21             // KEYCODE_DPAD_LEFT
        case .right: return 22            // KEYCODE_DPAD_RIGHT
        case .ok: return 23               // KEYCODE_DPAD_CENTER
        case .back: return 4              // KEYCODE_BACK
        case .home: return 3              // KEYCODE_HOME
        case .menu: return 82             // KEYCODE_MENU
        case .settings: return 176        // KEYCODE_SETTINGS
        case .info: return 165            // KEYCODE_INFO
        case .guide: return 172           // KEYCODE_GUIDE
        case .exit: return 4              // KEYCODE_BACK
        case .voiceSearch: return 84      // KEYCODE_SEARCH
        case .appSwitch: return 187       // KEYCODE_APP_SWITCH

        // Volume & Channel
        case .volumeUp: return 24         // KEYCODE_VOLUME_UP
        case .volumeDown: return 25       // KEYCODE_VOLUME_DOWN
        case .mute: return 164            // KEYCODE_VOLUME_MUTE
        case .channelUp: return 166       // KEYCODE_CHANNEL_UP
        case .channelDown: return 167     // KEYCODE_CHANNEL_DOWN
        case .previousChannel: return 229 // KEYCODE_LAST_CHANNEL
        case .channelList: return 172     // KEYCODE_GUIDE

        // Playback
        case .play: return 126            // KEYCODE_MEDIA_PLAY
        case .pause: return 127           // KEYCODE_MEDIA_PAUSE
        case .playPause: return 85        // KEYCODE_MEDIA_PLAY_PAUSE
        case .stop: return 86             // KEYCODE_MEDIA_STOP
        case .rewind: return 89           // KEYCODE_MEDIA_REWIND
        case .fastForward: return 90      // KEYCODE_MEDIA_FAST_FORWARD
        case .previousTrack: return 88    // KEYCODE_MEDIA_PREVIOUS
        case .nextTrack: return 87        // KEYCODE_MEDIA_NEXT
        case .captions: return 175        // KEYCODE_CAPTIONS
        case .audioTrack: return 222      // KEYCODE_MEDIA_AUDIO_TRACK

        // Numbers
        case .digit0: return 7            // KEYCODE_0
        case .digit1: return 8            // KEYCODE_1
        case .digit2: return 9            // KEYCODE_2
        case .digit3: return 10           // KEYCODE_3
        case .digit4: return 11           // KEYCODE_4
        case .digit5: return 12           // KEYCODE_5
        case .digit6: return 13           // KEYCODE_6
        case .digit7: return 14           // KEYCODE_7
        case .digit8: return 15           // KEYCODE_8
        case .digit9: return 16           // KEYCODE_9

        // Color keys
        case .red: return 183             // KEYCODE_PROG_RED
        case .green: return 184           // KEYCODE_PROG_GREEN
        case .yellow: return 185          // KEYCODE_PROG_YELLOW
        case .blue: return 186            // KEYCODE_PROG_BLUE

        // Special / Extra
        case .tools: return 82            // KEYCODE_MENU
        case .pictureSize: return 255     // KEYCODE_TV_ZOOM_MODE
        case .ambient: return nil         // No standard Android TV KeyEvent
        case .search: return 84           // KEYCODE_SEARCH
        case .backspace: return 67        // KEYCODE_DEL
        case .enterTextConfirm: return 66 // KEYCODE_ENTER
        }
    }

    /// Returns the Android TV Remote v2 `RemoteDirection` enum value:
    /// `SHORT = 3`, `START_LONG = 1`, `END_LONG = 2`.
    public static func directionCode(for direction: TVKeyDirection) -> Int32 {
        switch direction {
        case .short: return 3
        case .pressDown: return 1
        case .pressUp: return 2
        }
    }
}
