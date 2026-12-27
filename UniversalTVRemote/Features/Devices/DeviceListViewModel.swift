import Combine
import Foundation

/// Thread-safe task container allowing clean cancellation from `@MainActor` methods and nonisolated `deinit`.
private final class DiscoveryTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var streamTask: Task<Void, Never>?

    func startIfNeeded(_ factory: () -> Task<Void, Never>) {
        lock.lock()
        let needsStart = (streamTask == nil)
        lock.unlock()
        guard needsStart else { return }
        let created = factory()
        lock.lock()
        if streamTask == nil {
            streamTask = created
        } else {
            lock.unlock()
            created.cancel()
            return
        }
        lock.unlock()
    }

    func cancelStream() {
        lock.lock()
        let current = streamTask
        streamTask = nil
        lock.unlock()
        current?.cancel()
    }
}

/// ViewModel managing SSDP/mDNS discovery, manual IP probing, Wake-on-LAN actions, and TV connections.
@MainActor
public final class DeviceListViewModel: ObservableObject {
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var discoveredDevices: [TVDevice] = []
    @Published public var manualAddError: String?
    @Published public private(set) var isProbing: Bool = false
    @Published public var statusMessage: String?
    @Published public var wakeError: String?
    @Published public private(set) var wakingDeviceId: String?

    private let session: TVSessionManager
    private let discovery: TVDiscoveryProviding
    private let wakeOnLAN: WakeOnLANProviding

    private let streamBox = DiscoveryTaskBox()
    private var scanLifecycleTask: Task<Void, Never>?
    private var scanTimeoutTask: Task<Void, Never>?
    private var statusClearTask: Task<Void, Never>?

    public init(
        session: TVSessionManager,
        discovery: TVDiscoveryProviding,
        wakeOnLAN: WakeOnLANProviding = WakeOnLANService()
    ) {
        self.session = session
        self.discovery = discovery
        self.wakeOnLAN = wakeOnLAN
    }

    deinit {
        streamBox.cancelStream()
    }

    /// Ensures a single subscriber consumes the discovery `AsyncStream` and starts an active SSDP + mDNS scan.
    public func startScan() {
        scanTimeoutTask?.cancel()
        scanLifecycleTask?.cancel()

        // Single-consumer AsyncStream: subscribe once for the lifetime of this ViewModel
        // so switching tabs does not terminate or duplicate the stream iterator.
        let stream = discovery.discoveredDevicesStream
        streamBox.startIfNeeded {
            Task { @MainActor [weak self] in
                for await devices in stream {
                    guard !Task.isCancelled else { break }
                    self?.discoveredDevices = devices
                }
            }
        }

        isScanning = true
        scanLifecycleTask = Task { [weak self] in
            guard let self else { return }
            await self.discovery.startScanning()
        }

        scanTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 25_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.discovery.stopScanning()
            self.isScanning = false
        }
    }

    /// Stops active scanning while preserving the single discovery stream subscription for tab revisits.
    public func stopScan() {
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
        scanLifecycleTask?.cancel()
        scanLifecycleTask = nil
        isScanning = false

        let discovery = self.discovery
        Task {
            await discovery.stopScanning()
        }
    }

    /// Restarts SSDP + mDNS discovery cleanly (used by pull-to-refresh and toolbar retry).
    public func restartScan() async {
        scanTimeoutTask?.cancel()
        scanLifecycleTask?.cancel()
        await discovery.stopScanning()
        startScan()
    }

    /// Probes a host by IP/hostname, applies optional name/MAC overrides, and saves the TV on success.
    @discardableResult
    public func probeAndAdd(
        host: String,
        name: String?,
        platform: TVPlatform?,
        mac: String?
    ) async -> TVDevice? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            manualAddError = "Enter a valid IP address or hostname (for example, 192.168.1.50)."
            return nil
        }

        let trimmedMac = mac?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var normalizedMac: String?
        if !trimmedMac.isEmpty {
            guard let validMac = TVInputValidator.normalizeMacAddress(trimmedMac) else {
                manualAddError = "Enter a valid 12-digit MAC address (for example, AA:BB:CC:DD:EE:FF)."
                return nil
            }
            normalizedMac = validMac
        }

        manualAddError = nil
        isProbing = true
        defer { isProbing = false }

        do {
            var device = try await discovery.probeHost(trimmedHost, preferredPlatform: platform)
            let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmedName.isEmpty {
                device.name = trimmedName
            }
            if let normalizedMac {
                device.macAddress = normalizedMac
            }
            session.saveDevice(device)
            showTemporaryStatus("Added \(device.name)")
            return device
        } catch {
            manualAddError = error.localizedDescription
            return nil
        }
    }

    /// Saves a TV manually when probing fails (e.g., while the TV is currently in standby).
    @discardableResult
    public func addManuallyWithoutProbe(
        host: String,
        name: String?,
        platform: TVPlatform,
        mac: String?
    ) -> TVDevice? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            manualAddError = "Enter a valid IP address or hostname."
            return nil
        }

        let trimmedMac = mac?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var normalizedMac: String?
        if !trimmedMac.isEmpty {
            guard let validMac = TVInputValidator.normalizeMacAddress(trimmedMac) else {
                manualAddError = "Enter a valid MAC address (for example, AA:BB:CC:DD:EE:FF)."
                return nil
            }
            normalizedMac = validMac
        }

        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmedName.isEmpty ? "\(platform.displayName) (\(trimmedHost))" : trimmedName

        let device = TVDevice(
            id: "manual-\(platform.rawValue)-\(trimmedHost.lowercased())",
            name: resolvedName,
            host: trimmedHost,
            port: platform.defaultPort,
            platform: platform,
            macAddress: normalizedMac,
            useSecureTransport: platform != .demo,
            isPaired: false,
            isFavorite: false
        )

        manualAddError = nil
        session.saveDevice(device)
        showTemporaryStatus("Saved \(device.name) (offline)")
        return device
    }

    /// Initiates connection/pairing with the chosen TV via the session manager.
    public func connect(to device: TVDevice) {
        session.connect(to: device)
    }

    /// Sends a Wake-on-LAN magic packet to a saved TV or falls back to the active TV wake helper.
    public func wakeDevice(_ device: TVDevice) {
        if device.platform == .demo {
            showTemporaryStatus("Demo TV is always awake.")
            return
        }

        if let mac = device.macAddress, !mac.isEmpty {
            wakingDeviceId = device.id
            Task { [weak self] in
                guard let self else { return }
                defer { self.wakingDeviceId = nil }
                do {
                    try await self.wakeOnLAN.wake(macAddress: mac, hostHint: device.host)
                    self.showTemporaryStatus("Magic packet sent to \(device.name)")
                } catch {
                    self.wakeError = error.localizedDescription
                }
            }
        } else if device.id == session.activeDevice?.id {
            session.wakeActiveDevice()
        } else {
            wakeError = "No MAC address saved for \(device.name). Connect while the TV is on or add it manually with its MAC address to enable Wake-on-LAN."
        }
    }

    /// Resets stored pairing state/credentials for the given device.
    public func resetPairing(for device: TVDevice) {
        session.resetPairing(for: device.id)
        showTemporaryStatus("Pairing reset for \(device.name)")
    }

    /// Saved devices filtered by Demo TV preference and sorted with favorites first.
    public func sortedSavedDevices(from savedDevices: [TVDevice], showDemo: Bool) -> [TVDevice] {
        let filtered = savedDevices.filter { device in
            showDemo || device.platform != .demo
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isFavorite != rhs.isFavorite {
                return lhs.isFavorite && !rhs.isFavorite
            }
            if lhs.platform == .demo && rhs.platform != .demo {
                return false
            }
            if rhs.platform == .demo && lhs.platform != .demo {
                return true
            }
            if let lDate = lhs.lastConnectedAt, let rDate = rhs.lastConnectedAt, lDate != rDate {
                return lDate > rDate
            }
            if lhs.lastConnectedAt != nil && rhs.lastConnectedAt == nil {
                return true
            }
            if lhs.lastConnectedAt == nil && rhs.lastConnectedAt != nil {
                return false
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Discovered devices excluding TVs already present in Saved TVs.
    public func nearbyUnsavedDevices(savedDevices: [TVDevice], showDemo: Bool) -> [TVDevice] {
        discoveredDevices.filter { discovered in
            if !showDemo && discovered.platform == .demo {
                return false
            }
            return !savedDevices.contains { saved in
                saved.id == discovered.id ||
                (saved.host.caseInsensitiveCompare(discovered.host) == .orderedSame && saved.platform == discovered.platform)
            }
        }
    }

    /// Shows a brief feedback banner on the Devices screen.
    public func showTemporaryStatus(_ message: String) {
        statusClearTask?.cancel()
        statusMessage = message
        statusClearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }
}
