import Foundation

/// Aggregates SSDP (Samsung Tizen), mDNS (Android TV / Google TV), and manual IP probing
/// into a single deduplicated stream of discovered `TVDevice` entries.
public final class TVDiscoveryCoordinator: TVDiscoveryProviding, @unchecked Sendable {
    public let discoveredDevicesStream: AsyncStream<[TVDevice]>

    public var isLocalNetworkDenied: Bool {
        mdnsService.isLocalNetworkDenied || ssdpService.isLocalNetworkDenied
    }

    public var onLocalNetworkDenied: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onLocalNetworkDenied
        }
        set {
            lock.lock()
            _onLocalNetworkDenied = newValue
            lock.unlock()
        }
    }

    private let ssdpService: SSDPDiscoveryService
    private let mdnsService: MDNSDiscoveryService
    private let manualProbeService: ManualIPProbeService
    private let continuation: AsyncStream<[TVDevice]>.Continuation?
    private let lock = NSLock()

    private var devicesByKey: [DeviceKey: TVDevice] = [:]
    private var ssdpTask: Task<Void, Never>?
    private var mdnsTask: Task<Void, Never>?
    private var _onLocalNetworkDenied: (@Sendable () -> Void)?

    private struct DeviceKey: Hashable, Sendable {
        let host: String
        let platform: TVPlatform

        init(device: TVDevice) {
            self.host = device.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.platform = device.platform
        }
    }

    public init(
        ssdpService: SSDPDiscoveryService? = nil,
        mdnsService: MDNSDiscoveryService? = nil,
        manualProbeService: ManualIPProbeService = ManualIPProbeService()
    ) {
        let resolvedSSDP = ssdpService ?? SSDPDiscoveryService(probeService: manualProbeService)
        let resolvedMDNS = mdnsService ?? MDNSDiscoveryService()

        self.ssdpService = resolvedSSDP
        self.mdnsService = resolvedMDNS
        self.manualProbeService = manualProbeService

        var captured: AsyncStream<[TVDevice]>.Continuation?
        self.discoveredDevicesStream = AsyncStream<[TVDevice]> { continuation in
            captured = continuation
        }
        self.continuation = captured

        resolvedSSDP.onPermissionDenied = { [weak self] in
            self?.notifyLocalNetworkDenied()
        }
        resolvedMDNS.onPermissionDenied = { [weak self] in
            self?.notifyLocalNetworkDenied()
        }

        // Keep single consumer tasks alive across start/stop cycles so cancelling a scan
        // never terminates the underlying AsyncStreams prematurely.
        let ssdpStream = resolvedSSDP.discoveredDevices
        let mdnsStream = resolvedMDNS.discoveredDevices

        self.ssdpTask = Task { [weak self] in
            for await device in ssdpStream {
                guard !Task.isCancelled, let self else { break }
                _ = self.record(device)
            }
        }

        self.mdnsTask = Task { [weak self] in
            for await device in mdnsStream {
                guard !Task.isCancelled, let self else { break }
                _ = self.record(device)
            }
        }
    }

    deinit {
        ssdpService.stopScanning()
        mdnsService.stopScanning()
        ssdpTask?.cancel()
        mdnsTask?.cancel()
        continuation?.finish()
    }

    public func startScanning() async {
        guard !Task.isCancelled else { return }
        let snapshot = currentDevices()
        if !snapshot.isEmpty {
            continuation?.yield(snapshot)
        }
        ssdpService.startScanning()
        mdnsService.startScanning()
    }

    public func stopScanning() async {
        ssdpService.stopScanning()
        mdnsService.stopScanning()
    }

    public func probeHost(_ host: String, preferredPlatform: TVPlatform? = nil) async throws -> TVDevice {
        let probed = try await manualProbeService.probe(host: host, preferredPlatform: preferredPlatform)
        return record(probed)
    }

    /// Clears cached discovery entries and emits an empty list.
    public func clearDiscoveredDevices() {
        lock.lock()
        devicesByKey.removeAll()
        lock.unlock()
        continuation?.yield([])
    }

    /// Returns the currently discovered devices sorted deterministically.
    public func currentDevices() -> [TVDevice] {
        lock.lock()
        let values = Array(devicesByKey.values)
        lock.unlock()
        return Self.sortedDevices(values)
    }

    /// Merges two discoveries for the same `(host, platform)` keeping the richest metadata
    /// while preserving `existing.id` for stable SwiftUI list identity.
    public static func merge(existing: TVDevice, incoming: TVDevice) -> TVDevice {
        let existingIsGeneric = isGenericName(existing.name, host: existing.host, platform: existing.platform)
        let incomingIsGeneric = isGenericName(incoming.name, host: incoming.host, platform: incoming.platform)

        let chosenName: String
        if !incomingIsGeneric && existingIsGeneric {
            chosenName = incoming.name
        } else if !existingIsGeneric && incomingIsGeneric {
            chosenName = existing.name
        } else if !incomingIsGeneric && !existingIsGeneric {
            chosenName = incoming.name.count >= existing.name.count ? incoming.name : existing.name
        } else {
            chosenName = existing.name
        }

        let existingRichness = metadataRichness(existing)
        let incomingRichness = metadataRichness(incoming)
        let preferIncomingTransport = incomingRichness >= existingRichness

        let chosenManufacturer: String?
        let incomingMfr = nonEmpty(incoming.manufacturer)
        let existingMfr = nonEmpty(existing.manufacturer)
        if let incomingMfr, incomingMfr.lowercased() != existing.platform.displayName.lowercased() {
            chosenManufacturer = incomingMfr
        } else {
            chosenManufacturer = existingMfr ?? incomingMfr
        }

        let chosenLastConnected: Date?
        switch (existing.lastConnectedAt, incoming.lastConnectedAt) {
        case (let lhs?, let rhs?):
            chosenLastConnected = max(lhs, rhs)
        case (let lhs?, nil):
            chosenLastConnected = lhs
        case (nil, let rhs?):
            chosenLastConnected = rhs
        case (nil, nil):
            chosenLastConnected = nil
        }

        return TVDevice(
            id: existing.id,
            name: chosenName,
            host: existing.host,
            port: preferIncomingTransport && incoming.port > 0 ? incoming.port : (existing.port > 0 ? existing.port : incoming.port),
            platform: existing.platform,
            modelName: nonEmpty(incoming.modelName) ?? nonEmpty(existing.modelName),
            manufacturer: chosenManufacturer,
            macAddress: nonEmpty(incoming.macAddress) ?? nonEmpty(existing.macAddress),
            osVersion: nonEmpty(incoming.osVersion) ?? nonEmpty(existing.osVersion),
            useSecureTransport: preferIncomingTransport ? incoming.useSecureTransport : existing.useSecureTransport,
            isPaired: existing.isPaired || incoming.isPaired,
            isFavorite: existing.isFavorite || incoming.isFavorite,
            lastConnectedAt: chosenLastConnected,
            capabilities: preferIncomingTransport ? incoming.capabilities : existing.capabilities
        )
    }

    // MARK: - Private Helpers

    @discardableResult
    private func record(_ device: TVDevice) -> TVDevice {
        let key = DeviceKey(device: device)
        let stored: TVDevice
        let snapshot: [TVDevice]

        lock.lock()
        if let existing = devicesByKey[key] {
            stored = Self.merge(existing: existing, incoming: device)
        } else {
            stored = device
        }
        devicesByKey[key] = stored
        snapshot = Self.sortedDevices(Array(devicesByKey.values))
        lock.unlock()

        continuation?.yield(snapshot)
        return stored
    }

    private func notifyLocalNetworkDenied() {
        lock.lock()
        let callback = _onLocalNetworkDenied
        lock.unlock()
        callback?()
    }

    private static func sortedDevices(_ devices: [TVDevice]) -> [TVDevice] {
        devices.sorted { lhs, rhs in
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            if lhs.host != rhs.host {
                return lhs.host < rhs.host
            }
            return lhs.platform.rawValue < rhs.platform.rawValue
        }
    }

    private static func metadataRichness(_ device: TVDevice) -> Int {
        var score = 0
        if !isGenericName(device.name, host: device.host, platform: device.platform) { score += 2 }
        if nonEmpty(device.macAddress) != nil { score += 2 }
        if nonEmpty(device.modelName) != nil { score += 1 }
        if nonEmpty(device.osVersion) != nil { score += 1 }
        return score
    }

    private static func isGenericName(_ name: String, host: String, platform: TVPlatform) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        let hostLower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let platformLower = platform.displayName.lowercased()
        let genericValues: Set<String> = [
            platformLower,
            "samsung tv",
            "android tv",
            "smart tv",
            "tv",
            "\(platformLower) (\(hostLower))",
            "samsung tv (\(hostLower))",
            "android tv (\(hostLower))",
            hostLower
        ]
        return genericValues.contains(lower)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
