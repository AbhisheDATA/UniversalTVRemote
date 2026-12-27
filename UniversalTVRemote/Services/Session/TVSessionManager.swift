import Foundation
import Combine

/// Default client factory constructing Samsung Tizen, Android TV v2, or Demo protocol adapters.
public struct DefaultTVClientFactory: TVClientFactoring {
    private let wakeOnLAN: WakeOnLANProviding?

    public init(wakeOnLAN: WakeOnLANProviding? = nil) {
        self.wakeOnLAN = wakeOnLAN
    }

    public func makeClient(for device: TVDevice, clientName: String) -> TVProtocolClient {
        switch device.platform {
        case .samsungTizen:
            #if canImport(Network)
            return SamsungWebSocketClient(
                device: device,
                clientName: clientName,
                wakeOnLAN: wakeOnLAN
            )
            #else
            return DemoTVClient(device: device)
            #endif
        case .androidTV:
            #if canImport(Network)
            return AndroidTVRemoteClient(
                device: device,
                clientName: clientName,
                wakeOnLAN: wakeOnLAN
            )
            #else
            return DemoTVClient(device: device)
            #endif
        case .demo:
            return DemoTVClient(device: device)
        }
    }
}

/// Thread-safe task container enabling clean cancellation from both `@MainActor` methods and nonisolated `deinit`.
private final class CancellableTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [String: Task<Void, Never>] = [:]

    func set(_ task: Task<Void, Never>?, forKey key: String) {
        lock.lock()
        let previous = tasks[key]
        if let task {
            tasks[key] = task
        } else {
            tasks.removeValue(forKey: key)
        }
        lock.unlock()
        previous?.cancel()
    }

    func cancel(key: String) {
        set(nil, forKey: key)
    }

    func cancelAll() {
        lock.lock()
        let current = Array(tasks.values)
        tasks.removeAll()
        lock.unlock()
        for task in current {
            task.cancel()
        }
    }
}

/// Central coordinator for active TV connection state, saved devices, pairing sheet lifecycle,
/// credential persistence, haptics, and bounded auto-reconnect.
@MainActor
public final class TVSessionManager: ObservableObject {
    @Published public private(set) var activeDevice: TVDevice?
    @Published public private(set) var connectionState: TVConnectionState = .disconnected
    @Published public private(set) var volumeState: TVVolumeState?
    @Published public private(set) var isPowerOn: Bool = true
    @Published public private(set) var currentAppId: String?
    @Published public private(set) var textFieldState: TVTextFieldState = TVTextFieldState()
    @Published public private(set) var lastError: String?
    @Published public private(set) var savedDevices: [TVDevice] = []
    @Published public private(set) var preferences: RemotePreferences
    @Published public var isPairingSheetPresented: Bool = false
    @Published public private(set) var pairingDevice: TVDevice?
    @Published public var pairingError: String?
    @Published public var isSubmittingPairingCode: Bool = false
    @Published public private(set) var lastCommandFeedback: String?

    private let repository: TVStorageProviding
    private let clientFactory: TVClientFactoring
    private let haptics: HapticProviding
    private let wakeOnLAN: WakeOnLANProviding

    private var activeClient: TVProtocolClient?
    private var pairingClient: TVProtocolClient?
    private let taskBox = CancellableTaskBox()

    private var isUserInitiatedDisconnect: Bool = false
    private var reconnectAttempt: Int = 0
    private let maxReconnectAttempts: Int = 3
    private let reconnectDelaysNanoseconds: [UInt64] = [
        1_000_000_000, // 1s
        2_000_000_000, // 2s
        4_000_000_000  // 4s
    ]

    private var sessionGeneration: UInt64 = 0
    private var pairingGeneration: UInt64 = 0

    public init(
        repository: TVStorageProviding,
        clientFactory: TVClientFactoring,
        haptics: HapticProviding,
        wakeOnLAN: WakeOnLANProviding
    ) {
        self.repository = repository
        self.clientFactory = clientFactory
        self.haptics = haptics
        self.wakeOnLAN = wakeOnLAN

        let loadedPreferences = repository.loadPreferences()
        self.preferences = loadedPreferences
        self.haptics.isEnabled = loadedPreferences.hapticsEnabled

        let loadedDevices = repository.loadSavedDevices()
        let visibleDevices = Self.applyingDemoPreference(
            to: loadedDevices,
            showDemo: loadedPreferences.showDemoDevice
        )
        self.savedDevices = visibleDevices

        if let lastId = repository.loadLastActiveDeviceId(),
           let lastDevice = visibleDevices.first(where: { $0.id == lastId }) {
            self.activeDevice = lastDevice
        } else {
            self.activeDevice = visibleDevices.first
        }
    }

    deinit {
        taskBox.cancelAll()
    }

    // MARK: - Connection Lifecycle

    public func connect(to device: TVDevice) {
        if activeDevice?.id == device.id, connectionState.isConnected, activeClient != nil {
            return
        }

        isUserInitiatedDisconnect = false
        reconnectAttempt = 0
        taskBox.cancel(key: "reconnect")
        startConnection(to: device, isReconnect: false)
    }

    public func disconnect() {
        isUserInitiatedDisconnect = true
        reconnectAttempt = 0
        sessionGeneration &+= 1

        taskBox.cancel(key: "reconnect")
        taskBox.cancel(key: "connect")
        taskBox.cancel(key: "events")

        let clientToDisconnect = activeClient
        activeClient = nil
        connectionState = .disconnected
        lastError = nil

        if let clientToDisconnect {
            Task {
                await clientToDisconnect.disconnect()
            }
        }
    }

    public func reconnectIfNeeded() {
        guard preferences.autoReconnect,
              !isUserInitiatedDisconnect,
              let device = activeDevice,
              !connectionState.isConnected,
              !connectionState.isBusy else {
            return
        }
        switch connectionState {
        case .awaitingPinCode, .awaitingTVApproval:
            return
        default:
            break
        }
        connect(to: device)
    }

    // MARK: - Remote Commands & Input

    public func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection = .short) {
        if direction != .pressUp {
            playHaptic(for: command)
        }

        if command == .wakeUp && !connectionState.isConnected {
            wakeActiveDevice()
            return
        }

        if command == .power && !connectionState.isConnected,
           let mac = activeDevice?.macAddress,
           !mac.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            wakeActiveDevice()
            return
        }

        guard let client = activeClient, connectionState.isConnected else {
            lastError = TVDeviceError.notConnected.localizedDescription
            haptics.warningNotification()
            return
        }

        let generation = sessionGeneration
        Task { [weak self] in
            do {
                try await client.sendCommand(command, direction: direction)
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    public func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        guard let client = activeClient, connectionState.isConnected else {
            lastError = TVDeviceError.notConnected.localizedDescription
            haptics.warningNotification()
            return
        }

        haptics.keyTap()
        let generation = sessionGeneration
        Task { [weak self] in
            do {
                try await client.sendText(text)
                guard let self, self.sessionGeneration == generation else { return }
                self.showCommandFeedback("Sent text")
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    public func deleteBackward() {
        guard let client = activeClient, connectionState.isConnected else {
            lastError = TVDeviceError.notConnected.localizedDescription
            haptics.warningNotification()
            return
        }

        haptics.keyTap()
        let generation = sessionGeneration
        Task { [weak self] in
            do {
                try await client.deleteBackward()
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    public func launchApp(_ app: TVAppShortcut) {
        guard let client = activeClient, connectionState.isConnected else {
            lastError = TVDeviceError.notConnected.localizedDescription
            haptics.warningNotification()
            return
        }

        haptics.confirmTap()
        let generation = sessionGeneration
        Task { [weak self] in
            do {
                try await client.launchApp(app)
                guard let self, self.sessionGeneration == generation else { return }
                self.showCommandFeedback("Opened \(app.name)")
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    public func movePointer(dx: Double, dy: Double) {
        guard let client = activeClient, connectionState.isConnected else {
            return
        }
        Task {
            try? await client.movePointer(dx: dx, dy: dy)
        }
    }

    public func clickPointer() {
        guard let client = activeClient, connectionState.isConnected else {
            lastError = TVDeviceError.notConnected.localizedDescription
            haptics.warningNotification()
            return
        }

        haptics.confirmTap()
        let generation = sessionGeneration
        Task { [weak self] in
            do {
                try await client.clickPointer()
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    // MARK: - Pairing Lifecycle

    public func startPairing(for device: TVDevice) {
        cleanupPairingClient()
        pairingGeneration &+= 1
        let generation = pairingGeneration

        if activeDevice?.id == device.id {
            sessionGeneration &+= 1
            taskBox.cancel(key: "reconnect")
            taskBox.cancel(key: "connect")
            taskBox.cancel(key: "events")
            let previousClient = activeClient
            activeClient = nil
            if let previousClient {
                Task { await previousClient.disconnect() }
            }
        }

        activeDevice = device
        repository.saveLastActiveDeviceId(device.id)
        pairingDevice = device
        pairingError = nil
        isSubmittingPairingCode = false
        isPairingSheetPresented = true
        connectionState = .awaitingPinCode
        lastError = nil

        let client = clientFactory.makeClient(for: device, clientName: preferences.clientDeviceName)
        pairingClient = client

        let eventTask = Task { [weak self] in
            for await event in client.events {
                guard let self, !Task.isCancelled, self.pairingGeneration == generation else {
                    break
                }
                self.handlePairingEvent(event, for: device)
            }
        }
        taskBox.set(eventTask, forKey: "pairingEvents")

        let startTask = Task { [weak self] in
            do {
                try await client.startPairing()
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.pairingGeneration == generation else { return }
                self.pairingError = error.localizedDescription
                self.isSubmittingPairingCode = false
                self.haptics.errorNotification()
            }
        }
        taskBox.set(startTask, forKey: "pairingStart")
    }

    public func submitPairingCode(_ code: String) {
        let normalized = TVInputValidator.normalizePairingCode(code)
        guard TVInputValidator.isValidPairingCode(normalized) else {
            pairingError = TVDeviceError.invalidPairingCode("Enter a valid 6-character hex pairing code.").localizedDescription
            haptics.errorNotification()
            return
        }

        guard let client = pairingClient ?? activeClient else {
            pairingError = "No active pairing session. Please start pairing again."
            haptics.errorNotification()
            return
        }

        let targetDevice = pairingDevice ?? activeDevice
        let generation = pairingGeneration
        isSubmittingPairingCode = true
        pairingError = nil

        let submitTask = Task { [weak self] in
            do {
                try await client.submitPairingCode(normalized)
                guard let self, self.pairingGeneration == generation else { return }
                if self.isPairingSheetPresented {
                    self.completePairingSuccess(for: targetDevice)
                }
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch {
                guard let self, self.pairingGeneration == generation else { return }
                self.isSubmittingPairingCode = false
                self.pairingError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
        taskBox.set(submitTask, forKey: "pairingSubmit")
    }

    public func cancelPairing() {
        cleanupPairingClient()
        isPairingSheetPresented = false
        isSubmittingPairingCode = false
        pairingError = nil
        pairingDevice = nil

        if connectionState == .awaitingPinCode || connectionState == .awaitingTVApproval {
            connectionState = .disconnected
        }
    }

    // MARK: - Wake-on-LAN

    public func wakeActiveDevice() {
        guard let device = activeDevice else {
            lastError = "No active TV selected."
            haptics.warningNotification()
            return
        }

        guard let rawMac = device.macAddress,
              !rawMac.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            lastError = "No MAC address saved for \(device.name). Add one in TV settings to use Wake-on-LAN."
            haptics.warningNotification()
            return
        }

        haptics.powerImpact()
        showCommandFeedback("Sending wake packet...")

        Task { [weak self] in
            do {
                guard let self else { return }
                try await self.wakeOnLAN.wake(macAddress: rawMac, hostHint: device.host)
                self.isPowerOn = true
                self.showCommandFeedback("Wake-on-LAN sent")
                self.haptics.successNotification()
            } catch {
                guard let self else { return }
                self.lastError = error.localizedDescription
                self.haptics.errorNotification()
            }
        }
    }

    // MARK: - Device & Preference Management

    public func saveDevice(_ device: TVDevice) {
        var updated = device
        if let mac = updated.macAddress, !mac.isEmpty {
            updated.macAddress = TVInputValidator.normalizeMacAddress(mac) ?? mac
        }

        repository.upsertDevice(updated)
        if activeDevice?.id == updated.id {
            activeDevice = updated
        }
        refreshSavedDevices()
    }

    public func removeDevice(id: String) {
        let wasActive = activeDevice?.id == id
        if wasActive {
            disconnect()
        }

        if id == TVDevice.demoDevice.id && preferences.showDemoDevice {
            var updatedPreferences = preferences
            updatedPreferences.showDemoDevice = false
            preferences = updatedPreferences
            repository.savePreferences(updatedPreferences)
        }

        repository.removeDevice(id: id)
        refreshSavedDevices()

        if wasActive {
            activeDevice = savedDevices.first
            repository.saveLastActiveDeviceId(activeDevice?.id)
        }
    }

    public func toggleFavorite(id: String) {
        guard var device = savedDevices.first(where: { $0.id == id }) else { return }
        device.isFavorite.toggle()
        haptics.keyTap()

        repository.upsertDevice(device)
        if activeDevice?.id == id {
            activeDevice = device
        }
        refreshSavedDevices()
    }

    public func updatePreferences(_ newPreferences: RemotePreferences) {
        let demoVisibilityChanged = preferences.showDemoDevice != newPreferences.showDemoDevice
        preferences = newPreferences
        haptics.isEnabled = newPreferences.hapticsEnabled
        repository.savePreferences(newPreferences)

        if demoVisibilityChanged {
            refreshSavedDevices()
            if !newPreferences.showDemoDevice && activeDevice?.id == TVDevice.demoDevice.id {
                disconnect()
                activeDevice = savedDevices.first
                repository.saveLastActiveDeviceId(activeDevice?.id)
            }
        }
    }

    public func resetPairing(for deviceId: String) {
        repository.deleteCredentials(for: deviceId)

        if var device = savedDevices.first(where: { $0.id == deviceId }) {
            device.isPaired = (device.platform == .demo)
            repository.upsertDevice(device)
            if activeDevice?.id == deviceId {
                activeDevice = device
                if connectionState.isConnected {
                    disconnect()
                }
            }
            refreshSavedDevices()
        }

        haptics.warningNotification()
        showCommandFeedback("Pairing reset")
    }

    public func completeOnboarding() {
        var updated = preferences
        updated.hasCompletedOnboarding = true
        updatePreferences(updated)
    }

    public func clearError() {
        lastError = nil
    }

    // MARK: - Internal Session Helpers

    private func startConnection(to device: TVDevice, isReconnect: Bool) {
        sessionGeneration &+= 1
        let generation = sessionGeneration

        taskBox.cancel(key: "connect")
        taskBox.cancel(key: "events")

        let previousClient = activeClient
        activeClient = nil
        if let previousClient {
            Task {
                await previousClient.disconnect()
            }
        }

        let isSwitchingDevice = activeDevice?.id != device.id
        activeDevice = device
        repository.saveLastActiveDeviceId(device.id)

        if isSwitchingDevice {
            volumeState = nil
            currentAppId = nil
            isPowerOn = true
            textFieldState = TVTextFieldState()
        }

        if isReconnect {
            connectionState = .reconnecting(attempt: reconnectAttempt)
        } else {
            connectionState = .connecting
            lastError = nil
        }

        let client = clientFactory.makeClient(for: device, clientName: preferences.clientDeviceName)
        activeClient = client

        let eventTask = Task { [weak self] in
            for await event in client.events {
                guard let self, !Task.isCancelled, self.sessionGeneration == generation else {
                    break
                }
                self.handleClientEvent(event, for: device, generation: generation)
            }
        }
        taskBox.set(eventTask, forKey: "events")

        let credentials = repository.loadCredentials(for: device.id)
        let connectTask = Task { [weak self] in
            do {
                try await client.connect(credentials: credentials)
            } catch is CancellationError {
                return
            } catch TVDeviceError.cancelled {
                return
            } catch TVDeviceError.pairingRequired {
                guard let self, self.sessionGeneration == generation else { return }
                self.handlePairingRequired(for: device)
            } catch {
                guard let self, self.sessionGeneration == generation else { return }
                self.handleConnectFailure(error, for: device, generation: generation)
            }
        }
        taskBox.set(connectTask, forKey: "connect")
    }

    private func handleClientEvent(_ event: TVClientEvent, for device: TVDevice, generation: UInt64) {
        switch event {
        case .stateChanged(let newState):
            let previousState = connectionState
            if case .connecting = newState, reconnectAttempt > 0 {
                // Keep surfacing the active reconnect attempt count while dialing.
            } else {
                connectionState = newState
            }

            switch newState {
            case .connected:
                let becameConnected = !previousState.isConnected
                reconnectAttempt = 0
                taskBox.cancel(key: "reconnect")
                lastError = nil
                markDeviceConnected(device)
                if becameConnected {
                    haptics.successNotification()
                }

            case .disconnected:
                if !isUserInitiatedDisconnect && previousState.isConnected {
                    scheduleReconnectIfEligible(for: activeDevice ?? device, generation: generation)
                }

            case .failed(let message):
                lastError = message.isEmpty ? "Connection failed." : message
                if !isUserInitiatedDisconnect && previousState.isConnected {
                    scheduleReconnectIfEligible(for: activeDevice ?? device, generation: generation)
                }

            case .awaitingPinCode:
                if device.capabilities.supportsPinPairing && !isPairingSheetPresented {
                    pairingDevice = device
                    isPairingSheetPresented = true
                }

            case .awaitingTVApproval, .discovering, .connecting, .reconnecting:
                break
            }

        case .tokenUpdated(let deviceId, let token):
            persistToken(token, for: deviceId)

        case .serverCertificatePinned(let deviceId, let sha256Fingerprint):
            persistPinnedCertificate(sha256Fingerprint, for: deviceId)

        case .volumeChanged(let state):
            volumeState = state

        case .powerChanged(let isOn):
            isPowerOn = isOn

        case .currentAppChanged(let packageOrId):
            currentAppId = packageOrId

        case .textFieldChanged(let state):
            textFieldState = state

        case .deviceInfoUpdated(let modelName, let macAddress, let osVersion):
            mergeDeviceInfo(deviceId: device.id, modelName: modelName, macAddress: macAddress, osVersion: osVersion)

        case .pairingSucceeded:
            completePairingSuccess(for: pairingDevice ?? device)

        case .pairingFailed(let message):
            isSubmittingPairingCode = false
            pairingError = message
            haptics.errorNotification()

        case .commandAcknowledged(let command):
            showCommandFeedback(Self.feedbackLabel(for: command))

        case .error(let message):
            lastError = message
            haptics.errorNotification()
        }
    }

    private func handlePairingEvent(_ event: TVClientEvent, for device: TVDevice) {
        switch event {
        case .stateChanged(let state):
            if activeDevice?.id == device.id {
                connectionState = state
            }
        case .tokenUpdated(let deviceId, let token):
            persistToken(token, for: deviceId)
        case .serverCertificatePinned(let deviceId, let sha256Fingerprint):
            persistPinnedCertificate(sha256Fingerprint, for: deviceId)
        case .deviceInfoUpdated(let modelName, let macAddress, let osVersion):
            mergeDeviceInfo(deviceId: device.id, modelName: modelName, macAddress: macAddress, osVersion: osVersion)
        case .pairingSucceeded:
            completePairingSuccess(for: device)
        case .pairingFailed(let message):
            isSubmittingPairingCode = false
            pairingError = message
            haptics.errorNotification()
        case .error(let message):
            isSubmittingPairingCode = false
            pairingError = message
            haptics.errorNotification()
        case .volumeChanged, .powerChanged, .currentAppChanged, .textFieldChanged, .commandAcknowledged:
            break
        }
    }

    private func handlePairingRequired(for device: TVDevice) {
        reconnectAttempt = 0
        taskBox.cancel(key: "reconnect")
        connectionState = .awaitingPinCode
        lastError = TVDeviceError.pairingRequired.localizedDescription
        haptics.warningNotification()

        if device.capabilities.supportsPinPairing {
            startPairing(for: device)
        }
    }

    private func handleConnectFailure(_ error: Error, for device: TVDevice, generation: UInt64) {
        let message = error.localizedDescription
        connectionState = .failed(message)
        lastError = message

        if let deviceError = error as? TVDeviceError, deviceError == .unauthorized {
            haptics.errorNotification()
            return
        }

        let willReconnect = preferences.autoReconnect
            && !isUserInitiatedDisconnect
            && reconnectAttempt < maxReconnectAttempts
        if !willReconnect {
            haptics.errorNotification()
        }
        scheduleReconnectIfEligible(for: device, generation: generation)
    }

    private func scheduleReconnectIfEligible(for device: TVDevice, generation: UInt64) {
        guard preferences.autoReconnect,
              !isUserInitiatedDisconnect,
              reconnectAttempt < maxReconnectAttempts else {
            return
        }

        reconnectAttempt += 1
        let attempt = reconnectAttempt
        let delayIndex = min(attempt - 1, reconnectDelaysNanoseconds.count - 1)
        let delay = reconnectDelaysNanoseconds[delayIndex]
        connectionState = .reconnecting(attempt: attempt)

        let task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }

            guard let self,
                  !Task.isCancelled,
                  self.sessionGeneration == generation,
                  !self.isUserInitiatedDisconnect,
                  self.preferences.autoReconnect else {
                return
            }
            self.startConnection(to: device, isReconnect: true)
        }
        taskBox.set(task, forKey: "reconnect")
    }

    private func completePairingSuccess(for device: TVDevice?) {
        guard isPairingSheetPresented || isSubmittingPairingCode || pairingClient != nil else {
            return
        }

        isSubmittingPairingCode = false
        pairingError = nil
        isPairingSheetPresented = false
        let pairedDevice = device ?? pairingDevice ?? activeDevice
        pairingDevice = nil
        cleanupPairingClient()
        haptics.successNotification()

        guard var target = pairedDevice else { return }
        target.isPaired = true
        var creds = repository.loadCredentials(for: target.id) ?? TVCredentials()
        creds.pairedAt = Date()
        repository.saveCredentials(creds, for: target.id)
        repository.upsertDevice(target)
        activeDevice = target
        refreshSavedDevices()

        connect(to: target)
    }

    private func cleanupPairingClient() {
        pairingGeneration &+= 1
        taskBox.cancel(key: "pairingStart")
        taskBox.cancel(key: "pairingSubmit")
        taskBox.cancel(key: "pairingEvents")

        let client = pairingClient
        pairingClient = nil
        if let client {
            Task {
                await client.cancelPairing()
            }
        }
    }

    private func persistToken(_ token: String, for deviceId: String) {
        var credentials = repository.loadCredentials(for: deviceId) ?? TVCredentials()
        credentials.samsungToken = token
        if credentials.pairedAt == nil {
            credentials.pairedAt = Date()
        }
        repository.saveCredentials(credentials, for: deviceId)

        if var device = savedDevices.first(where: { $0.id == deviceId }) ?? (activeDevice?.id == deviceId ? activeDevice : nil),
           !device.isPaired {
            device.isPaired = true
            repository.upsertDevice(device)
            if activeDevice?.id == deviceId {
                activeDevice = device
            }
            refreshSavedDevices()
        }
    }

    private func persistPinnedCertificate(_ sha256Fingerprint: String, for deviceId: String) {
        var credentials = repository.loadCredentials(for: deviceId) ?? TVCredentials()
        credentials.pinnedCertSHA256 = sha256Fingerprint
        if credentials.pairedAt == nil {
            credentials.pairedAt = Date()
        }
        repository.saveCredentials(credentials, for: deviceId)
    }

    private func markDeviceConnected(_ device: TVDevice) {
        var updated = savedDevices.first(where: { $0.id == device.id }) ?? device
        updated.lastConnectedAt = Date()
        updated.isPaired = true
        repository.upsertDevice(updated)
        repository.saveLastActiveDeviceId(updated.id)
        activeDevice = updated
        refreshSavedDevices()
    }

    private func mergeDeviceInfo(deviceId: String, modelName: String?, macAddress: String?, osVersion: String?) {
        guard var device = savedDevices.first(where: { $0.id == deviceId }) ?? (activeDevice?.id == deviceId ? activeDevice : nil) else {
            return
        }

        var changed = false
        if let modelName, !modelName.isEmpty, device.modelName != modelName {
            device.modelName = modelName
            changed = true
        }
        if let macAddress, !macAddress.isEmpty {
            let normalized = TVInputValidator.normalizeMacAddress(macAddress) ?? macAddress
            if device.macAddress != normalized {
                device.macAddress = normalized
                changed = true
            }
        }
        if let osVersion, !osVersion.isEmpty, device.osVersion != osVersion {
            device.osVersion = osVersion
            changed = true
        }

        if changed {
            repository.upsertDevice(device)
            if activeDevice?.id == deviceId {
                activeDevice = device
            }
            refreshSavedDevices()
        }
    }

    private func refreshSavedDevices() {
        savedDevices = Self.applyingDemoPreference(
            to: repository.loadSavedDevices(),
            showDemo: preferences.showDemoDevice
        )
    }

    private func playHaptic(for command: TVRemoteCommand) {
        switch command {
        case .power, .powerOff, .wakeUp:
            haptics.powerImpact()
        case .ok:
            haptics.confirmTap()
        case .up, .down, .left, .right, .volumeUp, .volumeDown, .channelUp, .channelDown:
            haptics.navigationTick()
        default:
            haptics.keyTap()
        }
    }

    private func showCommandFeedback(_ message: String) {
        lastCommandFeedback = message
        let task = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_400_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            if self.lastCommandFeedback == message {
                self.lastCommandFeedback = nil
            }
        }
        taskBox.set(task, forKey: "feedback")
    }

    private static func applyingDemoPreference(to devices: [TVDevice], showDemo: Bool) -> [TVDevice] {
        var result = devices
        if showDemo {
            if !result.contains(where: { $0.id == TVDevice.demoDevice.id }) {
                result.append(.demoDevice)
            }
        } else {
            result.removeAll { $0.id == TVDevice.demoDevice.id }
        }
        return DeviceRepository.deduplicatedAndSorted(result)
    }

    private static func feedbackLabel(for command: TVRemoteCommand) -> String {
        switch command {
        case .power: return "Power"
        case .powerOff: return "Power Off"
        case .wakeUp: return "Wake Up"
        case .source: return "Source"
        case .hdmi1: return "HDMI 1"
        case .hdmi2: return "HDMI 2"
        case .hdmi3: return "HDMI 3"
        case .hdmi4: return "HDMI 4"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .ok: return "OK"
        case .back: return "Back"
        case .home: return "Home"
        case .menu: return "Menu"
        case .settings: return "Settings"
        case .info: return "Info"
        case .guide: return "Guide"
        case .exit: return "Exit"
        case .voiceSearch: return "Voice Search"
        case .appSwitch: return "Apps"
        case .volumeUp: return "Volume +"
        case .volumeDown: return "Volume -"
        case .mute: return "Mute"
        case .channelUp: return "Channel +"
        case .channelDown: return "Channel -"
        case .previousChannel: return "Prev Ch"
        case .channelList: return "Channels"
        case .play: return "Play"
        case .pause: return "Pause"
        case .playPause: return "Play/Pause"
        case .stop: return "Stop"
        case .rewind: return "Rewind"
        case .fastForward: return "Forward"
        case .previousTrack: return "Previous"
        case .nextTrack: return "Next"
        case .captions: return "Captions"
        case .audioTrack: return "Audio"
        case .digit0: return "0"
        case .digit1: return "1"
        case .digit2: return "2"
        case .digit3: return "3"
        case .digit4: return "4"
        case .digit5: return "5"
        case .digit6: return "6"
        case .digit7: return "7"
        case .digit8: return "8"
        case .digit9: return "9"
        case .red: return "Red"
        case .green: return "Green"
        case .yellow: return "Yellow"
        case .blue: return "Blue"
        case .tools: return "Tools"
        case .pictureSize: return "Picture"
        case .ambient: return "Ambient"
        case .search: return "Search"
        case .backspace: return "Backspace"
        case .enterTextConfirm: return "Enter"
        }
    }
}
