import Foundation

/// Supported TV control protocols.
public enum TVPlatform: String, Codable, CaseIterable, Identifiable, Sendable {
    case samsungTizen
    case androidTV
    case demo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .samsungTizen: return "Samsung TV"
        case .androidTV: return "Android TV"
        case .demo: return "Demo TV"
        }
    }

    public var shortBadge: String {
        switch self {
        case .samsungTizen: return "Tizen"
        case .androidTV: return "Android/Google"
        case .demo: return "Demo"
        }
    }

    public var systemImage: String {
        switch self {
        case .samsungTizen: return "tv"
        case .androidTV: return "tv.and.mediabox"
        case .demo: return "sparkles.tv"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .samsungTizen: return 8002
        case .androidTV: return 6466
        case .demo: return 0
        }
    }

    public var pairingPort: Int {
        switch self {
        case .samsungTizen: return 8002
        case .androidTV: return 6467
        case .demo: return 0
        }
    }
}

/// Feature capability flags declared by each TV adapter.
public struct TVCapabilities: Codable, Hashable, Sendable {
    public var supportsPowerOnViaWOL: Bool
    public var supportsTextInput: Bool
    public var supportsLiveVolumeFeedback: Bool
    public var supportsLivePowerFeedback: Bool
    public var supportsAppLaunch: Bool
    public var supportsTouchpadPointer: Bool
    public var supportsPinPairing: Bool
    public var supportsColorKeys: Bool
    public var supportsChannelKeys: Bool
    public var supportsInputSelection: Bool
    public var supportsVoiceSearchTrigger: Bool

    public init(
        supportsPowerOnViaWOL: Bool = true,
        supportsTextInput: Bool = true,
        supportsLiveVolumeFeedback: Bool = false,
        supportsLivePowerFeedback: Bool = false,
        supportsAppLaunch: Bool = true,
        supportsTouchpadPointer: Bool = false,
        supportsPinPairing: Bool = false,
        supportsColorKeys: Bool = true,
        supportsChannelKeys: Bool = true,
        supportsInputSelection: Bool = true,
        supportsVoiceSearchTrigger: Bool = true
    ) {
        self.supportsPowerOnViaWOL = supportsPowerOnViaWOL
        self.supportsTextInput = supportsTextInput
        self.supportsLiveVolumeFeedback = supportsLiveVolumeFeedback
        self.supportsLivePowerFeedback = supportsLivePowerFeedback
        self.supportsAppLaunch = supportsAppLaunch
        self.supportsTouchpadPointer = supportsTouchpadPointer
        self.supportsPinPairing = supportsPinPairing
        self.supportsColorKeys = supportsColorKeys
        self.supportsChannelKeys = supportsChannelKeys
        self.supportsInputSelection = supportsInputSelection
        self.supportsVoiceSearchTrigger = supportsVoiceSearchTrigger
    }

    public static let samsungDefault = TVCapabilities(
        supportsPowerOnViaWOL: true,
        supportsTextInput: true,
        supportsLiveVolumeFeedback: false,
        supportsLivePowerFeedback: true,
        supportsAppLaunch: true,
        supportsTouchpadPointer: false,
        supportsPinPairing: false,
        supportsColorKeys: true,
        supportsChannelKeys: true,
        supportsInputSelection: true,
        supportsVoiceSearchTrigger: false
    )

    public static let androidTVDefault = TVCapabilities(
        supportsPowerOnViaWOL: true,
        supportsTextInput: true,
        supportsLiveVolumeFeedback: true,
        supportsLivePowerFeedback: true,
        supportsAppLaunch: true,
        supportsTouchpadPointer: false,
        supportsPinPairing: true,
        supportsColorKeys: true,
        supportsChannelKeys: true,
        supportsInputSelection: true,
        supportsVoiceSearchTrigger: true
    )

    public static let demoDefault = TVCapabilities(
        supportsPowerOnViaWOL: true,
        supportsTextInput: true,
        supportsLiveVolumeFeedback: true,
        supportsLivePowerFeedback: true,
        supportsAppLaunch: true,
        supportsTouchpadPointer: true,
        supportsPinPairing: false,
        supportsColorKeys: true,
        supportsChannelKeys: true,
        supportsInputSelection: true,
        supportsVoiceSearchTrigger: true
    )

    public static func defaultCapabilities(for platform: TVPlatform) -> TVCapabilities {
        switch platform {
        case .samsungTizen: return .samsungDefault
        case .androidTV: return .androidTVDefault
        case .demo: return .demoDefault
        }
    }
}

/// Discovered or saved television device.
public struct TVDevice: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var host: String
    public var port: Int
    public var platform: TVPlatform
    public var modelName: String?
    public var manufacturer: String?
    public var macAddress: String?
    public var osVersion: String?
    public var useSecureTransport: Bool
    public var isPaired: Bool
    public var isFavorite: Bool
    public var lastConnectedAt: Date?
    public var capabilities: TVCapabilities

    public init(
        id: String,
        name: String,
        host: String,
        port: Int? = nil,
        platform: TVPlatform,
        modelName: String? = nil,
        manufacturer: String? = nil,
        macAddress: String? = nil,
        osVersion: String? = nil,
        useSecureTransport: Bool = true,
        isPaired: Bool = false,
        isFavorite: Bool = false,
        lastConnectedAt: Date? = nil,
        capabilities: TVCapabilities? = nil
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port ?? platform.defaultPort
        self.platform = platform
        self.modelName = modelName
        self.manufacturer = manufacturer
        self.macAddress = macAddress
        self.osVersion = osVersion
        self.useSecureTransport = useSecureTransport
        self.isPaired = isPaired
        self.isFavorite = isFavorite
        self.lastConnectedAt = lastConnectedAt
        self.capabilities = capabilities ?? TVCapabilities.defaultCapabilities(for: platform)
    }

    public var subtitle: String {
        if platform == .demo {
            return "Virtual Simulator TV • Instant Preview"
        }
        if let modelName, !modelName.isEmpty {
            return "\(modelName) • \(host)"
        }
        return "\(platform.displayName) • \(host)"
    }

    public static let demoDevice = TVDevice(
        id: "demo-living-room-tv",
        name: "Living Room TV (Demo)",
        host: "127.0.0.1",
        port: 0,
        platform: .demo,
        modelName: "Virtual OLED 65\"",
        manufacturer: "UniversalTV",
        macAddress: "00:11:22:33:44:55",
        osVersion: "Demo OS 1.0",
        useSecureTransport: false,
        isPaired: true,
        isFavorite: false,
        lastConnectedAt: nil,
        capabilities: .demoDefault
    )
}

/// High-level connection lifecycle for the active TV session.
public enum TVConnectionState: Equatable, Sendable {
    case disconnected
    case discovering
    case connecting
    case awaitingTVApproval
    case awaitingPinCode
    case connected
    case reconnecting(attempt: Int)
    case failed(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .discovering, .connecting, .reconnecting: return true
        default: return false
        }
    }

    public var statusLabel: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .discovering: return "Scanning..."
        case .connecting: return "Connecting..."
        case .awaitingTVApproval: return "Allow on TV"
        case .awaitingPinCode: return "Enter PIN"
        case .connected: return "Connected"
        case .reconnecting(let attempt): return "Reconnecting (\(attempt))..."
        case .failed(let message): return message.isEmpty ? "Connection failed" : message
        }
    }
}

/// Direction of a remote key event (supports short tap and press-and-hold).
public enum TVKeyDirection: String, Codable, Sendable {
    case short
    case pressDown
    case pressUp
}

/// Brand-neutral remote commands inspired by Mi Remote.
public enum TVRemoteCommand: String, CaseIterable, Codable, Identifiable, Sendable {
    // Power & Source
    case power
    case powerOff
    case wakeUp
    case source
    case hdmi1
    case hdmi2
    case hdmi3
    case hdmi4

    // Navigation
    case up
    case down
    case left
    case right
    case ok
    case back
    case home
    case menu
    case settings
    case info
    case guide
    case exit
    case voiceSearch
    case appSwitch

    // Volume & Channel
    case volumeUp
    case volumeDown
    case mute
    case channelUp
    case channelDown
    case previousChannel
    case channelList

    // Playback
    case play
    case pause
    case playPause
    case stop
    case rewind
    case fastForward
    case previousTrack
    case nextTrack
    case captions
    case audioTrack

    // Numbers
    case digit0
    case digit1
    case digit2
    case digit3
    case digit4
    case digit5
    case digit6
    case digit7
    case digit8
    case digit9

    // Color keys
    case red
    case green
    case yellow
    case blue

    // Special / Extra
    case tools
    case pictureSize
    case ambient
    case search
    case backspace
    case enterTextConfirm

    public var id: String { rawValue }

    public var isRepeatableOnHold: Bool {
        switch self {
        case .up, .down, .left, .right, .volumeUp, .volumeDown, .channelUp, .channelDown, .rewind, .fastForward:
            return true
        default:
            return false
        }
    }

    public static func digit(_ number: Int) -> TVRemoteCommand? {
        switch number {
        case 0: return .digit0
        case 1: return .digit1
        case 2: return .digit2
        case 3: return .digit3
        case 4: return .digit4
        case 5: return .digit5
        case 6: return .digit6
        case 7: return .digit7
        case 8: return .digit8
        case 9: return .digit9
        default: return nil
        }
    }
}

/// Live volume reported by TVs that expose volume feedback (Android TV / Demo).
public struct TVVolumeState: Equatable, Codable, Sendable {
    public var level: Int
    public var maxLevel: Int
    public var isMuted: Bool

    public init(level: Int, maxLevel: Int, isMuted: Bool) {
        self.level = level
        self.maxLevel = max(1, maxLevel)
        self.isMuted = isMuted
    }

    public var fraction: Double {
        Double(min(max(level, 0), maxLevel)) / Double(maxLevel)
    }
}

/// Focused text field metadata reported by Android TV IME events.
public struct TVTextFieldState: Equatable, Codable, Sendable {
    public var isFocused: Bool
    public var currentValue: String
    public var label: String?
    public var imeCounter: Int
    public var fieldCounter: Int

    public init(
        isFocused: Bool = false,
        currentValue: String = "",
        label: String? = nil,
        imeCounter: Int = 0,
        fieldCounter: Int = 0
    ) {
        self.isFocused = isFocused
        self.currentValue = currentValue
        self.label = label
        self.imeCounter = imeCounter
        self.fieldCounter = fieldCounter
    }
}

/// Streaming app shortcut that works across Samsung Tizen and Android TV.
public struct TVAppShortcut: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var symbolName: String
    public var accentHex: String
    public var samsungAppId: String?
    public var androidAppLink: String?
    public var androidPackage: String?

    public init(
        id: String,
        name: String,
        symbolName: String,
        accentHex: String,
        samsungAppId: String? = nil,
        androidAppLink: String? = nil,
        androidPackage: String? = nil
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.accentHex = accentHex
        self.samsungAppId = samsungAppId
        self.androidAppLink = androidAppLink
        self.androidPackage = androidPackage
    }
}

/// Async events pushed from a TV protocol adapter to the session manager.
public enum TVClientEvent: Equatable, Sendable {
    case stateChanged(TVConnectionState)
    case tokenUpdated(deviceId: String, token: String)
    case serverCertificatePinned(deviceId: String, sha256Fingerprint: String)
    case volumeChanged(TVVolumeState)
    case powerChanged(isOn: Bool)
    case currentAppChanged(packageOrId: String)
    case textFieldChanged(TVTextFieldState)
    case deviceInfoUpdated(modelName: String?, macAddress: String?, osVersion: String?)
    case pairingSucceeded
    case pairingFailed(String)
    case commandAcknowledged(TVRemoteCommand)
    case error(String)
}

/// Domain errors thrown by discovery, pairing, crypto, and transport layers.
public enum TVDeviceError: LocalizedError, Equatable, Sendable {
    case invalidHost(String)
    case invalidMacAddress(String)
    case invalidPairingCode(String)
    case pairingRequired
    case pairingRejected(String)
    case unauthorized
    case unsupportedCommand(TVRemoteCommand)
    case unsupportedPlatform(TVPlatform)
    case connectionFailed(String)
    case timeout
    case notConnected
    case protocolError(String)
    case certificateError(String)
    case localNetworkDenied
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidHost(let host):
            return "Invalid IP address or hostname: \(host)"
        case .invalidMacAddress(let mac):
            return "Invalid MAC address: \(mac)"
        case .invalidPairingCode(let msg):
            return msg.isEmpty ? "The 6-character pairing code is invalid." : msg
        case .pairingRequired:
            return "This TV requires pairing before sending commands."
        case .pairingRejected(let reason):
            return "Pairing rejected: \(reason)"
        case .unauthorized:
            return "Access was denied by the TV. Please approve the prompt or pair again."
        case .unsupportedCommand(let command):
            return "Command \(command.rawValue) is not supported on this TV."
        case .unsupportedPlatform(let platform):
            return "\(platform.displayName) is not supported here."
        case .connectionFailed(let reason):
            return "Could not connect to TV: \(reason)"
        case .timeout:
            return "The TV took too long to respond."
        case .notConnected:
            return "Not connected to any TV."
        case .protocolError(let detail):
            return "TV protocol error: \(detail)"
        case .certificateError(let detail):
            return "Certificate error: \(detail)"
        case .localNetworkDenied:
            return "Local Network permission is off. Enable it in iOS Settings to discover TVs."
        case .cancelled:
            return "Operation cancelled."
        }
    }
}

/// User-configurable app preferences persisted via UserDefaults.
public struct RemotePreferences: Codable, Equatable, Sendable {
    public var hapticsEnabled: Bool
    public var autoReconnect: Bool
    public var showDemoDevice: Bool
    public var clientDeviceName: String
    public var useAccentOrange: Bool
    public var confirmPowerOff: Bool
    public var hasCompletedOnboarding: Bool

    public init(
        hapticsEnabled: Bool = true,
        autoReconnect: Bool = true,
        showDemoDevice: Bool = true,
        clientDeviceName: String = "iPhone TV Remote",
        useAccentOrange: Bool = true,
        confirmPowerOff: Bool = false,
        hasCompletedOnboarding: Bool = false
    ) {
        self.hapticsEnabled = hapticsEnabled
        self.autoReconnect = autoReconnect
        self.showDemoDevice = showDemoDevice
        self.clientDeviceName = clientDeviceName
        self.useAccentOrange = useAccentOrange
        self.confirmPowerOff = confirmPowerOff
        self.hasCompletedOnboarding = hasCompletedOnboarding
    }
}

/// Pairing token & trust metadata persisted in Keychain.
public struct TVCredentials: Codable, Equatable, Sendable {
    public var samsungToken: String?
    public var pinnedCertSHA256: String?
    public var pairedAt: Date?

    public init(
        samsungToken: String? = nil,
        pinnedCertSHA256: String? = nil,
        pairedAt: Date? = nil
    ) {
        self.samsungToken = samsungToken
        self.pinnedCertSHA256 = pinnedCertSHA256
        self.pairedAt = pairedAt
    }
}
