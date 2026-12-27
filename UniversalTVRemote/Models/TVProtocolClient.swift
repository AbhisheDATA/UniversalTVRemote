import Foundation

/// Unified adapter contract implemented by Samsung Tizen, Android TV v2, and Demo clients.
public protocol TVProtocolClient: AnyObject, Sendable {
    var device: TVDevice { get }
    var events: AsyncStream<TVClientEvent> { get }

    func connect(credentials: TVCredentials?) async throws
    func disconnect() async
    func startPairing() async throws
    func submitPairingCode(_ code: String) async throws
    func cancelPairing() async
    func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection) async throws
    func sendText(_ text: String) async throws
    func deleteBackward() async throws
    func launchApp(_ app: TVAppShortcut) async throws
    func movePointer(dx: Double, dy: Double) async throws
    func clickPointer() async throws
}

public extension TVProtocolClient {
    func sendCommand(_ command: TVRemoteCommand) async throws {
        try await sendCommand(command, direction: .short)
    }
}

/// Discovery provider aggregating SSDP (Samsung) and mDNS (Android TV) scanners.
public protocol TVDiscoveryProviding: AnyObject {
    var discoveredDevicesStream: AsyncStream<[TVDevice]> { get }
    func startScanning() async
    func stopScanning() async
    func probeHost(_ host: String, preferredPlatform: TVPlatform?) async throws -> TVDevice
}

/// Persistent storage contract for saved TVs, preferences, and Keychain credentials.
public protocol TVStorageProviding: AnyObject {
    func loadSavedDevices() -> [TVDevice]
    func saveDevices(_ devices: [TVDevice])
    func upsertDevice(_ device: TVDevice)
    func removeDevice(id: String)
    func loadLastActiveDeviceId() -> String?
    func saveLastActiveDeviceId(_ id: String?)
    func loadPreferences() -> RemotePreferences
    func savePreferences(_ preferences: RemotePreferences)
    func loadCredentials(for deviceId: String) -> TVCredentials?
    func saveCredentials(_ credentials: TVCredentials, for deviceId: String)
    func deleteCredentials(for deviceId: String)
}

/// Haptic feedback abstraction (UIKit-backed on iOS, no-op in tests).
public protocol HapticProviding: AnyObject {
    var isEnabled: Bool { get set }
    func keyTap()
    func navigationTick()
    func confirmTap()
    func powerImpact()
    func successNotification()
    func errorNotification()
    func warningNotification()
}

/// Wake-on-LAN UDP magic packet sender.
public protocol WakeOnLANProviding: Sendable {
    func wake(macAddress: String, hostHint: String?) async throws
}

/// Factory creating protocol clients for a target TVDevice.
public protocol TVClientFactoring: Sendable {
    func makeClient(for device: TVDevice, clientName: String) -> TVProtocolClient
}

/// Pure-Swift validation helpers usable in both app targets and headless tests.
public enum TVInputValidator {
    /// Validates an IPv4 address, IPv6 literal, or simple LAN hostname (e.g. `livingroom.local`).
    public static func isValidHost(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !host.contains(" "), !host.contains("/") else { return false }
        if isValidIPv4(host) { return true }
        if host.contains(":") && !host.contains("..") {
            let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF:%")
            return host.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
        let pattern = "^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$"
        return host.range(of: pattern, options: .regularExpression) != nil
    }

    public static func isValidIPv4(_ raw: String) -> Bool {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, let val = Int(part) else { return false }
            return val >= 0 && val <= 255
        }
    }

    /// Normalizes a 6-character Android TV hexadecimal pairing code (uppercase, stripped spaces/hyphens).
    public static func normalizePairingCode(_ raw: String) -> String {
        let filtered = raw.uppercased().filter { $0.isNumber || ("A"..."F").contains($0) }
        return String(filtered.prefix(6))
    }

    public static func isValidPairingCode(_ raw: String) -> Bool {
        let normalized = normalizePairingCode(raw)
        return normalized.count == 6
    }

    /// Normalizes a MAC address string to uppercase colon-delimited bytes, or nil if invalid.
    public static func normalizeMacAddress(_ raw: String) -> String? {
        let hex = raw.uppercased().filter { $0.isNumber || ("A"..."F").contains($0) }
        guard hex.count == 12 else { return nil }
        var octets: [String] = []
        var idx = hex.startIndex
        for _ in 0..<6 {
            let next = hex.index(idx, offsetBy: 2)
            octets.append(String(hex[idx..<next]))
            idx = next
        }
        return octets.joined(separator: ":")
    }
}
