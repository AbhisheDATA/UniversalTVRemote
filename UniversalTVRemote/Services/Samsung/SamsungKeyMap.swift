import Foundation

/// Pure-Foundation mapping and JSON payload builder for the Samsung Tizen Smart View WebSocket API.
public enum SamsungKeyMap {
    /// Maps a brand-neutral `TVRemoteCommand` to a Samsung Tizen `KEY_*` code.
    /// Returns `nil` for commands handled out-of-band (e.g., Wake-on-LAN) or unsupported by Tizen.
    public static func keyCode(for command: TVRemoteCommand) -> String? {
        switch command {
        // Power & Source
        case .power: return "KEY_POWER"
        case .powerOff: return "KEY_POWEROFF"
        case .wakeUp: return nil
        case .source: return "KEY_SOURCE"
        case .hdmi1: return "KEY_HDMI1"
        case .hdmi2: return "KEY_HDMI2"
        case .hdmi3: return "KEY_HDMI3"
        case .hdmi4: return "KEY_HDMI4"

        // Navigation
        case .up: return "KEY_UP"
        case .down: return "KEY_DOWN"
        case .left: return "KEY_LEFT"
        case .right: return "KEY_RIGHT"
        case .ok: return "KEY_ENTER"
        case .back: return "KEY_RETURN"
        case .home: return "KEY_HOME"
        case .menu: return "KEY_MENU"
        case .settings: return "KEY_MENU"
        case .info: return "KEY_INFO"
        case .guide: return "KEY_GUIDE"
        case .exit: return "KEY_EXIT"
        case .voiceSearch: return nil
        case .appSwitch: return "KEY_APPS"

        // Volume & Channel
        case .volumeUp: return "KEY_VOLUP"
        case .volumeDown: return "KEY_VOLDOWN"
        case .mute: return "KEY_MUTE"
        case .channelUp: return "KEY_CHUP"
        case .channelDown: return "KEY_CHDOWN"
        case .previousChannel: return "KEY_PRECH"
        case .channelList: return "KEY_CH_LIST"

        // Playback
        case .play: return "KEY_PLAY"
        case .pause: return "KEY_PAUSE"
        case .playPause: return "KEY_PLAY"
        case .stop: return "KEY_STOP"
        case .rewind: return "KEY_REWIND"
        case .fastForward: return "KEY_FF"
        case .previousTrack: return "KEY_REWIND"
        case .nextTrack: return "KEY_FF"
        case .captions: return "KEY_CAPTION"
        case .audioTrack: return "KEY_AD"

        // Numbers
        case .digit0: return "KEY_0"
        case .digit1: return "KEY_1"
        case .digit2: return "KEY_2"
        case .digit3: return "KEY_3"
        case .digit4: return "KEY_4"
        case .digit5: return "KEY_5"
        case .digit6: return "KEY_6"
        case .digit7: return "KEY_7"
        case .digit8: return "KEY_8"
        case .digit9: return "KEY_9"

        // Color keys (Samsung Tizen maps Blue to KEY_CYAN)
        case .red: return "KEY_RED"
        case .green: return "KEY_GREEN"
        case .yellow: return "KEY_YELLOW"
        case .blue: return "KEY_CYAN"

        // Special / Extra
        case .tools: return "KEY_TOOLS"
        case .pictureSize: return "KEY_PICTURE_SIZE"
        case .ambient: return "KEY_AMBIENT"
        case .search: return "KEY_SEARCH"
        case .backspace: return "KEY_CLEAR"
        case .enterTextConfirm: return "KEY_ENTER"
        }
    }

    /// Converts a brand-neutral key press direction to Samsung's `Cmd` action string.
    public static func samsungCommandName(for direction: TVKeyDirection) -> String {
        switch direction {
        case .short: return "Click"
        case .pressDown: return "Press"
        case .pressUp: return "Release"
        }
    }

    /// Encodes a remote key JSON frame for the `samsung.remote.control` channel.
    public static func keyPayload(keyCode: String, cmd: String = "Click") throws -> String {
        let trimmedKey = keyCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw TVDeviceError.protocolError("Samsung key code cannot be empty.")
        }
        let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else {
            throw TVDeviceError.protocolError("Samsung command direction cannot be empty.")
        }
        let message = RemoteKeyMessage(
            method: "ms.remote.control",
            params: RemoteKeyParams(
                cmd: trimmedCmd,
                dataOfCmd: trimmedKey,
                option: "false",
                typeOfRemote: "SendRemoteKey"
            )
        )
        return try encodeJSON(message)
    }

    /// Encodes a text input JSON frame (`SendInputString`) with UTF-8 Base64 encoding.
    public static func textPayload(_ text: String) throws -> String {
        let base64Text = Data(text.utf8).base64EncodedString()
        let message = TextInputMessage(
            method: "ms.remote.control",
            params: TextInputParams(
                cmd: base64Text,
                dataOfCmd: "base64",
                typeOfRemote: "SendInputString"
            )
        )
        return try encodeJSON(message)
    }

    /// Encodes a Tizen app launch emit frame (`ed.apps.launch`).
    public static func launchAppPayload(appId: String) throws -> String {
        let trimmedAppId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppId.isEmpty else {
            throw TVDeviceError.protocolError("Samsung app ID cannot be empty.")
        }
        let message = LaunchAppMessage(
            method: "ms.channel.emit",
            params: LaunchAppParams(
                data: LaunchAppData(
                    actionType: "DEEP_LINK",
                    appId: trimmedAppId
                ),
                event: "ed.apps.launch",
                to: "host"
            )
        )
        return try encodeJSON(message)
    }

    /// Builds the `ws://` or `wss://` Smart View remote control WebSocket URL.
    /// Base64 `+`, `/`, and `=` characters are explicitly percent-encoded so query parsing never corrupts them.
    public static func buildWebSocketURL(
        host: String,
        port: Int,
        secure: Bool,
        appName: String,
        token: String?
    ) throws -> URL {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            throw TVDeviceError.invalidHost(host)
        }
        guard (1...65535).contains(port) else {
            throw TVDeviceError.connectionFailed("Invalid Samsung TV port: \(port)")
        }

        let resolvedName = appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "iPhone TV Remote"
            : appName
        let encodedAppName = Data(resolvedName.utf8).base64EncodedString()

        var queryItems = ["name=\(percentEncodeQueryValue(encodedAppName))"]
        if let rawToken = token?.trimmingCharacters(in: .whitespacesAndNewlines), !rawToken.isEmpty {
            queryItems.append("token=\(percentEncodeQueryValue(rawToken))")
        }

        let scheme = secure ? "wss" : "ws"
        let formattedHost = formatHostForURL(trimmedHost)
        let urlString = "\(scheme)://\(formattedHost):\(port)/api/v2/channels/samsung.remote.control?\(queryItems.joined(separator: "&"))"

        guard let url = URL(string: urlString) else {
            throw TVDeviceError.invalidHost(host)
        }
        return url
    }

    /// Builds the REST URL used to launch an installed Samsung Tizen app (`POST http://<host>:8001/api/v2/applications/<appId>`).
    public static func buildLaunchAppRESTURL(
        host: String,
        port: Int = 8001,
        appId: String
    ) throws -> URL {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            throw TVDeviceError.invalidHost(host)
        }
        guard (1...65535).contains(port) else {
            throw TVDeviceError.connectionFailed("Invalid Samsung REST port: \(port)")
        }
        let trimmedAppId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppId.isEmpty else {
            throw TVDeviceError.protocolError("Samsung app ID cannot be empty.")
        }

        let formattedHost = formatHostForURL(trimmedHost)
        let encodedAppId = percentEncodeQueryValue(trimmedAppId)
        guard let url = URL(string: "http://\(formattedHost):\(port)/api/v2/applications/\(encodedAppId)") else {
            throw TVDeviceError.protocolError("Invalid Samsung app launch URL for app ID \(trimmedAppId).")
        }
        return url
    }

    // MARK: - Private Encoding Helpers

    private static func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        guard let json = String(data: data, encoding: .utf8) else {
            throw TVDeviceError.protocolError("Failed to encode Samsung payload as UTF-8.")
        }
        return json
    }

    private static func percentEncodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func formatHostForURL(_ host: String) -> String {
        guard host.contains(":") else {
            return host
        }
        let escapedZone = host.contains("%25") ? host : host.replacingOccurrences(of: "%", with: "%25")
        if escapedZone.hasPrefix("[") && escapedZone.hasSuffix("]") {
            return escapedZone
        }
        return "[\(escapedZone)]"
    }

    private struct RemoteKeyMessage: Encodable {
        let method: String
        let params: RemoteKeyParams
    }

    private struct RemoteKeyParams: Encodable {
        let cmd: String
        let dataOfCmd: String
        let option: String
        let typeOfRemote: String

        enum CodingKeys: String, CodingKey {
            case cmd = "Cmd"
            case dataOfCmd = "DataOfCmd"
            case option = "Option"
            case typeOfRemote = "TypeOfRemote"
        }
    }

    private struct TextInputMessage: Encodable {
        let method: String
        let params: TextInputParams
    }

    private struct TextInputParams: Encodable {
        let cmd: String
        let dataOfCmd: String
        let typeOfRemote: String

        enum CodingKeys: String, CodingKey {
            case cmd = "Cmd"
            case dataOfCmd = "DataOfCmd"
            case typeOfRemote = "TypeOfRemote"
        }
    }

    private struct LaunchAppMessage: Encodable {
        let method: String
        let params: LaunchAppParams
    }

    private struct LaunchAppParams: Encodable {
        let data: LaunchAppData
        let event: String
        let to: String
    }

    private struct LaunchAppData: Encodable {
        let actionType: String
        let appId: String

        enum CodingKeys: String, CodingKey {
            case actionType = "action_type"
            case appId
        }
    }
}
