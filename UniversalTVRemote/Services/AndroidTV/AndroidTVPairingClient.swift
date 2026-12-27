#if canImport(Network) && canImport(Security) && canImport(CryptoKit)
import CryptoKit
import Foundation
import Network
import Security

/// Implements the Android TV Remote v2 ("Polo") mutual-TLS pairing handshake on port 6467.
///
/// Handshake sequence:
/// 1. Connect TLS with the persistent RSA-2048 client identity.
/// 2. Send `PairingRequest` -> await `pairing_request_ack`.
/// 3. Send `PairingOption` -> await `pairing_option`.
/// 4. Send `PairingConfiguration` -> await `pairing_configuration_ack` (TV displays 6-hex PIN).
/// 5. On `submitCode(_:)`, verify the PIN locally against both RSA public keys, send
///    `PairingSecret(sha256)`, and await `pairing_secret_ack` (status 200).
public final class AndroidTVPairingClient: @unchecked Sendable {
    public static let defaultServiceName = "com.universaltv.remote"
    public static let defaultStepTimeout: TimeInterval = 10.0

    public enum Phase: Equatable, Sendable {
        case idle
        case handshaking
        case awaitingPinCode
        case verifyingCode
        case completed
        case cancelled
        case failed
    }

    public let host: String
    public let port: UInt16
    public let clientName: String
    public let serviceName: String
    public let stepTimeout: TimeInterval
    public var onStateChanged: (@Sendable (Phase) -> Void)?

    private let identityManager: ClientIdentityManager
    private let lock = NSLock()
    private var phase: Phase = .idle
    private var connection: AndroidTVTLSConnection?
    private var receiveTask: Task<Void, Never>?
    private var inbox: FrameInbox?
    private var clientIdentity: ClientIdentity?
    private var serverCertDER: Data?
    private var serverCertInfo: AndroidTVCertInfo?

    public init(
        host: String,
        port: UInt16 = UInt16(TVPlatform.androidTV.pairingPort),
        clientName: String,
        serviceName: String = AndroidTVPairingClient.defaultServiceName,
        identityManager: ClientIdentityManager = .shared,
        stepTimeout: TimeInterval = AndroidTVPairingClient.defaultStepTimeout
    ) {
        self.host = host
        self.port = port
        self.clientName = clientName
        self.serviceName = serviceName
        self.identityManager = identityManager
        self.stepTimeout = max(1.0, stepTimeout)
    }

    deinit {
        cancel()
    }

    public var currentPhase: Phase {
        lock.lock()
        defer { lock.unlock() }
        return phase
    }

    public var serverCertificateDER: Data? {
        lock.lock()
        defer { lock.unlock() }
        return serverCertDER
    }

    public var parsedServerCertificate: AndroidTVCertInfo? {
        lock.lock()
        defer { lock.unlock() }
        return serverCertInfo
    }

    /// Runs steps 1–4 of Polo pairing and returns once the TV is displaying the 6-hex PIN code.
    public func startHandshake() async throws {
        cancel()
        setPhase(.handshaking)

        let identity: ClientIdentity
        do {
            identity = try identityManager.loadOrCreateIdentity()
        } catch {
            setPhase(.failed)
            throw error
        }

        let tlsConnection = AndroidTVTLSConnection(
            host: host,
            port: port,
            clientIdentity: identity.identity,
            treatTLSAlertAsPairingRequired: false,
            onServerCertificate: { _ in
                // Accept LAN self-signed server cert during explicit pairing; fingerprint is
                // captured and pinned once pairing succeeds.
                true
            }
        )
        let frameInbox = FrameInbox()

        lock.lock()
        self.clientIdentity = identity
        self.connection = tlsConnection
        self.inbox = frameInbox
        self.serverCertDER = nil
        self.serverCertInfo = nil
        lock.unlock()

        let readerTask = Task { [weak self] in
            do {
                for try await frame in tlsConnection.frames {
                    await frameInbox.push(frame)
                }
                await frameInbox.finish(error: nil)
            } catch {
                if self?.currentPhase == .cancelled {
                    await frameInbox.finish(error: TVDeviceError.cancelled)
                } else {
                    await frameInbox.finish(error: error)
                }
            }
        }

        lock.lock()
        self.receiveTask = readerTask
        lock.unlock()

        do {
            try await tlsConnection.connect(timeout: stepTimeout)
            try Task.checkCancellation()

            guard let certDER = tlsConnection.serverCertificateDER else {
                throw TVDeviceError.certificateError("TV did not provide a certificate during pairing.")
            }
            let parsedCert = try AndroidTVCertParser.parseCertificateDER(certDER)

            lock.lock()
            self.serverCertDER = certDER
            self.serverCertInfo = parsedCert
            lock.unlock()

            // Step 2: PairingRequest -> pairing_request_ack
            let requestFrame = AndroidTVMessages.pairingRequest(
                serviceName: serviceName,
                clientName: clientName
            )
            try await tlsConnection.send(frame: requestFrame)
            let reqAck = try await receivePairingMessage(from: frameInbox, timeout: stepTimeout)
            try ensureOKStatus(reqAck, step: "pairing request")
            guard case .pairingRequestAck = reqAck.kind else {
                throw TVDeviceError.protocolError("Expected pairing_request_ack from TV.")
            }

            // Step 3: PairingOption -> pairing_option
            try await tlsConnection.send(frame: AndroidTVMessages.pairingOption())
            let optionResp = try await receivePairingMessage(from: frameInbox, timeout: stepTimeout)
            try ensureOKStatus(optionResp, step: "pairing option")
            guard case .pairingOption = optionResp.kind else {
                throw TVDeviceError.protocolError("Expected pairing_option from TV.")
            }

            // Step 4: PairingConfiguration -> pairing_configuration_ack
            try await tlsConnection.send(frame: AndroidTVMessages.pairingConfiguration())
            let configAck = try await receivePairingMessage(from: frameInbox, timeout: stepTimeout)
            try ensureOKStatus(configAck, step: "pairing configuration")
            guard case .pairingConfigurationAck = configAck.kind else {
                throw TVDeviceError.protocolError("Expected pairing_configuration_ack from TV.")
            }

            setPhase(.awaitingPinCode)
        } catch {
            let wasCancelled = (error is CancellationError) || ((error as? TVDeviceError) == .cancelled) || (currentPhase == .cancelled)
            teardownResources(finishInboxWith: TVDeviceError.cancelled)
            setPhase(wasCancelled ? .cancelled : .failed)
            if error is CancellationError {
                throw TVDeviceError.cancelled
            }
            throw error
        }
    }

    /// Verifies the 6-character hex code against client and server RSA public keys, sends
    /// `PairingSecret`, and waits for `pairing_secret_ack` (status 200).
    /// Returns the parsed server certificate metadata (including SHA-256 fingerprint for TOFU pinning).
    @discardableResult
    public func submitCode(_ code: String) async throws -> AndroidTVCertInfo {
        let activeConnection: AndroidTVTLSConnection
        let activeInbox: FrameInbox
        let identity: ClientIdentity
        let certDER: Data
        let certInfo: AndroidTVCertInfo

        lock.lock()
        guard phase == .awaitingPinCode,
              let conn = connection,
              let box = inbox,
              let id = clientIdentity,
              let rawCert = serverCertDER,
              let parsedCert = serverCertInfo else {
            lock.unlock()
            throw TVDeviceError.protocolError("Pairing session is not ready for a PIN code.")
        }
        activeConnection = conn
        activeInbox = box
        identity = id
        certDER = rawCert
        certInfo = parsedCert
        lock.unlock()

        // Re-parse RSA modulus & exponent directly from DER as required by Polo verification.
        let verifiedServerCert = try AndroidTVCertParser.parseCertificateDER(certDER)

        // Verify locally first: if the user mistyped a character, keep the socket open so they
        // can retry immediately without forcing a new code on the TV.
        let secretHash = try ClientIdentityManager.verifyPairingCode(
            code,
            clientModulus: identity.rsaModulus,
            clientExponent: identity.rsaExponent,
            serverModulus: verifiedServerCert.rsaModulus,
            serverExponent: verifiedServerCert.rsaExponent
        )

        setPhase(.verifyingCode)

        do {
            try await activeConnection.send(frame: AndroidTVMessages.pairingSecret(secretHash))
            let secretAck = try await receivePairingMessage(from: activeInbox, timeout: stepTimeout)

            if secretAck.status == .badSecret || secretAck.rawStatus == PairingStatus.badSecret.rawValue {
                throw TVDeviceError.invalidPairingCode(
                    "Incorrect pairing code. Please check the code on your TV and try again."
                )
            }
            try ensureOKStatus(secretAck, step: "pairing secret")
            guard case .pairingSecretAck = secretAck.kind else {
                throw TVDeviceError.protocolError("Expected pairing_secret_ack from TV.")
            }

            teardownResources(finishInboxWith: nil)
            setPhase(.completed)
            return certInfo
        } catch {
            let wasCancelled = (error is CancellationError) || ((error as? TVDeviceError) == .cancelled) || (currentPhase == .cancelled)
            teardownResources(finishInboxWith: TVDeviceError.cancelled)
            setPhase(wasCancelled ? .cancelled : .failed)
            if error is CancellationError {
                throw TVDeviceError.cancelled
            }
            throw error
        }
    }

    /// Cancels any active pairing session and closes the pairing TLS socket.
    public func cancel() {
        lock.lock()
        let hadWork = (connection != nil || receiveTask != nil || inbox != nil || phase == .handshaking || phase == .awaitingPinCode || phase == .verifyingCode)
        lock.unlock()

        teardownResources(finishInboxWith: TVDeviceError.cancelled)
        if hadWork {
            setPhase(.cancelled)
        } else {
            lock.lock()
            phase = .idle
            lock.unlock()
        }
    }

    // MARK: - Helpers

    private func receivePairingMessage(from frameInbox: FrameInbox, timeout: TimeInterval) async throws -> PairingMessageDecoded {
        let rawFrame = try await frameInbox.nextFrame(timeout: timeout)
        return try AndroidTVMessages.parsePairingMessage(rawFrame)
    }

    private func ensureOKStatus(_ message: PairingMessageDecoded, step: String) throws {
        if message.status == .ok {
            return
        }
        if message.status == .badSecret || message.rawStatus == PairingStatus.badSecret.rawValue {
            throw TVDeviceError.invalidPairingCode("The TV rejected the pairing code (status 402).")
        }
        if message.status == .badConfiguration {
            throw TVDeviceError.pairingRejected("Unsupported pairing configuration (status \(message.rawStatus)).")
        }
        if message.status == .error {
            throw TVDeviceError.pairingRejected("TV cancelled or rejected the \(step) (status \(message.rawStatus)).")
        }
        throw TVDeviceError.pairingRejected("Unexpected status \(message.rawStatus) during \(step).")
    }

    private func setPhase(_ newPhase: Phase) {
        let callback: (@Sendable (Phase) -> Void)?
        lock.lock()
        phase = newPhase
        callback = onStateChanged
        lock.unlock()
        callback?(newPhase)
    }

    private func teardownResources(finishInboxWith error: Error?) {
        let connToClose: AndroidTVTLSConnection?
        let taskToCancel: Task<Void, Never>?
        let inboxToFinish: FrameInbox?

        lock.lock()
        connToClose = connection
        connection = nil
        taskToCancel = receiveTask
        receiveTask = nil
        inboxToFinish = inbox
        inbox = nil
        lock.unlock()

        taskToCancel?.cancel()
        connToClose?.close()

        if let inboxToFinish {
            Task {
                await inboxToFinish.finish(error: error)
            }
        }
    }

    // MARK: - Actor-Backed Frame Inbox with Per-Wait Timeout

    private actor FrameInbox {
        private var buffer: [Data] = []
        private var waiter: (id: UUID, continuation: CheckedContinuation<Data, Error>)?
        private var timeoutTask: Task<Void, Never>?
        private var terminalError: Error?
        private var isFinished = false

        func push(_ frame: Data) {
            guard !isFinished else { return }
            if let pending = waiter {
                waiter = nil
                timeoutTask?.cancel()
                timeoutTask = nil
                pending.continuation.resume(returning: frame)
            } else {
                buffer.append(frame)
            }
        }

        func finish(error: Error?) {
            guard !isFinished else { return }
            isFinished = true
            terminalError = error
            timeoutTask?.cancel()
            timeoutTask = nil

            if let pending = waiter {
                waiter = nil
                pending.continuation.resume(throwing: error ?? TVDeviceError.connectionFailed("TV closed the pairing connection."))
            }
        }

        func nextFrame(timeout: TimeInterval) async throws -> Data {
            if !buffer.isEmpty {
                return buffer.removeFirst()
            }
            if isFinished {
                throw terminalError ?? TVDeviceError.connectionFailed("TV closed the pairing connection.")
            }
            if waiter != nil {
                throw TVDeviceError.protocolError("Concurrent read on pairing frame stream is not supported.")
            }

            let waiterID = UUID()
            let timeoutNanos = UInt64(max(0.5, timeout) * 1_000_000_000)

            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiter = (id: waiterID, continuation: continuation)
                    timeoutTask = Task { [weak self] in
                        do {
                            try await Task.sleep(nanoseconds: timeoutNanos)
                            await self?.expireWaiter(id: waiterID, error: TVDeviceError.timeout)
                        } catch {
                            // Task cancelled because frame arrived or inbox finished.
                        }
                    }
                }
            } onCancel: { [weak self] in
                Task {
                    await self?.expireWaiter(id: waiterID, error: TVDeviceError.cancelled)
                }
            }
        }

        private func expireWaiter(id: UUID, error: Error) {
            guard let pending = waiter, pending.id == id else { return }
            waiter = nil
            timeoutTask?.cancel()
            timeoutTask = nil
            pending.continuation.resume(throwing: error)
        }
    }
}
#endif
