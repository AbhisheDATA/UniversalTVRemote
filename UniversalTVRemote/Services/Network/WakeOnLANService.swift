import Foundation
#if canImport(Network)
import Network
#endif

/// Sends Wake-on-LAN UDP magic packets to wake sleeping Samsung and Android TVs.
public struct WakeOnLANService: WakeOnLANProviding, Sendable {
    public static let magicPacketLength = 102
    public static let defaultPorts: [UInt16] = [9, 7]
    public static let defaultBurstCount = 3
    private static let burstIntervalNanoseconds: UInt64 = 120_000_000
    private static let sendTimeoutSeconds: TimeInterval = 1.5

    public init() {}

    /// Builds a standard 102-byte Wake-on-LAN magic packet:
    /// 6 bytes of `0xFF` followed by 16 repetitions of the 6-byte MAC address.
    public static func buildMagicPacket(macAddress: String) throws -> Data {
        guard let normalized = TVInputValidator.normalizeMacAddress(macAddress) else {
            throw TVDeviceError.invalidMacAddress(macAddress)
        }

        let octets = normalized.split(separator: ":")
        guard octets.count == 6 else {
            throw TVDeviceError.invalidMacAddress(macAddress)
        }

        var macBytes: [UInt8] = []
        macBytes.reserveCapacity(6)
        for octet in octets {
            guard let byte = UInt8(octet, radix: 16) else {
                throw TVDeviceError.invalidMacAddress(macAddress)
            }
            macBytes.append(byte)
        }

        var packet = Data(capacity: magicPacketLength)
        packet.append(contentsOf: repeatElement(UInt8(0xFF), count: 6))
        for _ in 0..<16 {
            packet.append(contentsOf: macBytes)
        }
        return packet
    }

    /// Computes deduplicated UDP broadcast target addresses.
    /// Includes the inferred `/24` subnet broadcast if `hostHint` is a valid IPv4 address,
    /// followed by the global limited broadcast address `255.255.255.255`.
    public static func broadcastAddresses(for hostHint: String?) -> [String] {
        var targets: [String] = []
        if let rawHint = hostHint?.trimmingCharacters(in: .whitespacesAndNewlines),
           TVInputValidator.isValidIPv4(rawHint) {
            let parts = rawHint.split(separator: ".")
            if parts.count == 4 {
                let subnetBroadcast = "\(parts[0]).\(parts[1]).\(parts[2]).255"
                if subnetBroadcast != "255.255.255.255" {
                    targets.append(subnetBroadcast)
                }
            }
        }
        targets.append("255.255.255.255")
        return targets
    }

    /// Sends 3 spaced bursts of magic packets over UDP ports 9 and 7 to subnet and global broadcast addresses.
    public func wake(macAddress: String, hostHint: String?) async throws {
        let packet = try Self.buildMagicPacket(macAddress: macAddress)
        let targets = Self.broadcastAddresses(for: hostHint)

        #if canImport(Network)
        var succeededCount = 0
        var lastError: Error?

        for burstIndex in 0..<Self.defaultBurstCount {
            try Task.checkCancellation()

            for target in targets {
                for port in Self.defaultPorts {
                    try Task.checkCancellation()
                    do {
                        try await Self.sendUDP(packet: packet, to: target, port: port)
                        succeededCount += 1
                    } catch TVDeviceError.localNetworkDenied {
                        throw TVDeviceError.localNetworkDenied
                    } catch TVDeviceError.cancelled {
                        throw TVDeviceError.cancelled
                    } catch is CancellationError {
                        throw TVDeviceError.cancelled
                    } catch {
                        lastError = error
                    }
                }
            }

            if burstIndex < Self.defaultBurstCount - 1 {
                do {
                    try await Task.sleep(nanoseconds: Self.burstIntervalNanoseconds)
                } catch {
                    throw TVDeviceError.cancelled
                }
            }
        }

        if succeededCount == 0 {
            throw lastError ?? TVDeviceError.connectionFailed("Failed to send Wake-on-LAN magic packet.")
        }
        #else
        throw TVDeviceError.connectionFailed("Wake-on-LAN requires Network.framework on Apple platforms.")
        #endif
    }

    #if canImport(Network)
    private static func sendUDP(packet: Data, to address: String, port: UInt16) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw TVDeviceError.connectionFailed("Invalid UDP port \(port).")
        }

        let host = NWEndpoint.Host(address)
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true

        let connection = NWConnection(host: host, port: nwPort, using: parameters)
        let queue = DispatchQueue(label: "com.universaltvremote.wol.\(address).\(port)")
        let stateBox = SendStateBox(connection: connection)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                    guard stateBox.tryFinish() else { return }
                    stateBox.cancelTimeout()
                    connection.cancel()
                    switch result {
                    case .success:
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                let timeoutItem = DispatchWorkItem {
                    finish(.failure(TVDeviceError.timeout))
                }
                stateBox.setTimeout(timeoutItem)
                queue.asyncAfter(deadline: .now() + sendTimeoutSeconds, execute: timeoutItem)

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: packet, completion: .contentProcessed { error in
                            if let error {
                                if isLocalNetworkDenied(error) {
                                    finish(.failure(TVDeviceError.localNetworkDenied))
                                } else {
                                    finish(.failure(TVDeviceError.connectionFailed(error.localizedDescription)))
                                }
                            } else {
                                finish(.success(()))
                            }
                        })
                    case .waiting(let error):
                        if isLocalNetworkDenied(error) {
                            finish(.failure(TVDeviceError.localNetworkDenied))
                        }
                    case .failed(let error):
                        if isLocalNetworkDenied(error) {
                            finish(.failure(TVDeviceError.localNetworkDenied))
                        } else {
                            finish(.failure(TVDeviceError.connectionFailed(error.localizedDescription)))
                        }
                    case .cancelled:
                        finish(.failure(TVDeviceError.cancelled))
                    default:
                        break
                    }
                }

                if stateBox.isCancelled {
                    finish(.failure(TVDeviceError.cancelled))
                    return
                }

                connection.start(queue: queue)
            }
        } onCancel: {
            stateBox.markCancelled()
            connection.cancel()
        }
    }

    private static func isLocalNetworkDenied(_ error: NWError) -> Bool {
        switch error {
        case .posix(let code):
            return code == .EPERM || code == .EACCES
        case .dns(let code):
            return code == -65570
        default:
            return false
        }
    }

    private final class SendStateBox: @unchecked Sendable {
        private let lock = NSLock()
        private let connection: NWConnection
        private var finished = false
        private var cancelled = false
        private var timeoutItem: DispatchWorkItem?

        init(connection: NWConnection) {
            self.connection = connection
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock()
            if finished || cancelled {
                lock.unlock()
                item.cancel()
                return
            }
            timeoutItem = item
            lock.unlock()
        }

        func cancelTimeout() {
            lock.lock()
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
        }

        func tryFinish() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if finished { return false }
            finished = true
            return true
        }

        func markCancelled() {
            lock.lock()
            cancelled = true
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
            connection.cancel()
        }
    }
    #endif
}
