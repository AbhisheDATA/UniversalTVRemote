import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Discovers Samsung Tizen TVs over UDP SSDP multicast (`239.255.255.250:1900`)
/// using a standard POSIX UDP socket (avoiding iOS's restricted multicast entitlement)
/// and confirms each responder via Samsung's HTTP `:8001/api/v2/` endpoint.
public final class SSDPDiscoveryService: @unchecked Sendable {
    public static let multicastAddress = "239.255.255.250"
    public static let multicastPort: UInt16 = 1900
    public static let searchTargets: [String] = [
        "urn:samsung.com:device:RemoteControlReceiver:1",
        "urn:dial-multiscreen-org:service:dial:1",
        "urn:schemas-upnp-org:device:MediaRenderer:1"
    ]

    public let discoveredDevices: AsyncStream<TVDevice>

    public var onPermissionDenied: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onPermissionDenied
        }
        set {
            lock.lock()
            _onPermissionDenied = newValue
            lock.unlock()
        }
    }

    public var isLocalNetworkDenied: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isLocalNetworkDenied
    }

    private let continuation: AsyncStream<TVDevice>.Continuation?
    private let probeService: ManualIPProbeService
    private let socketQueue = DispatchQueue(label: "com.universaltvremote.ssdp", qos: .userInitiated)
    private let lock = NSLock()

    private var isScanning = false
    private var scanGeneration: UInt64 = 0
    private var probedHosts: Set<String> = []
    private var probeTasks: [UUID: Task<Void, Never>] = [:]
    private var _isLocalNetworkDenied = false
    private var _onPermissionDenied: (@Sendable () -> Void)?

    public init(probeService: ManualIPProbeService = ManualIPProbeService()) {
        self.probeService = probeService
        var captured: AsyncStream<TVDevice>.Continuation?
        self.discoveredDevices = AsyncStream<TVDevice> { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    deinit {
        stopScanning()
        continuation?.finish()
    }

    /// Starts multicast M-SEARCH discovery on a background serial queue.
    public func startScanning() {
        let generation: UInt64
        let tasksToCancel: [Task<Void, Never>]

        lock.lock()
        scanGeneration &+= 1
        generation = scanGeneration
        isScanning = true
        probedHosts.removeAll()
        _isLocalNetworkDenied = false
        tasksToCancel = Array(probeTasks.values)
        probeTasks.removeAll()
        lock.unlock()

        for task in tasksToCancel {
            task.cancel()
        }

        socketQueue.async { [weak self] in
            self?.runScanLoop(generation: generation)
        }
    }

    /// Stops scanning and cancels any pending Samsung HTTP confirmation probes.
    public func stopScanning() {
        let tasksToCancel: [Task<Void, Never>]

        lock.lock()
        isScanning = false
        scanGeneration &+= 1
        tasksToCancel = Array(probeTasks.values)
        probeTasks.removeAll()
        lock.unlock()

        for task in tasksToCancel {
            task.cancel()
        }
    }

    // MARK: - Pure SSDP Formatting & Parsing Helpers

    /// Builds an SSDP `M-SEARCH` request packet with strict CRLF line endings.
    public static func buildMSearchMessage(searchTarget: String) -> String {
        return [
            "M-SEARCH * HTTP/1.1",
            "HOST: \(multicastAddress):\(multicastPort)",
            "MAN: \"ssdp:discover\"",
            "MX: 2",
            "ST: \(searchTarget)",
            "USER-AGENT: iOS/16.0 UPnP/1.1 UniversalTVRemote/1.0",
            "",
            ""
        ].joined(separator: "\r\n")
    }

    /// Parses uppercase HTTP/SSDP headers from a `200 OK` response or `NOTIFY` announcement.
    /// Returns an empty dictionary for echoed `M-SEARCH` requests or malformed packets.
    public static func parseHeaders(from rawResponse: String) -> [String: String] {
        let normalized = rawResponse.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        guard let startLine = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !startLine.isEmpty else {
            return [:]
        }

        let upperStart = startLine.uppercased()
        let isValidResponse = upperStart.hasPrefix("HTTP/") && upperStart.contains("200")
        let isNotify = upperStart.hasPrefix("NOTIFY ")
        guard isValidResponse || isNotify else {
            return [:]
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let colonIndex = trimmed.firstIndex(of: ":") else {
                continue
            }
            let key = trimmed[..<colonIndex].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let valueStart = trimmed.index(after: colonIndex)
            let value = trimmed[valueStart...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && !value.isEmpty {
                headers[key] = value
            }
        }
        return headers
    }

    /// Extracts and validates an IPv4 host from an SSDP `LOCATION` URL string.
    public static func extractIPv4Host(from location: String) -> String? {
        guard let url = URL(string: location.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host,
              TVInputValidator.isValidIPv4(host),
              host != "0.0.0.0",
              host != "127.0.0.1" else {
            return nil
        }
        return host
    }

    /// Determines whether an SSDP responder is worth probing against Samsung's `/api/v2/` endpoint.
    public static func shouldProbe(headers: [String: String]) -> Bool {
        let st = (headers["ST"] ?? headers["NT"] ?? "").lowercased()
        let server = (headers["SERVER"] ?? "").lowercased()
        let usn = (headers["USN"] ?? "").lowercased()

        if st.contains("samsung") || server.contains("samsung") || server.contains("tizen") || usn.contains("samsung") {
            return true
        }
        if st.contains("dial-multiscreen-org") || st.contains("mediarenderer") {
            return true
        }
        return headers["LOCATION"] != nil
    }

    // MARK: - POSIX UDP Socket Loop

    private func runScanLoop(generation: UInt64) {
        guard isGenerationActive(generation) else { return }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            let err = errno
            if err == EPERM || err == EACCES {
                handlePermissionDenied(generation: generation)
            }
            return
        }
        defer {
            _ = close(fd)
        }

        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var ttl: UInt8 = 4
        _ = setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))

        var receiveTimeout = timeval(tv_sec: 0, tv_usec: 500_000)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout, socklen_t(MemoryLayout<timeval>.size))

        var localAddr = sockaddr_in()
        localAddr.sin_family = sa_family_t(AF_INET)
        localAddr.sin_port = 0
        localAddr.sin_addr.s_addr = 0

        let bindResult = withUnsafePointer(to: &localAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                bind(fd, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let err = errno
            if err == EPERM || err == EACCES {
                handlePermissionDenied(generation: generation)
            }
            return
        }

        var destAddr = sockaddr_in()
        destAddr.sin_family = sa_family_t(AF_INET)
        destAddr.sin_port = Self.multicastPort.bigEndian
        let ptonResult = Self.multicastAddress.withCString { cString in
            inet_pton(AF_INET, cString, &destAddr.sin_addr)
        }
        guard ptonResult == 1 else { return }

        let payloads: [Data] = Self.searchTargets.compactMap { target in
            Self.buildMSearchMessage(searchTarget: target).data(using: .utf8)
        }
        guard !payloads.isEmpty else { return }

        if !sendMSearchBurst(fd: fd, payloads: payloads, destination: &destAddr, generation: generation) {
            return
        }

        let startTime = Date().timeIntervalSinceReferenceDate
        var nextBurstTime = startTime + 1.5
        var burstCount = 1
        var buffer = [UInt8](repeating: 0, count: 4096)

        while isGenerationActive(generation) {
            let now = Date().timeIntervalSinceReferenceDate
            if now >= nextBurstTime {
                if !sendMSearchBurst(fd: fd, payloads: payloads, destination: &destAddr, generation: generation) {
                    return
                }
                burstCount += 1
                nextBurstTime = now + (burstCount == 2 ? 2.5 : 6.0)
            }

            var senderAddr = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let bytesRead = withUnsafeMutablePointer(to: &senderAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                    recvfrom(fd, &buffer, buffer.count, 0, sockaddrPtr, &senderLen)
                }
            }

            if bytesRead > 0 {
                let data = Data(bytes: buffer, count: bytesRead)
                let rawText = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                let headers = Self.parseHeaders(from: rawText)
                guard !headers.isEmpty, Self.shouldProbe(headers: headers) else {
                    continue
                }

                let locationHost = headers["LOCATION"].flatMap { Self.extractIPv4Host(from: $0) }
                let senderHost = Self.extractIPv4(from: senderAddr)
                guard let host = locationHost ?? senderHost,
                      host != "0.0.0.0",
                      host != "127.0.0.1" else {
                    continue
                }

                scheduleProbeIfNeeded(host: host, generation: generation)
            } else if bytesRead < 0 {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                    continue
                }
                if err == EPERM || err == EACCES {
                    handlePermissionDenied(generation: generation)
                }
                return
            }
        }
    }

    private func sendMSearchBurst(
        fd: Int32,
        payloads: [Data],
        destination: inout sockaddr_in,
        generation: UInt64
    ) -> Bool {
        for payload in payloads {
            guard isGenerationActive(generation) else { return false }

            let sent = payload.withUnsafeBytes { rawBuffer -> Int in
                guard let baseAddress = rawBuffer.baseAddress else { return -1 }
                return withUnsafePointer(to: &destination) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
                        sendto(fd, baseAddress, rawBuffer.count, 0, sockaddrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }

            if sent < 0 {
                let err = errno
                if err == EPERM || err == EACCES {
                    handlePermissionDenied(generation: generation)
                    return false
                }
            }
        }
        return true
    }

    private func scheduleProbeIfNeeded(host: String, generation: UInt64) {
        let taskId = UUID()
        let shouldStart: Bool

        lock.lock()
        if scanGeneration != generation || !isScanning || probedHosts.contains(host) {
            shouldStart = false
        } else {
            probedHosts.insert(host)
            shouldStart = true
        }
        lock.unlock()

        guard shouldStart else { return }

        let probeService = self.probeService
        let task = Task { [weak self] in
            defer {
                self?.removeProbeTask(id: taskId)
            }

            do {
                let device = try await probeService.probeSamsung(host: host)
                guard !Task.isCancelled, let self, self.isGenerationActive(generation) else {
                    return
                }
                self.continuation?.yield(device)
            } catch TVDeviceError.localNetworkDenied {
                self?.handlePermissionDenied(generation: generation)
            } catch {
                // Non-Samsung responder or temporarily unreachable HTTP :8001 endpoint.
            }
        }

        lock.lock()
        if scanGeneration == generation && isScanning {
            probeTasks[taskId] = task
        } else {
            lock.unlock()
            task.cancel()
            return
        }
        lock.unlock()
    }

    private func removeProbeTask(id: UUID) {
        lock.lock()
        probeTasks.removeValue(forKey: id)
        lock.unlock()
    }

    private func isGenerationActive(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isScanning && scanGeneration == generation
    }

    private func handlePermissionDenied(generation: UInt64) {
        let callback: (@Sendable () -> Void)?
        let tasksToCancel: [Task<Void, Never>]

        lock.lock()
        guard scanGeneration == generation else {
            lock.unlock()
            return
        }
        _isLocalNetworkDenied = true
        isScanning = false
        scanGeneration &+= 1
        callback = _onPermissionDenied
        tasksToCancel = Array(probeTasks.values)
        probeTasks.removeAll()
        lock.unlock()

        for task in tasksToCancel {
            task.cancel()
        }
        callback?()
    }

    private static func extractIPv4(from address: sockaddr_in) -> String? {
        var ipBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var addrCopy = address.sin_addr
        guard inet_ntop(AF_INET, &addrCopy, &ipBuffer, socklen_t(ipBuffer.count)) != nil else {
            return nil
        }
        let host = String(cString: ipBuffer)
        return TVInputValidator.isValidIPv4(host) ? host : nil
    }
}
