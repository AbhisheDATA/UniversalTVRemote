import Foundation

/// Samsung Tizen Smart View WebSocket client supporting `wss://:8002` (2018+)
/// with automatic fallback to `ws://:8001` (2016–2017) when port 8002 is unavailable.
public final class SamsungWebSocketClient: TVProtocolClient, @unchecked Sendable {
    public let device: TVDevice
    public let events: AsyncStream<TVClientEvent>

    private let clientName: String
    private let wakeOnLAN: WakeOnLANProviding?
    private let baseSessionConfiguration: URLSessionConfiguration

    private let eventContinuation: AsyncStream<TVClientEvent>.Continuation?
    private let lock = NSLock()

    private var currentToken: String?
    private var pinnedFingerprint: String?
    private var activeSecure: Bool
    private var activePort: Int

    private var isConnected = false
    private var isDisconnecting = false
    private var didOpenSocket = false
    private var didReceiveChannelConnect = false
    private var didReceiveUnauthorized = false
    private var lastCertMismatchError: TVDeviceError?
    private var connectGeneration: UInt64 = 0

    private var session: URLSession?
    private var sessionDelegate: SessionDelegate?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var connectContinuation: CheckedContinuation<Void, Error>?

    private static let socketOpenTimeoutNanoseconds: UInt64 = 8_000_000_000
    private static let tvApprovalTimeoutNanoseconds: UInt64 = 35_000_000_000
    private static let pingIntervalNanoseconds: UInt64 = 25_000_000_000

    public init(
        device: TVDevice,
        clientName: String,
        wakeOnLAN: WakeOnLANProviding? = nil,
        urlSessionConfiguration: URLSessionConfiguration = .default
    ) {
        self.device = device
        self.clientName = clientName
        self.wakeOnLAN = wakeOnLAN
        self.baseSessionConfiguration = (urlSessionConfiguration.copy() as? URLSessionConfiguration) ?? .default
        self.activeSecure = device.useSecureTransport || device.port == 8002
        self.activePort = device.port > 0 ? device.port : (device.useSecureTransport ? 8002 : 8001)

        var capturedContinuation: AsyncStream<TVClientEvent>.Continuation?
        self.events = AsyncStream<TVClientEvent>(bufferingPolicy: .bufferingNewest(64)) { continuation in
            capturedContinuation = continuation
        }
        self.eventContinuation = capturedContinuation
    }

    deinit {
        let resources = withLock { () -> (
            receive: Task<Void, Never>?,
            ping: Task<Void, Never>?,
            timeout: Task<Void, Never>?,
            ws: URLSessionWebSocketTask?,
            session: URLSession?,
            pending: CheckedContinuation<Void, Error>?
        ) in
            connectGeneration &+= 1
            let pending = connectContinuation
            connectContinuation = nil
            let result = (receiveTask, pingTask, timeoutTask, webSocketTask, session, pending)
            receiveTask = nil
            pingTask = nil
            timeoutTask = nil
            webSocketTask = nil
            session = nil
            sessionDelegate = nil
            return result
        }
        resources.receive?.cancel()
        resources.ping?.cancel()
        resources.timeout?.cancel()
        resources.ws?.cancel(with: .normalClosure, reason: nil)
        resources.session?.invalidateAndCancel()
        resources.pending?.resume(throwing: TVDeviceError.cancelled)
        eventContinuation?.finish()
    }

    // MARK: - TVProtocolClient

    public func connect(credentials: TVCredentials?) async throws {
        await teardownInternal(emitDisconnected: false)

        let startSecure = device.useSecureTransport || device.port == 8002
        let startPort = device.port > 0 ? device.port : (startSecure ? 8002 : 8001)
        let startToken = credentials?.samsungToken

        withLock {
            self.currentToken = startToken
            if let suppliedFingerprint = credentials?.pinnedCertSHA256, !suppliedFingerprint.isEmpty {
                self.pinnedFingerprint = suppliedFingerprint
            }
            self.isDisconnecting = false
            self.activeSecure = startSecure
            self.activePort = startPort
        }

        emit(.stateChanged(.connecting))

        do {
            try await connectAttempt(secure: startSecure, port: startPort, token: startToken)
        } catch {
            guard shouldFallbackToInsecure(attemptedSecure: startSecure, error: error) else {
                if let tvError = error as? TVDeviceError {
                    if case .cancelled = tvError {
                        throw tvError
                    }
                    emit(.stateChanged(.failed(tvError.errorDescription ?? "Connection failed")))
                    throw tvError
                }
                let wrapped = TVDeviceError.connectionFailed(error.localizedDescription)
                emit(.stateChanged(.failed(wrapped.errorDescription ?? "Connection failed")))
                throw wrapped
            }

            // Older 2016–2017 Samsung Tizen TVs do not serve wss://:8002 and use plaintext ws://:8001 without tokens.
            await teardownInternal(emitDisconnected: false)
            withLock {
                self.isDisconnecting = false
                self.activeSecure = false
                self.activePort = 8001
            }
            emit(.stateChanged(.connecting))

            do {
                try await connectAttempt(secure: false, port: 8001, token: nil)
            } catch {
                let tvError = (error as? TVDeviceError) ?? TVDeviceError.connectionFailed(error.localizedDescription)
                if case .cancelled = tvError {
                    throw tvError
                }
                emit(.stateChanged(.failed(tvError.errorDescription ?? "Connection failed")))
                throw tvError
            }
        }
    }

    public func disconnect() async {
        await teardownInternal(emitDisconnected: true)
    }

    public func startPairing() async throws {
        let alreadyConnected = withLock { isConnected }
        if alreadyConnected {
            emit(.pairingSucceeded)
            return
        }

        let freshCredentials = withLock {
            TVCredentials(samsungToken: nil, pinnedCertSHA256: pinnedFingerprint)
        }
        do {
            try await connect(credentials: freshCredentials)
            emit(.pairingSucceeded)
        } catch {
            let description = (error as? TVDeviceError)?.errorDescription ?? error.localizedDescription
            emit(.pairingFailed(description))
            throw error
        }
    }

    public func submitPairingCode(_ code: String) async throws {
        throw TVDeviceError.protocolError(
            "Samsung TVs use an on-screen Allow prompt instead of a pairing PIN."
        )
    }

    public func cancelPairing() async {
        await disconnect()
    }

    public func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection) async throws {
        if command == .wakeUp {
            try await sendWakeOnLAN(for: command)
            return
        }

        if command == .power, direction == .short, !withLock({ isConnected }) {
            if let mac = device.macAddress, !mac.isEmpty, wakeOnLAN != nil {
                try await sendWakeOnLAN(for: command)
                return
            }
            throw TVDeviceError.notConnected
        }

        guard let keyCode = SamsungKeyMap.keyCode(for: command) else {
            throw TVDeviceError.unsupportedCommand(command)
        }

        let task = try requireConnectedWebSocket()
        let cmdName = SamsungKeyMap.samsungCommandName(for: direction)
        let payload = try SamsungKeyMap.keyPayload(keyCode: keyCode, cmd: cmdName)
        try await sendWebSocketString(payload, on: task)
        emit(.commandAcknowledged(command))
    }

    public func sendText(_ text: String) async throws {
        guard !text.isEmpty else { return }
        let task = try requireConnectedWebSocket()
        let payload = try SamsungKeyMap.textPayload(text)
        try await sendWebSocketString(payload, on: task)
    }

    public func deleteBackward() async throws {
        try await sendCommand(.backspace, direction: .short)
    }

    public func launchApp(_ app: TVAppShortcut) async throws {
        guard let appId = app.samsungAppId?.trimmingCharacters(in: .whitespacesAndNewlines), !appId.isEmpty else {
            throw TVDeviceError.protocolError("No Samsung app ID configured for \(app.name).")
        }

        // First try the local REST launcher (`POST http://<host>:8001/api/v2/applications/<appId>`).
        let restSucceeded = await attemptRESTAppLaunch(appId: appId)
        if restSucceeded {
            emit(.currentAppChanged(packageOrId: appId))
            return
        }

        // Fall back to the WebSocket `ed.apps.launch` emit channel when REST is unavailable or rejected.
        guard let task = withLock({ isConnected ? webSocketTask : nil }) else {
            throw TVDeviceError.connectionFailed("Failed to launch \(app.name) via Samsung REST API and WebSocket is not connected.")
        }
        let payload = try SamsungKeyMap.launchAppPayload(appId: appId)
        try await sendWebSocketString(payload, on: task)
        emit(.currentAppChanged(packageOrId: appId))
    }

    public func movePointer(dx: Double, dy: Double) async throws {
        throw TVDeviceError.protocolError("Touchpad pointer is not supported on Samsung Tizen TVs.")
    }

    public func clickPointer() async throws {
        throw TVDeviceError.protocolError("Touchpad pointer is not supported on Samsung Tizen TVs.")
    }

    // MARK: - Connection Internals

    private func connectAttempt(secure: Bool, port: Int, token: String?) async throws {
        let url = try SamsungKeyMap.buildWebSocketURL(
            host: device.host,
            port: port,
            secure: secure,
            appName: clientName,
            token: token
        )

        let generation = withLock { () -> UInt64 in
            connectGeneration &+= 1
            isConnected = false
            didOpenSocket = false
            didReceiveChannelConnect = false
            didReceiveUnauthorized = false
            lastCertMismatchError = nil
            return connectGeneration
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let config = (baseSessionConfiguration.copy() as? URLSessionConfiguration) ?? .default
                config.timeoutIntervalForRequest = 10
                config.timeoutIntervalForResource = 60

                let knownFingerprint = withLock { pinnedFingerprint }

                #if canImport(Security) && canImport(CryptoKit)
                let trustDelegate: SamsungTrustDelegate? = secure
                    ? SamsungTrustDelegate(
                        pinnedFingerprint: knownFingerprint,
                        expectedHost: device.host,
                        onNewFingerprint: { [weak self] fingerprint in
                            self?.handleNewFingerprint(fingerprint, generation: generation)
                        },
                        onFingerprintMismatch: { [weak self] expected, actual in
                            self?.handleFingerprintMismatch(expected: expected, actual: actual, generation: generation)
                        }
                    )
                    : nil
                #else
                let trustDelegate: AnyObject? = nil
                #endif

                let delegate = SessionDelegate(
                    trustDelegate: trustDelegate,
                    onOpen: { [weak self] in
                        self?.handleWebSocketOpen(generation: generation)
                    },
                    onClose: { [weak self] closeCode, reason in
                        self?.handleWebSocketClose(closeCode: closeCode, reason: reason, generation: generation)
                    },
                    onComplete: { [weak self] error in
                        self?.handleSessionTaskComplete(error: error, generation: generation)
                    }
                )

                let urlSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                let wsTask = urlSession.webSocketTask(with: url)

                let shouldAbort = withLock { () -> Bool in
                    if Task.isCancelled || connectGeneration != generation || isDisconnecting {
                        return true
                    }
                    self.session = urlSession
                    self.sessionDelegate = delegate
                    self.webSocketTask = wsTask
                    self.connectContinuation = continuation
                    return false
                }

                if shouldAbort {
                    urlSession.invalidateAndCancel()
                    continuation.resume(throwing: TVDeviceError.cancelled)
                    return
                }

                startTimeoutTimer(
                    nanoseconds: Self.socketOpenTimeoutNanoseconds,
                    timeoutError: .timeout,
                    generation: generation
                )

                wsTask.resume()

                let loopTask = Task { [weak self] in
                    guard let self else { return }
                    await self.receiveLoop(task: wsTask, generation: generation)
                }
                withLock {
                    if connectGeneration == generation {
                        receiveTask = loopTask
                    } else {
                        loopTask.cancel()
                    }
                }
            }
        } onCancel: { [weak self] in
            self?.cancelConnectAttempt(generation: generation)
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled {
            let stillCurrent = withLock { connectGeneration == generation }
            guard stillCurrent else { return }

            do {
                let message = try await task.receive()
                guard withLock({ connectGeneration == generation }) else { return }

                let text: String?
                switch message {
                case .string(let value):
                    text = value
                case .data(let data):
                    text = String(data: data, encoding: .utf8)
                @unknown default:
                    text = nil
                }

                if let text {
                    handleServerMessage(text, task: task, generation: generation)
                }
            } catch {
                guard withLock({ connectGeneration == generation && !isDisconnecting }) else { return }
                handleTransportFailure(error: error, generation: generation)
                return
            }
        }
    }

    private func handleServerMessage(_ jsonString: String, task: URLSessionWebSocketTask, generation: UInt64) {
        let event = SamsungDeviceInfoParser.parseServerEvent(jsonString: jsonString)

        switch event {
        case .connected(let token, _):
            let shouldProceed = withLock { () -> Bool in
                guard connectGeneration == generation else { return false }
                didReceiveChannelConnect = true
                isConnected = true
                if let token, !token.isEmpty {
                    currentToken = token
                }
                return true
            }
            guard shouldProceed else { return }

            cancelTimeoutTimer(generation: generation)
            if let token, !token.isEmpty {
                emit(.tokenUpdated(deviceId: device.id, token: token))
            }
            startPingLoop(task: task, generation: generation)
            emit(.stateChanged(.connected))
            resolvePendingConnect(generation: generation, result: .success(()))

        case .unauthorized(let message):
            let error = TVDeviceError.unauthorized
            withLock {
                if connectGeneration == generation {
                    didReceiveUnauthorized = true
                    isConnected = false
                }
            }
            cancelTimersAndPing(generation: generation)
            let detail = message.flatMap { $0.isEmpty ? nil : $0 } ?? error.errorDescription ?? "Access denied by TV."
            emit(.error(detail))
            resolvePendingConnect(generation: generation, result: .failure(error))
            disconnectSocketOnly(generation: generation)

        case .timedOut(let message):
            let error = TVDeviceError.timeout
            cancelTimersAndPing(generation: generation)
            let detail = message.flatMap { $0.isEmpty ? nil : $0 } ?? error.errorDescription ?? "Approval timed out."
            emit(.error(detail))
            resolvePendingConnect(generation: generation, result: .failure(error))
            disconnectSocketOnly(generation: generation)

        case .error(let message):
            emit(.error(message))

        case .channelEvent, .unknown:
            break
        }
    }

    private func handleWebSocketOpen(generation: UInt64) {
        let shouldEmitApproval = withLock { () -> Bool in
            guard connectGeneration == generation, !isDisconnecting else { return false }
            didOpenSocket = true
            return !didReceiveChannelConnect && !isConnected
        }
        guard shouldEmitApproval else { return }

        startTimeoutTimer(
            nanoseconds: Self.tvApprovalTimeoutNanoseconds,
            timeoutError: .timeout,
            generation: generation
        )
        emit(.stateChanged(.awaitingTVApproval))
    }

    private func handleWebSocketClose(closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?, generation: UInt64) {
        let reasonText = reason
            .flatMap { String(data: $0, encoding: .utf8) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let state = withLock { () -> (isCurrent: Bool, wasConnected: Bool, disconnecting: Bool, certError: TVDeviceError?) in
            guard connectGeneration == generation else { return (false, false, false, nil) }
            let wasConnected = isConnected
            isConnected = false
            return (true, wasConnected, isDisconnecting, lastCertMismatchError)
        }
        guard state.isCurrent, !state.disconnecting else { return }

        cancelTimersAndPing(generation: generation)

        if state.wasConnected {
            emit(.stateChanged(.disconnected))
            return
        }

        let failure = state.certError
            ?? TVDeviceError.connectionFailed(reasonText ?? "WebSocket closed (code \(closeCode.rawValue)).")
        resolvePendingConnect(generation: generation, result: .failure(failure))
    }

    private func handleSessionTaskComplete(error: Error?, generation: UInt64) {
        guard let error else { return }
        handleTransportFailure(error: error, generation: generation)
    }

    private func handleTransportFailure(error: Error, generation: UInt64) {
        let snapshot = withLock { () -> (
            isCurrent: Bool,
            wasConnected: Bool,
            disconnecting: Bool,
            certError: TVDeviceError?,
            hasPending: Bool
        ) in
            guard connectGeneration == generation else {
                return (false, false, false, nil, false)
            }
            let wasConnected = isConnected
            let hasPending = connectContinuation != nil
            isConnected = false
            return (true, wasConnected, isDisconnecting, lastCertMismatchError, hasPending)
        }

        guard snapshot.isCurrent, !snapshot.disconnecting else { return }
        cancelTimersAndPing(generation: generation)

        if let certError = snapshot.certError {
            if snapshot.hasPending {
                resolvePendingConnect(generation: generation, result: .failure(certError))
            } else if snapshot.wasConnected {
                let message = certError.errorDescription ?? "Certificate mismatch."
                emit(.error(message))
                emit(.stateChanged(.failed(message)))
            }
            return
        }

        if snapshot.hasPending {
            let mapped = TVDeviceError.connectionFailed(error.localizedDescription)
            resolvePendingConnect(generation: generation, result: .failure(mapped))
            return
        }

        if snapshot.wasConnected {
            emit(.error(error.localizedDescription))
            emit(.stateChanged(.disconnected))
        }
    }

    private func handleNewFingerprint(_ fingerprint: String, generation: UInt64) {
        let shouldEmit = withLock { () -> Bool in
            guard connectGeneration == generation else { return false }
            pinnedFingerprint = fingerprint
            return true
        }
        guard shouldEmit else { return }
        emit(.serverCertificatePinned(deviceId: device.id, sha256Fingerprint: fingerprint))
    }

    private func handleFingerprintMismatch(expected: String, actual: String, generation: UInt64) {
        let error = TVDeviceError.certificateError(
            "Samsung TV certificate changed (expected \(expected.prefix(12))..., got \(actual.prefix(12))...). Remove and re-pair the TV if it was factory reset."
        )
        let shouldEmit = withLock { () -> Bool in
            guard connectGeneration == generation else { return false }
            lastCertMismatchError = error
            return true
        }
        guard shouldEmit else { return }
        emit(.error(error.errorDescription ?? "Certificate fingerprint mismatch."))
    }

    private func shouldFallbackToInsecure(attemptedSecure: Bool, error: Error) -> Bool {
        guard attemptedSecure, !Task.isCancelled else { return false }
        let snapshot = withLock {
            (
                didOpen: didOpenSocket,
                certMismatch: lastCertMismatchError != nil,
                gotConnect: didReceiveChannelConnect,
                unauthorized: didReceiveUnauthorized,
                disconnecting: isDisconnecting
            )
        }
        guard !snapshot.didOpen,
              !snapshot.certMismatch,
              !snapshot.gotConnect,
              !snapshot.unauthorized,
              !snapshot.disconnecting else {
            return false
        }
        if let tvError = error as? TVDeviceError {
            switch tvError {
            case .unauthorized, .certificateError, .cancelled, .invalidHost:
                return false
            case .connectionFailed, .timeout, .protocolError, .notConnected:
                return true
            default:
                return false
            }
        }
        return true
    }

    // MARK: - Timers & Keep-Alive

    private func startTimeoutTimer(nanoseconds: UInt64, timeoutError: TVDeviceError, generation: UInt64) {
        let newTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard let self else { return }
            let timedOut = self.withLock {
                self.connectGeneration == generation && !self.didReceiveChannelConnect && !self.isDisconnecting
            }
            guard timedOut else { return }
            self.resolvePendingConnect(generation: generation, result: .failure(timeoutError))
            self.disconnectSocketOnly(generation: generation)
        }

        let oldTask = withLock { () -> Task<Void, Never>? in
            guard connectGeneration == generation else { return nil }
            let previous = timeoutTask
            timeoutTask = newTask
            return previous
        }
        oldTask?.cancel()
        if withLock({ connectGeneration != generation }) {
            newTask.cancel()
        }
    }

    private func cancelTimeoutTimer(generation: UInt64) {
        let task = withLock { () -> Task<Void, Never>? in
            guard connectGeneration == generation else { return nil }
            let previous = timeoutTask
            timeoutTask = nil
            return previous
        }
        task?.cancel()
    }

    private func startPingLoop(task: URLSessionWebSocketTask, generation: UInt64) {
        let newPingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: Self.pingIntervalNanoseconds)
                } catch {
                    return
                }
                guard let self else { return }
                let stillActive = self.withLock {
                    self.connectGeneration == generation && self.isConnected && !self.isDisconnecting
                }
                guard stillActive else { return }

                task.sendPing { [weak self] error in
                    guard let self, let error else { return }
                    self.handleTransportFailure(error: error, generation: generation)
                }
            }
        }

        let oldPingTask = withLock { () -> Task<Void, Never>? in
            guard connectGeneration == generation else { return nil }
            let previous = pingTask
            pingTask = newPingTask
            return previous
        }
        oldPingTask?.cancel()
        if withLock({ connectGeneration != generation }) {
            newPingTask.cancel()
        }
    }

    private func cancelTimersAndPing(generation: UInt64) {
        let tasks = withLock { () -> (Task<Void, Never>?, Task<Void, Never>?) in
            guard connectGeneration == generation else { return (nil, nil) }
            let result = (timeoutTask, pingTask)
            timeoutTask = nil
            pingTask = nil
            return result
        }
        tasks.0?.cancel()
        tasks.1?.cancel()
    }

    // MARK: - Helpers

    private func resolvePendingConnect(generation: UInt64, result: Result<Void, Error>) {
        let continuation = withLock { () -> CheckedContinuation<Void, Error>? in
            guard connectGeneration == generation else { return nil }
            let pending = connectContinuation
            connectContinuation = nil
            return pending
        }
        guard let continuation else { return }
        switch result {
        case .success:
            continuation.resume()
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    private func cancelConnectAttempt(generation: UInt64) {
        let resources = withLock { () -> (
            receive: Task<Void, Never>?,
            ping: Task<Void, Never>?,
            timeout: Task<Void, Never>?,
            ws: URLSessionWebSocketTask?,
            session: URLSession?,
            pending: CheckedContinuation<Void, Error>?
        )? in
            guard connectGeneration == generation else { return nil }
            connectGeneration &+= 1
            isConnected = false
            isDisconnecting = true
            let pending = connectContinuation
            connectContinuation = nil
            let result = (receiveTask, pingTask, timeoutTask, webSocketTask, session, pending)
            receiveTask = nil
            pingTask = nil
            timeoutTask = nil
            webSocketTask = nil
            session = nil
            sessionDelegate = nil
            return result
        }
        guard let resources else { return }
        resources.receive?.cancel()
        resources.ping?.cancel()
        resources.timeout?.cancel()
        resources.ws?.cancel(with: .normalClosure, reason: nil)
        resources.session?.invalidateAndCancel()
        resources.pending?.resume(throwing: TVDeviceError.cancelled)
    }

    private func disconnectSocketOnly(generation: UInt64) {
        let resources = withLock { () -> (
            receive: Task<Void, Never>?,
            ping: Task<Void, Never>?,
            timeout: Task<Void, Never>?,
            ws: URLSessionWebSocketTask?,
            session: URLSession?
        )? in
            guard connectGeneration == generation else { return nil }
            let result = (receiveTask, pingTask, timeoutTask, webSocketTask, session)
            receiveTask = nil
            pingTask = nil
            timeoutTask = nil
            webSocketTask = nil
            session = nil
            sessionDelegate = nil
            isConnected = false
            return result
        }
        guard let resources else { return }
        resources.receive?.cancel()
        resources.ping?.cancel()
        resources.timeout?.cancel()
        resources.ws?.cancel(with: .normalClosure, reason: nil)
        resources.session?.invalidateAndCancel()
    }

    private func teardownInternal(emitDisconnected: Bool) async {
        let resources = withLock { () -> (
            receive: Task<Void, Never>?,
            ping: Task<Void, Never>?,
            timeout: Task<Void, Never>?,
            ws: URLSessionWebSocketTask?,
            session: URLSession?,
            pending: CheckedContinuation<Void, Error>?,
            wasActive: Bool
        ) in
            let wasActive = isConnected || webSocketTask != nil || connectContinuation != nil
            connectGeneration &+= 1
            isDisconnecting = true
            isConnected = false
            didOpenSocket = false
            didReceiveChannelConnect = false
            didReceiveUnauthorized = false
            lastCertMismatchError = nil
            let pending = connectContinuation
            connectContinuation = nil
            let result = (receiveTask, pingTask, timeoutTask, webSocketTask, session, pending, wasActive)
            receiveTask = nil
            pingTask = nil
            timeoutTask = nil
            webSocketTask = nil
            session = nil
            sessionDelegate = nil
            return result
        }

        resources.receive?.cancel()
        resources.ping?.cancel()
        resources.timeout?.cancel()
        resources.ws?.cancel(with: .normalClosure, reason: nil)
        resources.session?.invalidateAndCancel()
        resources.pending?.resume(throwing: TVDeviceError.cancelled)

        if emitDisconnected && resources.wasActive {
            emit(.stateChanged(.disconnected))
        }
    }

    private func requireConnectedWebSocket() throws -> URLSessionWebSocketTask {
        let task = withLock { isConnected ? webSocketTask : nil }
        guard let task else {
            throw TVDeviceError.notConnected
        }
        return task
    }

    private func sendWebSocketString(_ text: String, on task: URLSessionWebSocketTask) async throws {
        do {
            try await task.send(.string(text))
        } catch {
            if error is CancellationError {
                throw TVDeviceError.cancelled
            }
            throw TVDeviceError.connectionFailed(error.localizedDescription)
        }
    }

    private func sendWakeOnLAN(for command: TVRemoteCommand) async throws {
        guard let mac = device.macAddress?.trimmingCharacters(in: .whitespacesAndNewlines), !mac.isEmpty else {
            throw TVDeviceError.invalidMacAddress("No MAC address is stored for this Samsung TV.")
        }
        guard let wakeOnLAN else {
            throw TVDeviceError.connectionFailed("Wake-on-LAN service is unavailable.")
        }
        try await wakeOnLAN.wake(macAddress: mac, hostHint: device.host)
        emit(.commandAcknowledged(command))
    }

    private func attemptRESTAppLaunch(appId: String) async -> Bool {
        guard let url = try? SamsungKeyMap.buildLaunchAppRESTURL(host: device.host, port: 8001, appId: appId) else {
            return false
        }
        let restConfig = (baseSessionConfiguration.copy() as? URLSessionConfiguration) ?? .default
        restConfig.timeoutIntervalForRequest = 5
        restConfig.timeoutIntervalForResource = 5
        let tempSession = URLSession(configuration: restConfig)
        defer { tempSession.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5

        do {
            let (_, response) = try await tempSession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return false
            }
            return (200...299).contains(httpResponse.statusCode)
        } catch {
            return false
        }
    }

    private func emit(_ event: TVClientEvent) {
        eventContinuation?.yield(event)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

// MARK: - Internal URLSessionWebSocketDelegate Bridge

private final class SessionDelegate: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let trustDelegate: AnyObject?
    private let onOpen: @Sendable () -> Void
    private let onClose: @Sendable (URLSessionWebSocketTask.CloseCode, Data?) -> Void
    private let onComplete: @Sendable (Error?) -> Void

    init(
        trustDelegate: AnyObject?,
        onOpen: @escaping @Sendable () -> Void,
        onClose: @escaping @Sendable (URLSessionWebSocketTask.CloseCode, Data?) -> Void,
        onComplete: @escaping @Sendable (Error?) -> Void
    ) {
        self.trustDelegate = trustDelegate
        self.onOpen = onOpen
        self.onClose = onClose
        self.onComplete = onComplete
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        #if canImport(Security) && canImport(CryptoKit)
        if let samsungTrust = trustDelegate as? SamsungTrustDelegate {
            samsungTrust.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
            return
        }
        #endif
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocolName: String?
    ) {
        onOpen()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        onClose(closeCode, reason)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        onComplete(error)
    }
}
