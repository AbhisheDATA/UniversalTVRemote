#if canImport(Network) && canImport(Security) && canImport(CryptoKit)
import CryptoKit
import Foundation
import Network
import Security

/// `TVProtocolClient` implementation for Android TV / Google TV devices using
/// Android TV Remote Protocol v2 (TLS TCP port 6466 control, port 6467 Polo pairing).
public final class AndroidTVRemoteClient: TVProtocolClient, @unchecked Sendable {
    private static let clientModel = "iPhone"
    private static let clientVendor = "Apple"
    private static let clientPackageName = "com.universaltv.remote"
    private static let clientAppVersion = "1.0.0"
    private static let androidDeleteKeyCode: Int32 = 67 // KEYCODE_DEL

    public let events: AsyncStream<TVClientEvent>

    private let clientName: String
    private let identityManager: ClientIdentityManager
    private let wakeOnLAN: WakeOnLANProviding?
    private let eventContinuation: AsyncStream<TVClientEvent>.Continuation

    private let lock = NSLock()
    private var currentDevice: TVDevice
    private var connection: AndroidTVTLSConnection?
    private var receiveTask: Task<Void, Never>?
    private var pairingClient: AndroidTVPairingClient?
    private var activeSessionID = UUID()
    private var isIntentionalDisconnect = false
    private var hasCompletedRemoteHandshake = false
    private var hasEmittedConnected = false
    private var pinnedFingerprint: String?
    private var lastAppPackage: String?
    private var imeCounter: Int32 = 0
    private var fieldCounter: Int32 = 0
    private var textFieldState = TVTextFieldState()

    public var device: TVDevice {
        lock.lock()
        defer { lock.unlock() }
        return currentDevice
    }

    public init(
        device: TVDevice,
        clientName: String,
        identityManager: ClientIdentityManager = .shared,
        wakeOnLAN: WakeOnLANProviding? = nil
    ) {
        self.currentDevice = device
        self.clientName = clientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "iPhone TV Remote"
            : clientName
        self.identityManager = identityManager
        self.wakeOnLAN = wakeOnLAN

        var capturedContinuation: AsyncStream<TVClientEvent>.Continuation?
        self.events = AsyncStream<TVClientEvent> { continuation in
            capturedContinuation = continuation
        }
        // Safe: AsyncStream's build closure executes synchronously before init returns.
        guard let continuation = capturedContinuation else {
            preconditionFailure("AsyncStream failed to initialize continuation.")
        }
        self.eventContinuation = continuation
    }

    deinit {
        let taskToCancel: Task<Void, Never>?
        let connToClose: AndroidTVTLSConnection?
        let pairingToCancel: AndroidTVPairingClient?

        lock.lock()
        isIntentionalDisconnect = true
        taskToCancel = receiveTask
        receiveTask = nil
        connToClose = connection
        connection = nil
        pairingToCancel = pairingClient
        pairingClient = nil
        lock.unlock()

        taskToCancel?.cancel()
        connToClose?.close()
        pairingToCancel?.cancel()
        eventContinuation.finish()
    }

    // MARK: - TVProtocolClient Connection & Pairing

    public func connect(credentials: TVCredentials?) async throws {
        let trimmedHost = device.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            throw TVDeviceError.invalidHost(device.host)
        }

        let controlPort = resolvedControlPort()
        let sessionID = resetActiveTransport(intentionalDisconnect: false, cancelPairingSession: true)

        let expectedFingerprint: String?
        lock.lock()
        if let credPin = credentials?.pinnedCertSHA256, !credPin.isEmpty {
            pinnedFingerprint = credPin.lowercased()
        }
        expectedFingerprint = pinnedFingerprint
        lock.unlock()

        emit(.stateChanged(.connecting))

        let identity: ClientIdentity
        do {
            identity = try identityManager.loadOrCreateIdentity()
        } catch {
            emit(.stateChanged(.failed(error.localizedDescription)))
            throw error
        }

        let tlsConnection = AndroidTVTLSConnection(
            host: trimmedHost,
            port: controlPort,
            clientIdentity: identity.identity,
            treatTLSAlertAsPairingRequired: true,
            onServerCertificate: { certDER in
                guard let expectedFingerprint else {
                    return true // First connection: Trust-On-First-Use (pinned after handshake).
                }
                let actualFingerprint = AndroidTVCertParser.sha256Fingerprint(of: certDER)
                return actualFingerprint.caseInsensitiveCompare(expectedFingerprint) == .orderedSame
            }
        )

        lock.lock()
        guard activeSessionID == sessionID else {
            lock.unlock()
            throw TVDeviceError.cancelled
        }
        connection = tlsConnection
        lock.unlock()

        do {
            try await tlsConnection.connect(timeout: 10.0)
        } catch {
            clearConnectionIfMatching(sessionID: sessionID, connection: tlsConnection)
            if let tvError = error as? TVDeviceError {
                switch tvError {
                case .pairingRequired:
                    emit(.stateChanged(.awaitingPinCode))
                case .cancelled:
                    emit(.stateChanged(.disconnected))
                default:
                    emit(.stateChanged(.failed(tvError.localizedDescription)))
                }
            } else if AndroidTVTLSConnection.isTLSAuthenticationError(error) {
                emit(.stateChanged(.awaitingPinCode))
                throw TVDeviceError.pairingRequired
            } else {
                emit(.stateChanged(.failed(error.localizedDescription)))
            }
            throw error
        }

        // Capture server certificate metadata & perform TOFU pinning if no fingerprint was saved yet.
        if let certDER = tlsConnection.serverCertificateDER {
            let fingerprint = AndroidTVCertParser.sha256Fingerprint(of: certDER)
            let parsedInfo = try? AndroidTVCertParser.parseCertificateDER(certDER)

            let shouldEmitPin: Bool
            let updatedModel: String?
            let updatedMac: String?

            lock.lock()
            if pinnedFingerprint == nil {
                pinnedFingerprint = fingerprint
                shouldEmitPin = true
            } else {
                shouldEmitPin = false
            }
            updatedModel = parsedInfo?.model
            updatedMac = parsedInfo?.macAddress
            if let mac = updatedMac, (currentDevice.macAddress ?? "").isEmpty {
                currentDevice.macAddress = mac
            }
            if let model = updatedModel, (currentDevice.modelName ?? "").isEmpty {
                currentDevice.modelName = model
            }
            lock.unlock()

            if shouldEmitPin {
                emit(.serverCertificatePinned(deviceId: device.id, sha256Fingerprint: fingerprint))
            }
            if updatedModel != nil || updatedMac != nil {
                emit(.deviceInfoUpdated(modelName: updatedModel, macAddress: updatedMac, osVersion: nil))
            }
        }

        let readerTask = Task { [weak self] in
            guard let self else { return }
            await self.runReceiveLoop(sessionID: sessionID, tlsConnection: tlsConnection)
        }

        lock.lock()
        guard activeSessionID == sessionID else {
            lock.unlock()
            readerTask.cancel()
            tlsConnection.close()
            throw TVDeviceError.cancelled
        }
        receiveTask = readerTask
        lock.unlock()
    }

    public func disconnect() async {
        _ = resetActiveTransport(intentionalDisconnect: true, cancelPairingSession: true)
        emit(.stateChanged(.disconnected))
    }

    public func startPairing() async throws {
        let trimmedHost = device.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            throw TVDeviceError.invalidHost(device.host)
        }

        _ = resetActiveTransport(intentionalDisconnect: true, cancelPairingSession: true)
        emit(.stateChanged(.connecting))

        let client = AndroidTVPairingClient(
            host: trimmedHost,
            port: UInt16(TVPlatform.androidTV.pairingPort),
            clientName: clientName,
            identityManager: identityManager
        )

        lock.lock()
        pairingClient = client
        lock.unlock()

        do {
            try await client.startHandshake()
            emit(.stateChanged(.awaitingPinCode))
        } catch {
            lock.lock()
            if pairingClient === client {
                pairingClient = nil
            }
            lock.unlock()

            if (error as? TVDeviceError) == .cancelled || error is CancellationError {
                emit(.stateChanged(.disconnected))
            } else {
                emit(.pairingFailed(error.localizedDescription))
                emit(.stateChanged(.failed(error.localizedDescription)))
            }
            throw error
        }
    }

    public func submitPairingCode(_ code: String) async throws {
        let activePairing: AndroidTVPairingClient
        lock.lock()
        guard let client = pairingClient else {
            lock.unlock()
            throw TVDeviceError.protocolError("No active pairing session. Start pairing again.")
        }
        activePairing = client
        lock.unlock()

        let certInfo: AndroidTVCertInfo
        do {
            certInfo = try await activePairing.submitCode(code)
        } catch let tvError as TVDeviceError {
            emit(.pairingFailed(tvError.localizedDescription))
            if case .invalidPairingCode = tvError {
                // Keep awaitingPinCode if the socket stayed open after local validation mismatch.
                if activePairing.currentPhase == .awaitingPinCode {
                    emit(.stateChanged(.awaitingPinCode))
                } else {
                    lock.lock()
                    if pairingClient === activePairing { pairingClient = nil }
                    lock.unlock()
                    emit(.stateChanged(.failed(tvError.localizedDescription)))
                }
            } else {
                lock.lock()
                if pairingClient === activePairing { pairingClient = nil }
                lock.unlock()
                emit(.stateChanged(.failed(tvError.localizedDescription)))
            }
            throw tvError
        } catch {
            lock.lock()
            if pairingClient === activePairing { pairingClient = nil }
            lock.unlock()
            emit(.pairingFailed(error.localizedDescription))
            emit(.stateChanged(.failed(error.localizedDescription)))
            throw error
        }

        lock.lock()
        if pairingClient === activePairing {
            pairingClient = nil
        }
        pinnedFingerprint = certInfo.sha256Fingerprint.lowercased()
        currentDevice.isPaired = true
        if let mac = certInfo.macAddress, !mac.isEmpty {
            currentDevice.macAddress = mac
        }
        if let model = certInfo.model, !model.isEmpty {
            currentDevice.modelName = model
        }
        lock.unlock()

        emit(.serverCertificatePinned(deviceId: device.id, sha256Fingerprint: certInfo.sha256Fingerprint))
        if certInfo.model != nil || certInfo.macAddress != nil {
            emit(.deviceInfoUpdated(modelName: certInfo.model, macAddress: certInfo.macAddress, osVersion: nil))
        }
        emit(.pairingSucceeded)

        // Transition immediately to the control channel (port 6466). Some TVs need a brief
        // moment after closing port 6467 before accepting control TLS.
        let credentials = TVCredentials(
            samsungToken: nil,
            pinnedCertSHA256: certInfo.sha256Fingerprint,
            pairedAt: Date()
        )
        try? await Task.sleep(nanoseconds: 250_000_000)
        do {
            try await connect(credentials: credentials)
        } catch let firstError {
            if (firstError as? TVDeviceError) == .cancelled || firstError is CancellationError {
                return
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            try? await connect(credentials: credentials)
        }
    }

    public func cancelPairing() async {
        let clientToCancel: AndroidTVPairingClient?
        lock.lock()
        clientToCancel = pairingClient
        pairingClient = nil
        lock.unlock()

        clientToCancel?.cancel()
        emit(.stateChanged(.disconnected))
    }

    // MARK: - TVProtocolClient Commands

    public func sendCommand(_ command: TVRemoteCommand, direction: TVKeyDirection) async throws {
        // Wake-on-LAN handling for explicit `.wakeUp` or `.power` while disconnected.
        if command == .wakeUp {
            if let wol = wakeOnLAN, let mac = currentMacAddress() {
                try await wol.wake(macAddress: mac, hostHint: device.host)
                emit(.commandAcknowledged(.wakeUp))
                return
            }
            if activeConnection() == nil {
                throw TVDeviceError.invalidMacAddress("No MAC address is available for Wake-on-LAN.")
            }
        }

        if command == .power, activeConnection() == nil {
            if let wol = wakeOnLAN, let mac = currentMacAddress() {
                try await wol.wake(macAddress: mac, hostHint: device.host)
                emit(.commandAcknowledged(.power))
                return
            }
            throw TVDeviceError.notConnected
        }

        guard let conn = activeConnection() else {
            throw TVDeviceError.notConnected
        }
        guard let keyCode = AndroidTVKeyMap.keyCode(for: command) else {
            throw TVDeviceError.unsupportedCommand(command)
        }

        let dirCode = AndroidTVKeyMap.directionCode(for: direction)
        let frame = AndroidTVMessages.remoteKeyInject(keyCode: keyCode, direction: dirCode)
        try await conn.send(frame: frame)
        emit(.commandAcknowledged(command))
    }

    public func sendText(_ text: String) async throws {
        guard let conn = activeConnection() else {
            throw TVDeviceError.notConnected
        }

        let snapshot: (ime: Int32, field: Int32)
        lock.lock()
        snapshot = (ime: imeCounter, field: fieldCounter)
        lock.unlock()

        let cursor = Int32(clamping: text.utf16.count)
        let frame = AndroidTVMessages.remoteImeBatchEdit(
            imeCounter: snapshot.ime,
            fieldCounter: snapshot.field,
            text: text,
            start: cursor,
            end: cursor
        )
        try await conn.send(frame: frame)

        let updatedState: TVTextFieldState
        lock.lock()
        textFieldState.currentValue = text
        updatedState = textFieldState
        lock.unlock()
        emit(.textFieldChanged(updatedState))
    }

    public func deleteBackward() async throws {
        guard let conn = activeConnection() else {
            throw TVDeviceError.notConnected
        }
        let keyCode = AndroidTVKeyMap.keyCode(for: .backspace) ?? Self.androidDeleteKeyCode
        let dirCode = AndroidTVKeyMap.directionCode(for: .short)
        let frame = AndroidTVMessages.remoteKeyInject(keyCode: keyCode, direction: dirCode)
        try await conn.send(frame: frame)
        emit(.commandAcknowledged(.backspace))
    }

    public func launchApp(_ app: TVAppShortcut) async throws {
        guard let conn = activeConnection() else {
            throw TVDeviceError.notConnected
        }

        let appLink: String
        if let explicitLink = app.androidAppLink?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicitLink.isEmpty {
            appLink = explicitLink
        } else if let package = app.androidPackage?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !package.isEmpty {
            appLink = "market://launch?id=\(package)"
        } else {
            throw TVDeviceError.protocolError("No Android TV launch link is configured for \(app.name).")
        }

        let frame = AndroidTVMessages.remoteAppLinkLaunch(appLink: appLink)
        try await conn.send(frame: frame)

        if let package = app.androidPackage, !package.isEmpty {
            lock.lock()
            lastAppPackage = package
            lock.unlock()
            emit(.currentAppChanged(packageOrId: package))
        }
    }

    public func movePointer(dx: Double, dy: Double) async throws {
        _ = dx
        _ = dy
        throw TVDeviceError.protocolError("Touchpad pointer cursor is not supported on Android TV.")
    }

    public func clickPointer() async throws {
        try await sendCommand(.ok, direction: .short)
    }

    // MARK: - Receive Loop & Message Dispatch

    private func runReceiveLoop(sessionID: UUID, tlsConnection: AndroidTVTLSConnection) async {
        do {
            for try await rawFrame in tlsConnection.frames {
                if Task.isCancelled || !isCurrentSession(sessionID) {
                    return
                }
                guard let decoded = try? AndroidTVMessages.parseRemoteMessage(rawFrame) else {
                    continue
                }
                await handleRemoteMessage(decoded, sessionID: sessionID, tlsConnection: tlsConnection)
            }

            // Stream ended cleanly (EOF).
            guard isCurrentSession(sessionID), !isIntentionalDisconnectFlag() else {
                return
            }
            let completedHandshake = markDisconnectedAndCheckHandshake(sessionID: sessionID, connection: tlsConnection)
            if completedHandshake {
                emit(.error("Connection closed by TV."))
                emit(.stateChanged(.disconnected))
            } else {
                emit(.error("TV closed the connection before completing handshake. Please pair again."))
                emit(.stateChanged(.awaitingPinCode))
            }
        } catch {
            guard isCurrentSession(sessionID), !isIntentionalDisconnectFlag(), !Task.isCancelled else {
                return
            }
            let completedHandshake = markDisconnectedAndCheckHandshake(sessionID: sessionID, connection: tlsConnection)

            if AndroidTVTLSConnection.isTLSAuthenticationError(error) {
                emit(.error("TV rejected the saved pairing certificate. Please enter a new pairing code."))
                emit(.stateChanged(.awaitingPinCode))
            } else if AndroidTVTLSConnection.isConnectionResetError(error) {
                if completedHandshake {
                    emit(.error("Connection was reset by the TV. If this persists, pair again."))
                    emit(.stateChanged(.disconnected))
                } else {
                    emit(.error("TV reset the connection. Re-pairing may be required."))
                    emit(.stateChanged(.awaitingPinCode))
                }
            } else if (error as? TVDeviceError) == .cancelled {
                emit(.stateChanged(.disconnected))
            } else {
                emit(.error(error.localizedDescription))
                emit(.stateChanged(.failed(error.localizedDescription)))
            }
        }
    }

    private func handleRemoteMessage(
        _ message: RemoteMessageDecoded,
        sessionID: UUID,
        tlsConnection: AndroidTVTLSConnection
    ) async {
        guard isCurrentSession(sessionID) else { return }

        switch message {
        case .pingRequest(let val1, _):
            let pong = AndroidTVMessages.remotePingResponse(val1: val1)
            try? await tlsConnection.send(frame: pong)

        case .configure(_, let deviceInfo):
            let reply = AndroidTVMessages.remoteConfigure(
                model: Self.clientModel,
                vendor: Self.clientVendor,
                packageName: Self.clientPackageName,
                appVersion: Self.clientAppVersion
            )
            try? await tlsConnection.send(frame: reply)

            if let info = deviceInfo {
                let model = info.model.trimmingCharacters(in: .whitespacesAndNewlines)
                if !model.isEmpty {
                    lock.lock()
                    currentDevice.modelName = model
                    lock.unlock()
                    emit(.deviceInfoUpdated(modelName: model, macAddress: nil, osVersion: nil))
                }
            }
            markHandshakeReadyAndEmitConnectedIfNeeded(sessionID: sessionID)

        case .setActive:
            let reply = AndroidTVMessages.remoteSetActive(active: AndroidTVMessages.remoteActiveCode)
            try? await tlsConnection.send(frame: reply)
            markHandshakeReadyAndEmitConnectedIfNeeded(sessionID: sessionID)

        case .start(let started):
            markHandshakeReadyAndEmitConnectedIfNeeded(sessionID: sessionID)
            emit(.powerChanged(isOn: started))

        case .volume(let info):
            let maxLevel = max(1, Int(info.volumeMax))
            let level = max(0, min(Int(info.volumeLevel), maxLevel))
            emit(.volumeChanged(TVVolumeState(level: level, maxLevel: maxLevel, isMuted: info.volumeMuted)))

        case .imeKeyInject(let info):
            if let pkg = info.appPackage, !pkg.isEmpty {
                let shouldEmitApp: Bool
                lock.lock()
                shouldEmitApp = (pkg != lastAppPackage)
                if shouldEmitApp {
                    lastAppPackage = pkg
                }
                lock.unlock()
                if shouldEmitApp {
                    emit(.currentAppChanged(packageOrId: pkg))
                }
            }

            if let tf = info.textField {
                let updated: TVTextFieldState
                lock.lock()
                fieldCounter = tf.counterField
                textFieldState.fieldCounter = Int(tf.counterField)
                textFieldState.currentValue = tf.value
                textFieldState.label = tf.label
                updated = textFieldState
                lock.unlock()
                emit(.textFieldChanged(updated))
            }

        case .imeBatchEdit(let incomingImeCounter, let incomingFieldCounter):
            let updated: TVTextFieldState
            lock.lock()
            imeCounter = incomingImeCounter
            fieldCounter = incomingFieldCounter
            textFieldState.imeCounter = Int(incomingImeCounter)
            textFieldState.fieldCounter = Int(incomingFieldCounter)
            updated = textFieldState
            lock.unlock()
            emit(.textFieldChanged(updated))

        case .imeShowRequest(let textField):
            let updated: TVTextFieldState
            lock.lock()
            textFieldState.isFocused = true
            if let tf = textField {
                fieldCounter = tf.counterField
                textFieldState.fieldCounter = Int(tf.counterField)
                textFieldState.currentValue = tf.value
                if let label = tf.label {
                    textFieldState.label = label
                }
            }
            updated = textFieldState
            lock.unlock()
            emit(.textFieldChanged(updated))

        case .error(let hasError, let detail):
            if hasError {
                emit(.error(detail ?? "The TV reported a remote control error."))
            }

        case .unknown:
            break
        }
    }

    // MARK: - Internal State Helpers

    private func resolvedControlPort() -> UInt16 {
        let candidate = device.port
        if candidate > 0 && candidate <= Int(UInt16.max) {
            return UInt16(candidate)
        }
        return UInt16(TVPlatform.androidTV.defaultPort)
    }

    @discardableResult
    private func resetActiveTransport(intentionalDisconnect: Bool, cancelPairingSession: Bool) -> UUID {
        let taskToCancel: Task<Void, Never>?
        let connToClose: AndroidTVTLSConnection?
        let pairingToCancel: AndroidTVPairingClient?
        let newSessionID = UUID()

        lock.lock()
        activeSessionID = newSessionID
        isIntentionalDisconnect = intentionalDisconnect
        hasCompletedRemoteHandshake = false
        hasEmittedConnected = false
        taskToCancel = receiveTask
        receiveTask = nil
        connToClose = connection
        connection = nil
        if cancelPairingSession {
            pairingToCancel = pairingClient
            pairingClient = nil
        } else {
            pairingToCancel = nil
        }
        lock.unlock()

        taskToCancel?.cancel()
        connToClose?.close()
        pairingToCancel?.cancel()
        return newSessionID
    }

    private func clearConnectionIfMatching(sessionID: UUID, connection candidate: AndroidTVTLSConnection) {
        lock.lock()
        if activeSessionID == sessionID && connection === candidate {
            connection = nil
        }
        lock.unlock()
    }

    private func markDisconnectedAndCheckHandshake(sessionID: UUID, connection candidate: AndroidTVTLSConnection) -> Bool {
        let completedHandshake: Bool
        lock.lock()
        completedHandshake = hasCompletedRemoteHandshake
        if activeSessionID == sessionID && connection === candidate {
            connection = nil
            receiveTask = nil
            hasCompletedRemoteHandshake = false
            hasEmittedConnected = false
        }
        lock.unlock()
        return completedHandshake
    }

    private func markHandshakeReadyAndEmitConnectedIfNeeded(sessionID: UUID) {
        let shouldEmit: Bool
        lock.lock()
        guard activeSessionID == sessionID else {
            lock.unlock()
            return
        }
        hasCompletedRemoteHandshake = true
        if !hasEmittedConnected {
            hasEmittedConnected = true
            shouldEmit = true
        } else {
            shouldEmit = false
        }
        lock.unlock()

        if shouldEmit {
            emit(.stateChanged(.connected))
        }
    }

    private func activeConnection() -> AndroidTVTLSConnection? {
        lock.lock()
        defer { lock.unlock() }
        return connection
    }

    private func isCurrentSession(_ sessionID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeSessionID == sessionID
    }

    private func isIntentionalDisconnectFlag() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isIntentionalDisconnect
    }

    private func currentMacAddress() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let raw = currentDevice.macAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private func emit(_ event: TVClientEvent) {
        eventContinuation.yield(event)
    }
}
#endif
