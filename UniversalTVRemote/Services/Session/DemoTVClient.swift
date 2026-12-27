import Foundation

/// Virtual television client allowing full exploration of controls, volume, apps,
/// keyboard input, and pointer gestures without a physical TV on Wi-Fi.
public final class DemoTVClient: TVProtocolClient, @unchecked Sendable {
    public let device: TVDevice
    public let events: AsyncStream<TVClientEvent>

    private static let homeAppId = "com.universaltv.demo.home"
    private static let connectDelayNanoseconds: UInt64 = 350_000_000

    private let lock = NSLock()
    private let continuation: AsyncStream<TVClientEvent>.Continuation?

    private var isConnected: Bool = false
    private var isPowerOn: Bool = true
    private var volumeState: TVVolumeState = TVVolumeState(level: 28, maxLevel: 100, isMuted: false)
    private var currentAppId: String = DemoTVClient.homeAppId
    private var textFieldState: TVTextFieldState = TVTextFieldState(
        isFocused: false,
        currentValue: "",
        label: "Search Demo TV",
        imeCounter: 0,
        fieldCounter: 0
    )
    private var currentChannel: Int = 101
    private var previousChannel: Int = 100
    private var pointerX: Double = 0.5
    private var pointerY: Double = 0.5

    public init(device: TVDevice = .demoDevice) {
        self.device = device

        var capturedContinuation: AsyncStream<TVClientEvent>.Continuation?
        self.events = AsyncStream { continuation in
            capturedContinuation = continuation
        }
        self.continuation = capturedContinuation
    }

    deinit {
        continuation?.finish()
    }

    public func connect(credentials: TVCredentials?) async throws {
        emit(.stateChanged(.connecting))

        do {
            try await Task.sleep(nanoseconds: Self.connectDelayNanoseconds)
        } catch {
            emit(.stateChanged(.disconnected))
            throw TVDeviceError.cancelled
        }

        if Task.isCancelled {
            emit(.stateChanged(.disconnected))
            throw TVDeviceError.cancelled
        }

        let initialPower: Bool
        let initialVolume: TVVolumeState
        let initialApp: String
        let initialTextField: TVTextFieldState

        lock.lock()
        isConnected = true
        isPowerOn = true
        volumeState = TVVolumeState(level: 28, maxLevel: 100, isMuted: false)
        currentAppId = Self.homeAppId
        textFieldState = TVTextFieldState(
            isFocused: false,
            currentValue: "",
            label: "Search Demo TV",
            imeCounter: 0,
            fieldCounter: 0
        )
        initialPower = isPowerOn
        initialVolume = volumeState
        initialApp = currentAppId
        initialTextField = textFieldState
        lock.unlock()

        emit(.stateChanged(.connected))
        emit(.powerChanged(isOn: initialPower))
        emit(.volumeChanged(initialVolume))
        emit(.currentAppChanged(packageOrId: initialApp))
        emit(.textFieldChanged(initialTextField))
    }

    public func disconnect() async {
        lock.lock()
        isConnected = false
        lock.unlock()

        emit(.stateChanged(.disconnected))
    }

    public func startPairing() async throws {
        emit(.stateChanged(.awaitingPinCode))
    }

    public func submitPairingCode(_ code: String) async throws {
        let normalized = TVInputValidator.normalizePairingCode(code)
        guard TVInputValidator.isValidPairingCode(normalized) else {
            let error = TVDeviceError.invalidPairingCode("Enter any 6-character hex code (e.g. A1B2C3) for Demo TV.")
            emit(.pairingFailed(error.localizedDescription))
            throw error
        }

        emit(.pairingSucceeded)
        let currentlyConnected = withLock { isConnected }
        if currentlyConnected {
            emit(.stateChanged(.connected))
        }
    }

    public func cancelPairing() async {
        let currentlyConnected = withLock { isConnected }
        emit(.stateChanged(currentlyConnected ? .connected : .disconnected))
    }

    public func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection) async throws {
        var eventsToEmit: [TVClientEvent] = []

        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }

        if direction != .pressUp {
            switch command {
            case .power:
                isPowerOn.toggle()
                eventsToEmit.append(.powerChanged(isOn: isPowerOn))

            case .powerOff:
                isPowerOn = false
                eventsToEmit.append(.powerChanged(isOn: false))

            case .wakeUp:
                isPowerOn = true
                eventsToEmit.append(.powerChanged(isOn: true))

            case .volumeUp:
                volumeState.level = min(volumeState.maxLevel, volumeState.level + 1)
                if volumeState.isMuted {
                    volumeState.isMuted = false
                }
                eventsToEmit.append(.volumeChanged(volumeState))

            case .volumeDown:
                volumeState.level = max(0, volumeState.level - 1)
                eventsToEmit.append(.volumeChanged(volumeState))

            case .mute:
                volumeState.isMuted.toggle()
                eventsToEmit.append(.volumeChanged(volumeState))

            case .channelUp:
                previousChannel = currentChannel
                currentChannel = min(999, currentChannel + 1)

            case .channelDown:
                previousChannel = currentChannel
                currentChannel = max(1, currentChannel - 1)

            case .previousChannel:
                let swap = currentChannel
                currentChannel = previousChannel
                previousChannel = swap

            case .home:
                currentAppId = Self.homeAppId
                eventsToEmit.append(.currentAppChanged(packageOrId: currentAppId))

            case .search, .voiceSearch:
                textFieldState.isFocused = true
                textFieldState.label = "Search Demo TV"
                textFieldState.imeCounter += 1
                eventsToEmit.append(.textFieldChanged(textFieldState))

            case .backspace:
                if !textFieldState.currentValue.isEmpty {
                    textFieldState.currentValue.removeLast()
                    textFieldState.fieldCounter += 1
                    eventsToEmit.append(.textFieldChanged(textFieldState))
                }

            case .enterTextConfirm:
                textFieldState.isFocused = false
                textFieldState.imeCounter += 1
                eventsToEmit.append(.textFieldChanged(textFieldState))

            case .back, .exit:
                if textFieldState.isFocused {
                    textFieldState.isFocused = false
                    textFieldState.imeCounter += 1
                    eventsToEmit.append(.textFieldChanged(textFieldState))
                }

            case .source, .hdmi1, .hdmi2, .hdmi3, .hdmi4,
                 .up, .down, .left, .right, .ok, .menu, .settings, .info, .guide, .appSwitch,
                 .channelList,
                 .play, .pause, .playPause, .stop, .rewind, .fastForward, .previousTrack, .nextTrack, .captions, .audioTrack,
                 .digit0, .digit1, .digit2, .digit3, .digit4, .digit5, .digit6, .digit7, .digit8, .digit9,
                 .red, .green, .yellow, .blue,
                 .tools, .pictureSize, .ambient:
                break
            }
        }
        lock.unlock()

        for event in eventsToEmit {
            emit(event)
        }
        emit(.commandAcknowledged(command))
    }

    public func sendText(_ text: String) async throws {
        let updatedState: TVTextFieldState
        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        textFieldState.isFocused = true
        textFieldState.currentValue.append(text)
        textFieldState.imeCounter += 1
        textFieldState.fieldCounter += 1
        updatedState = textFieldState
        lock.unlock()

        emit(.textFieldChanged(updatedState))
    }

    public func deleteBackward() async throws {
        let updatedState: TVTextFieldState
        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        if !textFieldState.currentValue.isEmpty {
            textFieldState.currentValue.removeLast()
            textFieldState.fieldCounter += 1
        }
        updatedState = textFieldState
        lock.unlock()

        emit(.textFieldChanged(updatedState))
        emit(.commandAcknowledged(.backspace))
    }

    public func launchApp(_ app: TVAppShortcut) async throws {
        let launchedAppId: String
        let turnedOnPower: Bool

        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        if !isPowerOn {
            isPowerOn = true
            turnedOnPower = true
        } else {
            turnedOnPower = false
        }
        launchedAppId = app.androidPackage ?? app.samsungAppId ?? app.id
        currentAppId = launchedAppId
        lock.unlock()

        if turnedOnPower {
            emit(.powerChanged(isOn: true))
        }
        emit(.currentAppChanged(packageOrId: launchedAppId))
    }

    public func movePointer(dx: Double, dy: Double) async throws {
        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        pointerX = min(1.0, max(0.0, pointerX + dx * 0.002))
        pointerY = min(1.0, max(0.0, pointerY + dy * 0.002))
        lock.unlock()
    }

    public func clickPointer() async throws {
        lock.lock()
        guard isConnected else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        lock.unlock()

        emit(.commandAcknowledged(.ok))
    }

    // MARK: - Helpers

    private func emit(_ event: TVClientEvent) {
        continuation?.yield(event)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
