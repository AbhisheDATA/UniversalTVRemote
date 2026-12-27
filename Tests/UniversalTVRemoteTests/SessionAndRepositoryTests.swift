import XCTest
@testable import UniversalTVRemote

// MARK: - Test Doubles

private final class MockStorage: TVStorageProviding {
    var devices: [TVDevice] = []
    var lastActiveDeviceId: String?
    var preferences: RemotePreferences = RemotePreferences(
        hapticsEnabled: true,
        autoReconnect: false,
        showDemoDevice: true,
        clientDeviceName: "Test iPhone",
        useAccentOrange: true,
        confirmPowerOff: false,
        hasCompletedOnboarding: true
    )
    var credentialsByDeviceId: [String: TVCredentials] = [:]
    var removedDeviceIds: [String] = []
    var savedCredentialsCalls: [(deviceId: String, credentials: TVCredentials)] = []

    func loadSavedDevices() -> [TVDevice] {
        devices
    }

    func saveDevices(_ devices: [TVDevice]) {
        self.devices = devices
    }

    func upsertDevice(_ device: TVDevice) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
    }

    func removeDevice(id: String) {
        removedDeviceIds.append(id)
        devices.removeAll { $0.id == id }
        credentialsByDeviceId.removeValue(forKey: id)
        if lastActiveDeviceId == id {
            lastActiveDeviceId = nil
        }
    }

    func loadLastActiveDeviceId() -> String? {
        lastActiveDeviceId
    }

    func saveLastActiveDeviceId(_ id: String?) {
        lastActiveDeviceId = id
    }

    func loadPreferences() -> RemotePreferences {
        preferences
    }

    func savePreferences(_ preferences: RemotePreferences) {
        self.preferences = preferences
    }

    func loadCredentials(for deviceId: String) -> TVCredentials? {
        credentialsByDeviceId[deviceId]
    }

    func saveCredentials(_ credentials: TVCredentials, for deviceId: String) {
        credentialsByDeviceId[deviceId] = credentials
        savedCredentialsCalls.append((deviceId: deviceId, credentials: credentials))
    }

    func deleteCredentials(for deviceId: String) {
        credentialsByDeviceId.removeValue(forKey: deviceId)
    }
}

private final class MockHaptics: HapticProviding {
    var isEnabled: Bool = true
    var keyTapCount = 0
    var navigationTickCount = 0
    var confirmTapCount = 0
    var powerImpactCount = 0
    var successCount = 0
    var errorCount = 0
    var warningCount = 0

    func keyTap() { keyTapCount += 1 }
    func navigationTick() { navigationTickCount += 1 }
    func confirmTap() { confirmTapCount += 1 }
    func powerImpact() { powerImpactCount += 1 }
    func successNotification() { successCount += 1 }
    func errorNotification() { errorCount += 1 }
    func warningNotification() { warningCount += 1 }
}

private final class MockWakeOnLAN: WakeOnLANProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(mac: String, host: String?)] = []
    var errorToThrow: Error?

    var calls: [(mac: String, host: String?)] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }

    func wake(macAddress: String, hostHint: String?) async throws {
        lock.lock()
        _calls.append((mac: macAddress, host: hostHint))
        let error = errorToThrow
        lock.unlock()
        if let error {
            throw error
        }
    }
}

private final class MockTVProtocolClient: TVProtocolClient, @unchecked Sendable {
    let device: TVDevice
    let events: AsyncStream<TVClientEvent>

    private let lock = NSLock()
    private let continuation: AsyncStream<TVClientEvent>.Continuation?

    private var _connectCalls: [TVCredentials?] = []
    private var _disconnectCount = 0
    private var _sentCommands: [(TVRemoteCommand, TVKeyDirection)] = []
    private var _sentTexts: [String] = []
    private var _launchedApps: [TVAppShortcut] = []
    private var _connectError: Error?
    private var _sendCommandError: Error?
    private var _autoConnect: Bool = true

    init(device: TVDevice, autoConnect: Bool = true) {
        self.device = device
        self._autoConnect = autoConnect
        var captured: AsyncStream<TVClientEvent>.Continuation?
        self.events = AsyncStream { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    deinit {
        continuation?.finish()
    }

    var connectCalls: [TVCredentials?] { withLock { _connectCalls } }
    var disconnectCount: Int { withLock { _disconnectCount } }
    var sentCommands: [(TVRemoteCommand, TVKeyDirection)] { withLock { _sentCommands } }
    var sentTexts: [String] { withLock { _sentTexts } }
    var launchedApps: [TVAppShortcut] { withLock { _launchedApps } }

    func setConnectError(_ error: Error?) {
        withLock { _connectError = error }
    }

    func setSendCommandError(_ error: Error?) {
        withLock { _sendCommandError = error }
    }

    func emit(_ event: TVClientEvent) {
        continuation?.yield(event)
    }

    func connect(credentials: TVCredentials?) async throws {
        let errorToThrow: Error?
        let shouldAutoConnect: Bool
        lock.lock()
        _connectCalls.append(credentials)
        errorToThrow = _connectError
        shouldAutoConnect = _autoConnect
        lock.unlock()

        if let errorToThrow {
            throw errorToThrow
        }
        if shouldAutoConnect {
            emit(.stateChanged(.connected))
        }
    }

    func disconnect() async {
        withLock { _disconnectCount += 1 }
        emit(.stateChanged(.disconnected))
    }

    func startPairing() async throws {
        emit(.stateChanged(.awaitingPinCode))
    }

    func submitPairingCode(_ code: String) async throws {
        emit(.pairingSucceeded)
    }

    func cancelPairing() async {
        emit(.stateChanged(.disconnected))
    }

    func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection) async throws {
        let errorToThrow: Error?
        lock.lock()
        _sentCommands.append((command, direction))
        errorToThrow = _sendCommandError
        lock.unlock()

        if let errorToThrow {
            throw errorToThrow
        }
        emit(.commandAcknowledged(command))
    }

    func sendText(_ text: String) async throws {
        withLock { _sentTexts.append(text) }
    }

    func deleteBackward() async throws {}

    func launchApp(_ app: TVAppShortcut) async throws {
        withLock { _launchedApps.append(app) }
    }

    func movePointer(dx: Double, dy: Double) async throws {}
    func clickPointer() async throws {}

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

private final class MockClientFactory: TVClientFactoring, @unchecked Sendable {
    private let lock = NSLock()
    private var clientsByDeviceId: [String: MockTVProtocolClient] = [:]
    private let fallbackToDemo: Bool

    init(fallbackToDemo: Bool = false) {
        self.fallbackToDemo = fallbackToDemo
    }

    func register(_ client: MockTVProtocolClient, for deviceId: String) {
        lock.lock()
        clientsByDeviceId[deviceId] = client
        lock.unlock()
    }

    func makeClient(for device: TVDevice, clientName: String) -> TVProtocolClient {
        lock.lock()
        let existing = clientsByDeviceId[device.id]
        lock.unlock()
        if let existing {
            return existing
        }
        if fallbackToDemo && device.platform == .demo {
            return DemoTVClient(device: device)
        }
        let created = MockTVProtocolClient(device: device)
        register(created, for: device.id)
        return created
    }
}

// MARK: - Tests

@MainActor
final class SessionAndRepositoryTests: XCTestCase {

    private let samsungTV = TVDevice(
        id: "samsung-living-room",
        name: "Living Room QLED",
        host: "192.168.1.42",
        port: 8002,
        platform: .samsungTizen,
        modelName: "QN65QN90B",
        macAddress: "AA:BB:CC:DD:EE:FF",
        useSecureTransport: true,
        isPaired: false,
        isFavorite: false
    )

    private let androidTV = TVDevice(
        id: "android-bedroom",
        name: "Bedroom Shield",
        host: "192.168.1.55",
        port: 6466,
        platform: .androidTV,
        modelName: "SHIELD Android TV",
        useSecureTransport: true,
        isPaired: false,
        isFavorite: false
    )

    private func waitUntil(
        timeout: TimeInterval = 2.0,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }

    func testDemoTVConnectAndVolumeUpdate() async {
        let storage = MockStorage()
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory(fallbackToDemo: true)
        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        session.connect(to: .demoDevice)
        let connected = await waitUntil(timeout: 2.0) {
            session.connectionState == .connected && session.volumeState != nil
        }
        XCTAssertTrue(connected, "Demo TV should connect and report initial volume state")
        let initialVolume = session.volumeState?.level ?? 0

        session.sendCommand(.volumeUp, direction: .short)
        let updated = await waitUntil(timeout: 1.5) {
            (session.volumeState?.level ?? 0) == initialVolume + 1
        }
        XCTAssertTrue(updated, "Sending volumeUp to Demo TV should increment volumeLevel")
        XCTAssertGreaterThan(haptics.navigationTickCount, 0)
    }

    func testCommandForwardingAndHaptics() async {
        let storage = MockStorage()
        storage.devices = [samsungTV]
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory()
        let mockClient = MockTVProtocolClient(device: samsungTV)
        factory.register(mockClient, for: samsungTV.id)

        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        session.connect(to: samsungTV)
        let connected = await waitUntil { session.connectionState == .connected }
        XCTAssertTrue(connected)

        session.sendCommand(.ok, direction: .short)
        session.sendCommand(.up, direction: .pressDown)

        let forwarded = await waitUntil { mockClient.sentCommands.count == 2 }
        XCTAssertTrue(forwarded)
        XCTAssertEqual(mockClient.sentCommands[0].0, .ok)
        XCTAssertEqual(mockClient.sentCommands[0].1, .short)
        XCTAssertEqual(mockClient.sentCommands[1].0, .up)
        XCTAssertEqual(mockClient.sentCommands[1].1, .pressDown)
        XCTAssertEqual(haptics.confirmTapCount, 1)
        XCTAssertEqual(haptics.navigationTickCount, 1)
    }

    func testCredentialPersistenceOnTokenAndCertificateEvents() async {
        let storage = MockStorage()
        storage.devices = [samsungTV]
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory()
        let mockClient = MockTVProtocolClient(device: samsungTV)
        factory.register(mockClient, for: samsungTV.id)

        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        session.connect(to: samsungTV)
        let connected = await waitUntil { session.connectionState == .connected }
        XCTAssertTrue(connected)

        mockClient.emit(.tokenUpdated(deviceId: samsungTV.id, token: "tok-99887766"))
        mockClient.emit(.serverCertificatePinned(deviceId: samsungTV.id, sha256Fingerprint: "AA:BB:CC:11:22"))

        let persisted = await waitUntil {
            let creds = storage.credentialsByDeviceId[self.samsungTV.id]
            return creds?.samsungToken == "tok-99887766" && creds?.pinnedCertSHA256 == "AA:BB:CC:11:22"
        }
        XCTAssertTrue(persisted, "Both Samsung token and pinned SHA-256 fingerprint should be persisted")
        XCTAssertNotNil(storage.credentialsByDeviceId[samsungTV.id]?.pairedAt)
    }

    func testPairingSheetPresentedOnAwaitingPinCode() async {
        let storage = MockStorage()
        storage.devices = [androidTV]
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory()
        let mockClient = MockTVProtocolClient(device: androidTV, autoConnect: false)
        factory.register(mockClient, for: androidTV.id)

        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        session.connect(to: androidTV)
        mockClient.emit(.stateChanged(.awaitingPinCode))

        let presented = await waitUntil {
            session.isPairingSheetPresented && session.pairingDevice?.id == self.androidTV.id
        }
        XCTAssertTrue(presented, "Receiving .awaitingPinCode for a PIN-capable TV should present the pairing sheet")
        XCTAssertEqual(session.connectionState, .awaitingPinCode)
    }

    func testFavoriteTogglingAndDeviceRemoval() async {
        let storage = MockStorage()
        storage.devices = [samsungTV, androidTV]
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory()

        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        session.toggleFavorite(id: androidTV.id)
        XCTAssertEqual(session.savedDevices.first?.id, androidTV.id, "Favorited device should sort first")
        XCTAssertTrue(session.savedDevices.first?.isFavorite ?? false)

        session.removeDevice(id: samsungTV.id)
        XCTAssertTrue(storage.removedDeviceIds.contains(samsungTV.id))
        XCTAssertFalse(session.savedDevices.contains(where: { $0.id == samsungTV.id }))
    }

    func testErrorPropagationOnConnectAndCommandFailure() async {
        let storage = MockStorage()
        storage.devices = [samsungTV]
        let haptics = MockHaptics()
        let wol = MockWakeOnLAN()
        let factory = MockClientFactory()
        let mockClient = MockTVProtocolClient(device: samsungTV)
        mockClient.setConnectError(TVDeviceError.unauthorized)
        factory.register(mockClient, for: samsungTV.id)

        let session = TVSessionManager(
            repository: storage,
            clientFactory: factory,
            haptics: haptics,
            wakeOnLAN: wol
        )

        // Command while disconnected reports notConnected error.
        session.sendCommand(.home, direction: .short)
        XCTAssertEqual(session.lastError, TVDeviceError.notConnected.localizedDescription)
        XCTAssertEqual(haptics.warningCount, 1)

        // Connect failure propagates unauthorized error.
        session.connect(to: samsungTV)
        let failed = await waitUntil {
            session.lastError == TVDeviceError.unauthorized.localizedDescription
        }
        XCTAssertTrue(failed)
        XCTAssertEqual(session.connectionState, .failed(TVDeviceError.unauthorized.localizedDescription))
        XCTAssertGreaterThan(haptics.errorCount, 0)

        // Command failure after connecting propagates error (fresh client avoids reusing single-consumer AsyncStream).
        let secondClient = MockTVProtocolClient(device: samsungTV)
        secondClient.setSendCommandError(TVDeviceError.connectionFailed("Socket closed"))
        factory.register(secondClient, for: samsungTV.id)
        session.connect(to: samsungTV)
        let connected = await waitUntil { session.connectionState == .connected }
        XCTAssertTrue(connected)

        session.sendCommand(.menu, direction: .short)
        let commandError = await waitUntil {
            session.lastError == TVDeviceError.connectionFailed("Socket closed").localizedDescription
        }
        XCTAssertTrue(commandError)
    }

    func testDeviceRepositoryDeduplicatesAndSortsFavoritesFirst() {
        var fav = androidTV
        fav.isFavorite = true
        let older = TVDevice(
            id: "old",
            name: "Alpha TV",
            host: "192.168.1.10",
            platform: .samsungTizen,
            lastConnectedAt: Date(timeIntervalSince1970: 100)
        )
        let newer = TVDevice(
            id: "new",
            name: "Zeta TV",
            host: "192.168.1.20",
            platform: .samsungTizen,
            lastConnectedAt: Date(timeIntervalSince1970: 500)
        )
        let duplicateOlder = TVDevice(
            id: "old",
            name: "Alpha TV Updated",
            host: "192.168.1.11",
            platform: .samsungTizen,
            lastConnectedAt: Date(timeIntervalSince1970: 100)
        )

        let sorted = DeviceRepository.deduplicatedAndSorted([older, .demoDevice, newer, fav, duplicateOlder])
        XCTAssertEqual(sorted.map(\.id), [fav.id, "new", "old", TVDevice.demoDevice.id])
        XCTAssertEqual(sorted[2].name, "Alpha TV Updated")
    }
}
