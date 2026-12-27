#if canImport(Network) && canImport(Security)
import Foundation
import Network
import Security

/// Mutual-TLS TCP connection wrapper for Android TV Remote Protocol v2 using `NWConnection`.
/// Streams varint-length-delimited protobuf payloads via `AsyncThrowingStream`.
public final class AndroidTVTLSConnection: @unchecked Sendable {
    public typealias CertificateValidator = @Sendable (Data) -> Bool

    // Verified SecureTransport OSStatus codes (numeric to avoid deprecation warnings on iOS 16+).
    private static let tlsAuthStatusCodes: Set<OSStatus> = [
        -9806, // errSSLClosedAbort
        -9807, // errSSLXCertChainInvalid
        -9808, // errSSLBadCert
        -9812, // errSSLUnknownRootCert
        -9824, // errSSLPeerHandshakeFail
        -9825, // errSSLPeerBadCert
        -9826, // errSSLPeerUnsupportedCert
        -9827, // errSSLPeerCertRevoked
        -9828, // errSSLPeerCertExpired
        -9829, // errSSLPeerCertUnknown
        -9831, // errSSLPeerUnknownCA
        -9832  // errSSLPeerAccessDenied
    ]

    private static let dnsPolicyDeniedCode: Int32 = -65570 // kDNSServiceErr_PolicyDenied

    public let host: String
    public let port: UInt16
    public let frames: AsyncThrowingStream<Data, Error>

    private let clientIdentity: SecIdentity
    private let onServerCertificate: CertificateValidator?
    private let treatTLSAlertAsPairingRequired: Bool
    private let queue: DispatchQueue

    private let lock = NSLock()
    private var connection: NWConnection?
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var connectTimeoutWorkItem: DispatchWorkItem?
    private var streamContinuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var isClosed = false
    private var hasStarted = false
    private var hasFinishedStream = false
    private var hasConnectedOnce = false
    private var _serverCertificateDER: Data?
    private var _certificateRejectionReason: String?

    // Accessed strictly on `queue`.
    private var frameDecoder = ProtobufFrameDecoder()

    public var serverCertificateDER: Data? {
        lock.lock()
        defer { lock.unlock() }
        return _serverCertificateDER
    }

    public var didRejectServerCertificate: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _certificateRejectionReason != nil
    }

    public init(
        host: String,
        port: UInt16,
        clientIdentity: SecIdentity,
        treatTLSAlertAsPairingRequired: Bool = false,
        onServerCertificate: CertificateValidator? = nil
    ) {
        self.host = host
        self.port = port
        self.clientIdentity = clientIdentity
        self.treatTLSAlertAsPairingRequired = treatTLSAlertAsPairingRequired
        self.onServerCertificate = onServerCertificate
        self.queue = DispatchQueue(
            label: "com.universaltv.remote.androidtv.tls.\(host).\(port)",
            qos: .userInitiated
        )

        var capturedContinuation: AsyncThrowingStream<Data, Error>.Continuation?
        self.frames = AsyncThrowingStream<Data, Error> { continuation in
            capturedContinuation = continuation
        }
        self.streamContinuation = capturedContinuation

        capturedContinuation?.onTermination = { [weak self] _ in
            self?.close()
        }
    }

    deinit {
        close()
    }

    /// Opens the mutual-TLS connection and waits until the handshake succeeds or times out.
    public func connect(timeout: TimeInterval = 10.0) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw TVDeviceError.connectionFailed("Invalid port \(port).")
        }
        guard let secIdentity = sec_identity_create(clientIdentity) else {
            throw TVDeviceError.certificateError("Unable to create TLS client identity.")
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 10
        tcpOptions.keepaliveInterval = 5
        tcpOptions.keepaliveCount = 3

        let tlsOptions = NWProtocolTLS.Options()
        let secOptions = tlsOptions.securityProtocolOptions
        sec_protocol_options_set_local_identity(secOptions, secIdentity)
        sec_protocol_options_set_min_tls_protocol_version(secOptions, .TLSv12)
        sec_protocol_options_set_verify_block(
            secOptions,
            { [weak self] _, secTrust, completion in
                guard let self else {
                    completion(false)
                    return
                }
                let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
                guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                      let leafCertificate = chain.first else {
                    self.recordCertificateRejection(reason: "TV did not present a TLS certificate.")
                    completion(false)
                    return
                }

                let certDER = SecCertificateCopyData(leafCertificate) as Data
                self.storeServerCertificateDER(certDER)

                let accepted = self.onServerCertificate?(certDER) ?? true
                if !accepted {
                    self.recordCertificateRejection(
                        reason: "TV certificate fingerprint does not match the pinned certificate."
                    )
                }
                completion(accepted)
            },
            queue
        )

        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let nwConnection = NWConnection(to: endpoint, using: parameters)

        lock.lock()
        if isClosed {
            lock.unlock()
            throw TVDeviceError.cancelled
        }
        if hasStarted {
            lock.unlock()
            throw TVDeviceError.connectionFailed("Connection has already been started.")
        }
        hasStarted = true
        connection = nwConnection
        lock.unlock()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let shouldCancelImmediately: Bool
                lock.lock()
                if isClosed {
                    shouldCancelImmediately = true
                } else {
                    shouldCancelImmediately = false
                    connectContinuation = continuation
                }
                lock.unlock()

                if shouldCancelImmediately {
                    continuation.resume(throwing: TVDeviceError.cancelled)
                    return
                }

                let timeoutWork = DispatchWorkItem { [weak self] in
                    self?.failAndClose(with: TVDeviceError.timeout)
                }
                lock.lock()
                connectTimeoutWorkItem = timeoutWork
                lock.unlock()
                queue.asyncAfter(deadline: .now() + max(0.5, timeout), execute: timeoutWork)

                nwConnection.stateUpdateHandler = { [weak self] state in
                    self?.handleStateUpdate(state)
                }
                nwConnection.start(queue: queue)
            }
        } onCancel: { [weak self] in
            self?.close()
        }
    }

    /// Sends an encoded frame over the active TLS stream.
    public func send(frame: Data) async throws {
        try Task.checkCancellation()

        let activeConnection: NWConnection
        lock.lock()
        if isClosed {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        guard hasConnectedOnce, let conn = connection else {
            lock.unlock()
            throw TVDeviceError.notConnected
        }
        activeConnection = conn
        lock.unlock()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            activeConnection.send(
                content: frame,
                contentContext: .defaultMessage,
                isComplete: false,
                completion: .contentProcessed { [weak self] error in
                    if let error {
                        let mapped = self?.mapError(error) ?? TVDeviceError.connectionFailed(error.localizedDescription)
                        continuation.resume(throwing: mapped)
                    } else {
                        continuation.resume()
                    }
                }
            )
        }
    }

    /// Closes the underlying connection and finishes the decoded frame stream.
    public func close() {
        let connToCancel: NWConnection?
        let pendingConnect: CheckedContinuation<Void, Error>?
        let timeoutItem: DispatchWorkItem?
        let streamToFinish: AsyncThrowingStream<Data, Error>.Continuation?

        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        connToCancel = connection
        connection = nil
        pendingConnect = connectContinuation
        connectContinuation = nil
        timeoutItem = connectTimeoutWorkItem
        connectTimeoutWorkItem = nil
        if !hasFinishedStream {
            hasFinishedStream = true
            streamToFinish = streamContinuation
        } else {
            streamToFinish = nil
        }
        streamContinuation = nil
        lock.unlock()

        timeoutItem?.cancel()
        connToCancel?.stateUpdateHandler = nil
        connToCancel?.cancel()
        pendingConnect?.resume(throwing: TVDeviceError.cancelled)
        streamToFinish?.finish()

        queue.async { [weak self] in
            self?.frameDecoder.reset()
        }
    }

    /// Returns true if the error indicates a TLS peer rejection or handshake auth failure.
    public static func isTLSAuthenticationError(_ error: Error) -> Bool {
        if let tvError = error as? TVDeviceError, tvError == .pairingRequired {
            return true
        }
        if case let NWError.tls(status) = error {
            return tlsAuthStatusCodes.contains(status)
        }
        return false
    }

    /// Returns true if the error indicates a TCP reset or broken pipe from the TV.
    public static func isConnectionResetError(_ error: Error) -> Bool {
        if case let NWError.posix(code) = error {
            return code == .ECONNRESET || code == .EPIPE || code == .ECONNABORTED
        }
        if case let NWError.tls(status) = error {
            return status == -9806 || status == -9816 // errSSLClosedAbort, errSSLClosedNoNotify
        }
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain {
            return nsError.code == Int(ECONNRESET) || nsError.code == Int(EPIPE) || nsError.code == Int(ECONNABORTED)
        }
        return false
    }

    // MARK: - Internal State & Receive Loop

    private func handleStateUpdate(_ state: NWConnection.State) {
        switch state {
        case .ready:
            let pendingConnect: CheckedContinuation<Void, Error>?
            let timeoutItem: DispatchWorkItem?

            lock.lock()
            if isClosed {
                lock.unlock()
                return
            }
            hasConnectedOnce = true
            pendingConnect = connectContinuation
            connectContinuation = nil
            timeoutItem = connectTimeoutWorkItem
            connectTimeoutWorkItem = nil
            lock.unlock()

            timeoutItem?.cancel()
            pendingConnect?.resume()
            receiveNext()

        case .waiting(let nwError):
            if let rejection = certificateRejectionReason() {
                failAndClose(with: TVDeviceError.certificateError(rejection))
                return
            }
            switch nwError {
            case .tls:
                failAndClose(with: mapError(nwError))
            case .posix(.ECONNREFUSED):
                failAndClose(with: mapError(nwError))
            case .dns(let code) where code == Self.dnsPolicyDeniedCode:
                failAndClose(with: TVDeviceError.localNetworkDenied)
            default:
                // Allow transient waiting states (e.g., first-launch Local Network alert) to resolve until timeout.
                break
            }

        case .failed(let nwError):
            failAndClose(with: mapError(nwError))

        case .cancelled:
            let pendingConnect: CheckedContinuation<Void, Error>?
            let timeoutItem: DispatchWorkItem?
            let streamToFinish: AsyncThrowingStream<Data, Error>.Continuation?

            lock.lock()
            isClosed = true
            connection = nil
            pendingConnect = connectContinuation
            connectContinuation = nil
            timeoutItem = connectTimeoutWorkItem
            connectTimeoutWorkItem = nil
            if !hasFinishedStream {
                hasFinishedStream = true
                streamToFinish = streamContinuation
            } else {
                streamToFinish = nil
            }
            streamContinuation = nil
            lock.unlock()

            timeoutItem?.cancel()
            pendingConnect?.resume(throwing: TVDeviceError.cancelled)
            streamToFinish?.finish()

        default:
            break
        }
    }

    private func receiveNext() {
        let activeConnection: NWConnection
        lock.lock()
        guard !isClosed, let conn = connection else {
            lock.unlock()
            return
        }
        activeConnection = conn
        lock.unlock()

        activeConnection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if let data, !data.isEmpty {
                let decodedFrames = self.frameDecoder.append(data)
                let continuation = self.activeStreamContinuation()
                for frame in decodedFrames {
                    continuation?.yield(frame)
                }
            }

            if let error {
                if self.isAlreadyClosed() {
                    self.finishStream(error: nil)
                } else {
                    let mapped = self.mapError(error)
                    self.failAndClose(with: mapped)
                }
                return
            }

            if isComplete {
                self.close()
                return
            }

            self.receiveNext()
        }
    }

    private func failAndClose(with error: Error) {
        let connToCancel: NWConnection?
        let pendingConnect: CheckedContinuation<Void, Error>?
        let timeoutItem: DispatchWorkItem?
        let streamToFinish: AsyncThrowingStream<Data, Error>.Continuation?

        lock.lock()
        let hadFinishedStream = hasFinishedStream
        isClosed = true
        connToCancel = connection
        connection = nil
        pendingConnect = connectContinuation
        connectContinuation = nil
        timeoutItem = connectTimeoutWorkItem
        connectTimeoutWorkItem = nil
        if !hadFinishedStream {
            hasFinishedStream = true
            streamToFinish = streamContinuation
        } else {
            streamToFinish = nil
        }
        streamContinuation = nil
        lock.unlock()

        timeoutItem?.cancel()
        connToCancel?.stateUpdateHandler = nil
        connToCancel?.cancel()

        if let pendingConnect {
            pendingConnect.resume(throwing: error)
            streamToFinish?.finish()
        } else {
            streamToFinish?.finish(throwing: error)
        }
    }

    private func finishStream(error: Error?) {
        let streamToFinish: AsyncThrowingStream<Data, Error>.Continuation?
        lock.lock()
        if !hasFinishedStream {
            hasFinishedStream = true
            streamToFinish = streamContinuation
        } else {
            streamToFinish = nil
        }
        streamContinuation = nil
        lock.unlock()

        if let error {
            streamToFinish?.finish(throwing: error)
        } else {
            streamToFinish?.finish()
        }
    }

    private func mapError(_ error: Error) -> Error {
        if let rejection = certificateRejectionReason() {
            return TVDeviceError.certificateError(rejection)
        }
        if let tvError = error as? TVDeviceError {
            return tvError
        }
        if let nwError = error as? NWError {
            switch nwError {
            case .tls(let status):
                if treatTLSAlertAsPairingRequired && Self.tlsAuthStatusCodes.contains(status) {
                    return TVDeviceError.pairingRequired
                }
                return TVDeviceError.connectionFailed("TLS handshake failed (code \(status)).")
            case .posix(let code):
                switch code {
                case .ECONNREFUSED:
                    return TVDeviceError.connectionFailed("Connection refused by TV on port \(port).")
                case .ECONNRESET:
                    if treatTLSAlertAsPairingRequired && !wasConnectedOnce() {
                        return TVDeviceError.pairingRequired
                    }
                    return TVDeviceError.connectionFailed("Connection was reset by the TV.")
                case .EPIPE:
                    return TVDeviceError.connectionFailed("Connection to the TV was interrupted.")
                case .ETIMEDOUT:
                    return TVDeviceError.timeout
                case .EPERM:
                    return TVDeviceError.localNetworkDenied
                default:
                    return TVDeviceError.connectionFailed(nwError.localizedDescription)
                }
            case .dns(let code):
                if code == Self.dnsPolicyDeniedCode {
                    return TVDeviceError.localNetworkDenied
                }
                return TVDeviceError.connectionFailed("Network lookup failed (code \(code)).")
            @unknown default:
                return TVDeviceError.connectionFailed(nwError.localizedDescription)
            }
        }
        return TVDeviceError.connectionFailed(error.localizedDescription)
    }

    private func storeServerCertificateDER(_ data: Data) {
        lock.lock()
        _serverCertificateDER = data
        lock.unlock()
    }

    private func recordCertificateRejection(reason: String) {
        lock.lock()
        _certificateRejectionReason = reason
        lock.unlock()
    }

    private func certificateRejectionReason() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return _certificateRejectionReason
    }

    private func activeStreamContinuation() -> AsyncThrowingStream<Data, Error>.Continuation? {
        lock.lock()
        defer { lock.unlock() }
        return hasFinishedStream ? nil : streamContinuation
    }

    private func isAlreadyClosed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isClosed
    }

    private func wasConnectedOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return hasConnectedOnce
    }
}
#endif
