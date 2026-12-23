import Foundation
import Darwin

private struct SocketError: Error {
    let message: String
}

/// Simple O(1)-consume byte queue to avoid O(N) front-removal memmoves.
private final class ByteQueue {
    private var storage = Data()
    private var head = 0

    var count: Int { storage.count - head }
    var isEmpty: Bool { count == 0 }

    func append(_ bytes: UnsafeRawPointer, length: Int) {
        if head > 0 && head == storage.count {
            storage.removeAll(keepingCapacity: true)
            head = 0
        }
        storage.append(bytes.assumingMemoryBound(to: UInt8.self), count: length)
    }

    func withReadableBytes<R>(_ body: (UnsafeRawPointer, Int) -> R) -> R {
        let len = count
        return storage.withUnsafeBytes { raw in
            body(raw.baseAddress!.advanced(by: head), len)
        }
    }

    func consume(_ n: Int) {
        head += n
        if head >= storage.count {
            storage.removeAll(keepingCapacity: true)
            head = 0
        } else if head >= 32768 && head * 2 >= storage.count {
            storage.removeSubrange(0..<head)
            head = 0
        }
    }

    func clear() {
        storage.removeAll(keepingCapacity: false)
        head = 0
    }
}

/// Configures a socket for non-blocking, low-latency, leak-resistant forwarding on macOS.
private func configureClientSocket(_ fd: Int32) {
    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }
    var yes: Int32 = 1
    _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &yes, socklen_t(MemoryLayout<Int32>.size))

    // Detect silently dropped peers (e.g. Wi-Fi change, sleep/wake) instead of leaking forever.
    var keepIdle: Int32 = 60
    var keepIntvl: Int32 = 10
    var keepCnt: Int32 = 3
    _ = setsockopt(fd, IPPROTO_TCP, TCP_KEEPALIVE, &keepIdle, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &keepIntvl, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(fd, IPPROTO_TCP, TCP_KEEPCNT, &keepCnt, socklen_t(MemoryLayout<Int32>.size))
}

/// Strict single-owner wrapper around a non-blocking FD and its kqueue DispatchSources.
/// All methods MUST be called on the same serial ioQueue.
/// Guarantees Darwin.close(fd) is called strictly ONCE after all DispatchSources cancel.
private final class ManagedSocket {
    let fd: Int32
    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var readResumed = false
    private var writeResumed = false
    private var pendingCancels = 0
    private var closed = false
    private var fdClosed = false

    init(fd: Int32) {
        self.fd = fd
        configureClientSocket(fd)
    }

    var isClosed: Bool { closed }

    func installRead(queue: DispatchQueue, handler: @escaping () -> Void) {
        guard !closed, readSource == nil else { return }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        pendingCancels += 1
        src.setEventHandler(handler: handler)
        // Strong capture of self in cancelHandler ensures onSourceCancelled runs even if
        // the bridge drops its reference to ManagedSocket during close(); DispatchSource
        // releases its cancelHandler once cancellation completes (no retain cycle).
        src.setCancelHandler {
            self.onSourceCancelled()
        }
        readSource = src
        readResumed = false
    }

    func installWrite(queue: DispatchQueue, handler: @escaping () -> Void) {
        guard !closed, writeSource == nil else { return }
        let src = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
        pendingCancels += 1
        src.setEventHandler(handler: handler)
        src.setCancelHandler {
            self.onSourceCancelled()
        }
        writeSource = src
        writeResumed = false
    }

    func setReadEnabled(_ enabled: Bool) {
        guard !closed, let src = readSource else { return }
        if enabled && !readResumed {
            src.resume()
            readResumed = true
        } else if !enabled && readResumed {
            src.suspend()
            readResumed = false
        }
    }

    func setWriteEnabled(_ enabled: Bool) {
        guard !closed, let src = writeSource else { return }
        if enabled && !writeResumed {
            src.resume()
            writeResumed = true
        } else if !enabled && writeResumed {
            src.suspend()
            writeResumed = false
        }
    }

    func shutdownWrite() {
        guard !closed else { return }
        _ = Darwin.shutdown(fd, SHUT_WR)
    }

    func close() {
        guard !closed else { return }
        closed = true
        _ = Darwin.shutdown(fd, SHUT_RDWR)

        if pendingCancels == 0 {
            closeFdOnce()
            return
        }

        if let rs = readSource {
            readSource = nil
            if !readResumed {
                rs.resume()
                readResumed = true
            }
            rs.cancel()
        }
        if let ws = writeSource {
            writeSource = nil
            if !writeResumed {
                ws.resume()
                writeResumed = true
            }
            ws.cancel()
        }
    }

    private func onSourceCancelled() {
        pendingCancels -= 1
        if pendingCancels <= 0 {
            closeFdOnce()
        }
    }

    private func closeFdOnce() {
        guard !fdClosed else { return }
        fdClosed = true
        Darwin.close(fd)
    }

    deinit {
        if !fdClosed && pendingCancels == 0 {
            Darwin.close(fd)
        }
    }
}

private struct ResolvedEndpoint {
    let family: Int32
    let socktype: Int32
    let proto: Int32
    let storage: sockaddr_storage
    let length: socklen_t
}

/// Event-driven bidirectional TCP bridge (client <-> target) running entirely on ioQueue.
/// Uses 0 dedicated threads per connection, supports backpressure, connect timeout, and half-close timeout.
private final class TcpBridge {
    private static let maxBufferSize = 65536
    private static let connectTimeoutSec: Double = 10.0
    private static let halfCloseGraceSec: Double = 5.0

    let id: UInt64
    let connectedAt = Date()
    private let ioQueue: DispatchQueue
    private let dnsQueue: DispatchQueue
    private let remoteAddr: String
    private let targetHost: String
    private let targetPort: Int
    private let onBytesIn: (Int64) -> Void
    private let onBytesOut: (Int64) -> Void
    private let onErrorLog: (String) -> Void
    private let onClosed: (UInt64) -> Void

    private let clientSock: ManagedSocket
    private var targetSock: ManagedSocket?

    private var endpoints: [ResolvedEndpoint] = []
    private var nextEndpointIdx = 0
    private var lastConnectErr: Int32 = ECONNREFUSED

    private let c2tBuf = ByteQueue()
    private let t2cBuf = ByteQueue()
    private var connBytesIn: Int64 = 0
    private var connBytesOut: Int64 = 0
    private var clientReadEOF = false
    private var targetReadEOF = false
    private var clientWriteShutdown = false
    private var targetWriteShutdown = false

    private var connectTimer: DispatchSourceTimer?
    private var halfCloseTimer: DispatchSourceTimer?
    private var isConnected = false
    private var isClosed = false

    func snapshot(ruleId: String, ruleName: String) -> ConnectionSnapshot {
        let stateStr: String
        if !isConnected {
            stateStr = "连接中"
        } else if clientReadEOF || targetReadEOF {
            stateStr = "关闭中"
        } else {
            stateStr = "已连接"
        }
        return ConnectionSnapshot(
            id: id,
            ruleId: ruleId,
            ruleName: ruleName,
            isSsh: false,
            clientAddress: remoteAddr,
            targetAddress: "\(targetHost):\(targetPort)",
            state: stateStr,
            connectedAt: connectedAt,
            bytesIn: connBytesIn,
            bytesOut: connBytesOut,
            canCloseIndividually: true
        )
    }

    init(
        id: UInt64,
        clientFd: Int32,
        remoteAddr: String,
        targetHost: String,
        targetPort: Int,
        ioQueue: DispatchQueue,
        dnsQueue: DispatchQueue,
        onBytesIn: @escaping (Int64) -> Void,
        onBytesOut: @escaping (Int64) -> Void,
        onErrorLog: @escaping (String) -> Void,
        onClosed: @escaping (UInt64) -> Void
    ) {
        self.id = id
        self.clientSock = ManagedSocket(fd: clientFd)
        self.remoteAddr = remoteAddr
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.ioQueue = ioQueue
        self.dnsQueue = dnsQueue
        self.onBytesIn = onBytesIn
        self.onBytesOut = onBytesOut
        self.onErrorLog = onErrorLog
        self.onClosed = onClosed
    }

    func start() {
        startConnectTimer()

        // Monitor client early disconnect while target is resolving/connecting
        clientSock.installRead(queue: ioQueue) { [weak self] in
            self?.handleClientReadable()
        }
        clientSock.installWrite(queue: ioQueue) { [weak self] in
            self?.flushTargetToClient()
        }
        clientSock.setReadEnabled(true)

        // Fast path for numeric IPv4/IPv6 targets (zero DNS thread hop)
        if let direct = Self.parseNumericEndpoint(host: targetHost, port: targetPort) {
            endpoints = [direct]
            nextEndpointIdx = 0
            tryNextConnect()
            return
        }

        let host = targetHost
        let port = targetPort
        dnsQueue.async { [weak self] in
            let resolved = Self.resolveHostname(host: host, port: port)
            guard let self = self else { return }
            self.ioQueue.async {
                guard !self.isClosed else { return }
                switch resolved {
                case .failure(let err):
                    self.onErrorLog("[\(self.remoteAddr)] 转发连接错误 (\(host):\(port)): \(err.message)")
                    self.close()
                case .success(let list):
                    self.endpoints = list
                    self.nextEndpointIdx = 0
                    self.tryNextConnect()
                }
            }
        }
    }

    private func startConnectTimer() {
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + Self.connectTimeoutSec)
        timer.setEventHandler { [weak self] in
            guard let self = self, !self.isClosed, !self.isConnected else { return }
            self.onErrorLog("[\(self.remoteAddr)] 转发连接超时 (\(self.targetHost):\(self.targetPort))")
            self.close()
        }
        connectTimer = timer
        timer.resume()
    }

    private func cancelConnectTimer() {
        connectTimer?.cancel()
        connectTimer = nil
    }

    private func startHalfCloseTimerIfNeeded() {
        guard !isClosed, halfCloseTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now() + Self.halfCloseGraceSec)
        timer.setEventHandler { [weak self] in
            self?.close()
        }
        halfCloseTimer = timer
        timer.resume()
    }

    private func cancelHalfCloseTimer() {
        halfCloseTimer?.cancel()
        halfCloseTimer = nil
    }

    private func tryNextConnect() {
        guard !isClosed else { return }

        targetSock?.close()
        targetSock = nil

        while nextEndpointIdx < endpoints.count {
            let ep = endpoints[nextEndpointIdx]
            nextEndpointIdx += 1

            let fd = Darwin.socket(ep.family, ep.socktype, ep.proto)
            if fd < 0 {
                lastConnectErr = errno
                continue
            }

            let sock = ManagedSocket(fd: fd)
            var storage = ep.storage
            let rc = withUnsafePointer(to: &storage) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.connect(fd, sa, ep.length)
                }
            }

            if rc == 0 {
                targetSock = sock
                onTargetConnected()
                return
            }

            let err = errno
            if err == EINPROGRESS {
                targetSock = sock
                sock.installWrite(queue: ioQueue) { [weak self, weak sock] in
                    guard let self = self, let sock = sock else { return }
                    self.handleTargetWritable(sock)
                }
                sock.setWriteEnabled(true)
                return
            }

            lastConnectErr = err
            sock.close()
        }

        onErrorLog("[\(remoteAddr)] 转发连接错误 (\(targetHost):\(targetPort)): \(String(cString: strerror(lastConnectErr)))")
        close()
    }

    private func handleTargetWritable(_ sock: ManagedSocket) {
        guard !isClosed, targetSock === sock else { return }
        if !isConnected {
            onConnectWritable(sock)
        } else {
            flushClientToTarget()
        }
    }

    private func onConnectWritable(_ sock: ManagedSocket) {
        sock.setWriteEnabled(false)
        var soErr: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        if getsockopt(sock.fd, SOL_SOCKET, SO_ERROR, &soErr, &len) != 0 {
            soErr = errno
        }
        if soErr != 0 {
            lastConnectErr = soErr
            tryNextConnect()
            return
        }
        onTargetConnected()
    }

    private func onTargetConnected() {
        guard !isClosed, let tSock = targetSock else { return }
        isConnected = true
        cancelConnectTimer()

        tSock.installRead(queue: ioQueue) { [weak self] in
            self?.handleTargetReadable()
        }
        tSock.installWrite(queue: ioQueue) { [weak self, weak tSock] in
            guard let self = self, let tSock = tSock else { return }
            self.handleTargetWritable(tSock)
        }

        clientSock.setReadEnabled(true)
        tSock.setReadEnabled(true)
    }

    private func handleClientReadable() {
        guard !isClosed, !clientReadEOF else { return }
        if !isConnected {
            // Peek to detect client disconnect while target connect is still in flight
            var b: UInt8 = 0
            let n = Darwin.recv(clientSock.fd, &b, 1, MSG_PEEK)
            if n == 0 {
                close()
            } else if n > 0 {
                // Early client data arrived; pause reading until target connects (avoid kqueue spin)
                clientSock.setReadEnabled(false)
            } else {
                let err = errno
                if err != EAGAIN && err != EWOULDBLOCK && err != EINTR {
                    close()
                }
            }
            return
        }
        var temp = [UInt8](repeating: 0, count: 16384)
        while !isClosed && !clientReadEOF && c2tBuf.count < Self.maxBufferSize {
            let n = temp.withUnsafeMutableBytes { buf in
                Darwin.recv(clientSock.fd, buf.baseAddress, buf.count, 0)
            }
            if n > 0 {
                temp.withUnsafeBytes { raw in
                    c2tBuf.append(raw.baseAddress!, length: n)
                }
                connBytesIn += Int64(n)
                onBytesIn(Int64(n))
                flushClientToTarget()
            } else if n == 0 {
                clientReadEOF = true
                clientSock.setReadEnabled(false)
                flushClientToTarget()
                checkTeardown()
                return
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { break }
                close()
                return
            }
        }
        if !isClosed && !clientReadEOF && c2tBuf.count >= Self.maxBufferSize {
            clientSock.setReadEnabled(false)
            targetSock?.setWriteEnabled(true)
        }
    }

    private func handleTargetReadable() {
        guard !isClosed, !targetReadEOF, let tSock = targetSock else { return }
        var temp = [UInt8](repeating: 0, count: 16384)
        while !isClosed && !targetReadEOF && t2cBuf.count < Self.maxBufferSize {
            let n = temp.withUnsafeMutableBytes { buf in
                Darwin.recv(tSock.fd, buf.baseAddress, buf.count, 0)
            }
            if n > 0 {
                temp.withUnsafeBytes { raw in
                    t2cBuf.append(raw.baseAddress!, length: n)
                }
                connBytesOut += Int64(n)
                onBytesOut(Int64(n))
                flushTargetToClient()
            } else if n == 0 {
                targetReadEOF = true
                tSock.setReadEnabled(false)
                flushTargetToClient()
                checkTeardown()
                return
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { break }
                close()
                return
            }
        }
        if !isClosed && !targetReadEOF && t2cBuf.count >= Self.maxBufferSize {
            tSock.setReadEnabled(false)
            clientSock.setWriteEnabled(true)
        }
    }

    private func flushClientToTarget() {
        guard !isClosed, let tSock = targetSock else { return }
        while !c2tBuf.isEmpty {
            let sent = c2tBuf.withReadableBytes { ptr, len in
                Darwin.send(tSock.fd, ptr, len, 0)
            }
            if sent > 0 {
                c2tBuf.consume(sent)
            } else if sent < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    tSock.setWriteEnabled(true)
                    return
                }
                close()
                return
            } else {
                close()
                return
            }
        }

        tSock.setWriteEnabled(false)
        if clientReadEOF {
            if !targetWriteShutdown {
                targetWriteShutdown = true
                tSock.shutdownWrite()
            }
            checkTeardown()
        } else {
            clientSock.setReadEnabled(true)
        }
    }

    private func flushTargetToClient() {
        guard !isClosed else { return }
        while !t2cBuf.isEmpty {
            let sent = t2cBuf.withReadableBytes { ptr, len in
                Darwin.send(clientSock.fd, ptr, len, 0)
            }
            if sent > 0 {
                t2cBuf.consume(sent)
            } else if sent < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    clientSock.setWriteEnabled(true)
                    return
                }
                close()
                return
            } else {
                close()
                return
            }
        }

        clientSock.setWriteEnabled(false)
        if targetReadEOF {
            if !clientWriteShutdown {
                clientWriteShutdown = true
                clientSock.shutdownWrite()
            }
            checkTeardown()
        } else {
            targetSock?.setReadEnabled(true)
        }
    }

    private func checkTeardown() {
        guard !isClosed else { return }
        if clientReadEOF && targetReadEOF && c2tBuf.isEmpty && t2cBuf.isEmpty {
            close()
        } else if clientReadEOF || targetReadEOF {
            startHalfCloseTimerIfNeeded()
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        cancelConnectTimer()
        cancelHalfCloseTimer()
        c2tBuf.clear()
        t2cBuf.clear()
        clientSock.close()
        targetSock?.close()
        targetSock = nil
        onClosed(id)
    }

    private static func parseNumericEndpoint(host: String, port: Int) -> ResolvedEndpoint? {
        var addr4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = UInt16(port).bigEndian
            sa.sin_addr = addr4
            var storage = sockaddr_storage()
            withUnsafeMutableBytes(of: &storage) { dst in
                withUnsafeBytes(of: &sa) { src in
                    dst.copyMemory(from: src)
                }
            }
            return ResolvedEndpoint(family: AF_INET, socktype: SOCK_STREAM, proto: IPPROTO_TCP, storage: storage, length: socklen_t(MemoryLayout<sockaddr_in>.size))
        }

        var addr6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
            var sa6 = sockaddr_in6()
            sa6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sa6.sin6_family = sa_family_t(AF_INET6)
            sa6.sin6_port = UInt16(port).bigEndian
            sa6.sin6_addr = addr6
            var storage = sockaddr_storage()
            withUnsafeMutableBytes(of: &storage) { dst in
                withUnsafeBytes(of: &sa6) { src in
                    dst.copyMemory(from: src)
                }
            }
            return ResolvedEndpoint(family: AF_INET6, socktype: SOCK_STREAM, proto: IPPROTO_TCP, storage: storage, length: socklen_t(MemoryLayout<sockaddr_in6>.size))
        }
        return nil
    }

    private static func resolveHostname(host: String, port: Int) -> Result<[ResolvedEndpoint], SocketError> {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var res: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, String(port), &hints, &res)
        if rc != 0 {
            return .failure(SocketError(message: String(cString: gai_strerror(rc))))
        }
        defer { if let r = res { freeaddrinfo(r) } }

        var list: [ResolvedEndpoint] = []
        var ptr = res
        while let cur = ptr {
            if let addr = cur.pointee.ai_addr, Int(cur.pointee.ai_addrlen) <= MemoryLayout<sockaddr_storage>.size {
                var storage = sockaddr_storage()
                withUnsafeMutableBytes(of: &storage) { dst in
                    _ = memcpy(dst.baseAddress!, addr, Int(cur.pointee.ai_addrlen))
                }
                list.append(ResolvedEndpoint(
                    family: cur.pointee.ai_family,
                    socktype: cur.pointee.ai_socktype,
                    proto: cur.pointee.ai_protocol,
                    storage: storage,
                    length: cur.pointee.ai_addrlen
                ))
            }
            ptr = cur.pointee.ai_next
        }
        if list.isEmpty {
            return .failure(SocketError(message: "无法解析目标地址: \(host)"))
        }
        return .success(list)
    }
}

public final class ForwarderInstance {
    public var rule: RuleConfig
    private let lock = NSLock()
    private let ioQueue: DispatchQueue
    private static let dnsQueue = DispatchQueue(label: "com.portforwardmanager.dns", qos: .userInitiated, attributes: .concurrent)

    private var _status: RuleStatus = .stopped
    private var _lastError: String?
    private var _activeConnections: Int32 = 0
    private var _totalConnections: Int64 = 0
    private var _bytesIn: Int64 = 0
    private var _bytesOut: Int64 = 0

    // TCP state (strictly owned by ioQueue)
    private var listenSocket: ManagedSocket?
    private var activeBridges: [UInt64: TcpBridge] = [:]
    private var nextBridgeId: UInt64 = 0

    // SSH state
    private var sshProcess: Process?
    private var askpassFile: String?
    private var sshCachedConnections: [ConnectionSnapshot] = []
    private var sshRefreshing = false
    private var lastSshProbeAt: Date = .distantPast
    private var generation: UInt64 = 0
    private var cancelled: Bool = true

    private let logCallback: (String, String, Bool) -> Void

    public var status: RuleStatus {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    public var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return _lastError
    }

    public var activeConnections: Int32 {
        lock.lock(); defer { lock.unlock() }
        if rule.isSsh {
            return Int32(sshCachedConnections.count)
        }
        return _activeConnections
    }

    public var totalConnections: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _totalConnections
    }

    public var bytesIn: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _bytesIn
    }

    public var bytesOut: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _bytesOut
    }

    public init(rule: RuleConfig, log: @escaping (String, String, Bool) -> Void) {
        self.rule = rule
        self.logCallback = log
        self.ioQueue = DispatchQueue(label: "com.portforwardmanager.io.\(rule.id)", qos: .userInitiated)
    }

    @discardableResult
    public func start() -> Bool {
        if rule.isSsh {
            return startSsh()
        }
        return startTcp()
    }

    private func startTcp() -> Bool {
        lock.lock()
        if _status == .running {
            lock.unlock()
            return true
        }
        _lastError = nil

        let hostStr = rule.listenHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveHost = hostStr.isEmpty ? "0.0.0.0" : hostStr
        let port = rule.listenPort
        let ruleId = rule.id
        let targetHost = rule.targetHost
        let targetPort = rule.targetPort

        let bindResult = createListeningSocket(host: effectiveHost, port: port)
        switch bindResult {
        case .failure(let err):
            let errMsg = err.message
            _status = .error
            _lastError = errMsg
            lock.unlock()
            logCallback(ruleId, "启动失败: \(errMsg)", true)
            return false
        case .success(let fd):
            generation &+= 1
            let myGen = generation
            cancelled = false
            _status = .running
            lock.unlock()

            let lSock = ManagedSocket(fd: fd)
            ioQueue.sync {
                self.listenSocket = lSock
                lSock.installRead(queue: self.ioQueue) { [weak self] in
                    self?.drainAccepts(gen: myGen, ruleId: ruleId, targetHost: targetHost, targetPort: targetPort)
                }
                lSock.setReadEnabled(true)
            }

            logCallback(ruleId, "转发已启动: \(effectiveHost):\(port) -> \(targetHost):\(targetPort)", false)
            return true
        }
    }

    private func createListeningSocket(host: String, port: Int) -> Result<Int32, SocketError> {
        guard port >= 1 && port <= 65535 else {
            return .failure(SocketError(message: "无效的监听端口: \(port)"))
        }

        let isIPv6 = host.contains(":")
        let family = isIPv6 ? AF_INET6 : AF_INET
        let fd = Darwin.socket(family, SOCK_STREAM, 0)
        if fd < 0 {
            return .failure(SocketError(message: "创建 Socket 失败: \(String(cString: strerror(errno)))"))
        }

        var yes: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var bindRes: Int32 = -1
        if isIPv6 {
            var addr6 = sockaddr_in6()
            addr6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr6.sin6_family = sa_family_t(AF_INET6)
            addr6.sin6_port = UInt16(port).bigEndian
            if host == "::" {
                addr6.sin6_addr = in6addr_any
            } else {
                var parsed = in6_addr()
                let rc = host.withCString { inet_pton(AF_INET6, $0, &parsed) }
                if rc != 1 {
                    Darwin.close(fd)
                    return .failure(SocketError(message: "无效的 IPv6 地址: \(host)"))
                }
                addr6.sin6_addr = parsed
            }
            bindRes = withUnsafePointer(to: &addr6) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } else {
            var addr4 = sockaddr_in()
            addr4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr4.sin_family = sa_family_t(AF_INET)
            addr4.sin_port = UInt16(port).bigEndian
            if host == "0.0.0.0" {
                addr4.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
            } else {
                var parsed = in_addr()
                let rc = host.withCString { inet_pton(AF_INET, $0, &parsed) }
                if rc != 1 {
                    Darwin.close(fd)
                    return .failure(SocketError(message: "无效的 IPv4 地址: \(host)"))
                }
                addr4.sin_addr = parsed
            }
            bindRes = withUnsafePointer(to: &addr4) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        if bindRes != 0 {
            let err = errno
            Darwin.close(fd)
            if err == EADDRINUSE {
                return .failure(SocketError(message: "端口 \(host):\(port) 已被占用"))
            } else if err == EACCES {
                return .failure(SocketError(message: "无权限绑定端口 \(host):\(port)（1024 以下端口需要权限）"))
            }
            return .failure(SocketError(message: "绑定失败: \(String(cString: strerror(err)))"))
        }

        if Darwin.listen(fd, SOMAXCONN) != 0 {
            let err = errno
            Darwin.close(fd)
            return .failure(SocketError(message: "监听失败: \(String(cString: strerror(err)))"))
        }

        return .success(fd)
    }

    private func isActive(gen: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !cancelled && generation == gen
    }

    /// Runs strictly on ioQueue. Drains all ready incoming connections.
    private func drainAccepts(gen: UInt64, ruleId: String, targetHost: String, targetPort: Int) {
        guard isActive(gen: gen), let lSock = listenSocket, !lSock.isClosed else { return }

        while isActive(gen: gen) && !lSock.isClosed {
            var storage = sockaddr_storage()
            var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFd = withUnsafeMutablePointer(to: &storage) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.accept(lSock.fd, sa, &len)
                }
            }

            if clientFd < 0 {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK { break }
                if err == EINTR { continue }
                if err == EBADF || err == EINVAL { break }
                if err == EMFILE || err == ENFILE {
                    logCallback(ruleId, "接受连接异常: 文件描述符不足 (\(String(cString: strerror(err))))", true)
                    break
                }
                logCallback(ruleId, "接受连接异常: \(String(cString: strerror(err)))", true)
                break
            }

            let remoteAddr = formatSockaddr(&storage)
            nextBridgeId &+= 1
            let bid = nextBridgeId

            lock.lock()
            _activeConnections += 1
            _totalConnections += 1
            lock.unlock()

            let bridge = TcpBridge(
                id: bid,
                clientFd: clientFd,
                remoteAddr: remoteAddr,
                targetHost: targetHost,
                targetPort: targetPort,
                ioQueue: ioQueue,
                dnsQueue: Self.dnsQueue,
                onBytesIn: { [weak self] delta in
                    guard let self = self else { return }
                    self.lock.lock()
                    self._bytesIn += delta
                    self.lock.unlock()
                },
                onBytesOut: { [weak self] delta in
                    guard let self = self else { return }
                    self.lock.lock()
                    self._bytesOut += delta
                    self.lock.unlock()
                },
                onErrorLog: { [weak self] msg in
                    self?.logCallback(ruleId, msg, true)
                },
                onClosed: { [weak self] closedId in
                    guard let self = self else { return }
                    if self.activeBridges.removeValue(forKey: closedId) != nil {
                        self.lock.lock()
                        if self._activeConnections > 0 { self._activeConnections -= 1 }
                        self.lock.unlock()
                    }
                }
            )
            activeBridges[bid] = bridge
            bridge.start()
        }
    }

    private func formatSockaddr(_ storage: inout sockaddr_storage) -> String {
        var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var servBuf = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let len = socklen_t(storage.ss_len)
        let rc = withUnsafePointer(to: &storage) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, len, &hostBuf, socklen_t(hostBuf.count), &servBuf, socklen_t(servBuf.count), NI_NUMERICHOST | NI_NUMERICSERV)
            }
        }
        if rc == 0 {
            return "\(String(cString: hostBuf)):\(String(cString: servBuf))"
        }
        return "unknown"
    }

    // MARK: - SSH Tunnel

    private func startSsh() -> Bool {
        lock.lock()
        if _status == .running {
            lock.unlock()
            return true
        }
        let sshHost = (rule.sshHost ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if sshHost.isEmpty {
            _status = .error
            _lastError = "未配置 SSH 服务器地址"
            let id = rule.id
            lock.unlock()
            logCallback(id, "SSH 启动失败: 未配置 SSH 服务器地址", true)
            return false
        }
        guard let sshExe = EnvironmentChecker.findSshExe() else {
            _status = .error
            _lastError = "未检测到 OpenSSH (ssh)，请点击「环境检测」查看"
            let id = rule.id
            lock.unlock()
            logCallback(id, "SSH 启动失败: 未检测到 OpenSSH (ssh)", true)
            return false
        }

        _lastError = nil
        generation &+= 1
        let myGen = generation
        cancelled = false
        _status = .running
        let snapshotRule = rule
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runSshLoop(sshExe: sshExe, rule: snapshotRule, gen: myGen)
        }
        return true
    }

    private static func terminateProcessSafely(_ proc: Process) {
        if proc.isRunning {
            proc.terminate()
            let pid = proc.processIdentifier
            let deadline = Date().addingTimeInterval(1.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning && pid > 0 {
                kill(pid, SIGKILL)
            }
        }
    }

    private func runSshLoop(sshExe: String, rule: RuleConfig, gen: UInt64) {
        let sshPort = rule.effectiveSshPort
        let listenHostRaw = rule.listenHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let listenHost = listenHostRaw.isEmpty ? "127.0.0.1" : listenHostRaw
        let targetHostRaw = rule.targetHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetHost = targetHostRaw.isEmpty ? "127.0.0.1" : targetHostRaw

        let fmtListen = listenHost.contains(":") && !listenHost.hasPrefix("[") ? "[\(listenHost)]" : listenHost
        let fmtTarget = targetHost.contains(":") && !targetHost.hasPrefix("[") ? "[\(targetHost)]" : targetHost
        let forwardSpec = "\(fmtListen):\(rule.listenPort):\(fmtTarget):\(rule.targetPort)"

        let sshHost = (rule.sshHost ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sshUser = (rule.sshUser ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = sshUser.isEmpty ? sshHost : "\(sshUser)@\(sshHost)"

        while isActive(gen: gen) {
            var proc: Process?
            var askpassPath: String?
            let errPipe = Pipe()
            let launchTime = Date()
            var lastStderr: String?
            let errLock = NSLock()

            defer {
                errPipe.fileHandleForReading.readabilityHandler = nil
                if let p = proc {
                    Self.terminateProcessSafely(p)
                }
                try? errPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForWriting.close()
                if let path = askpassPath {
                    try? FileManager.default.removeItem(atPath: path)
                }
                lock.lock()
                if sshProcess === proc { sshProcess = nil }
                if askpassFile == askpassPath { askpassFile = nil }
                lock.unlock()
            }

            var args: [String] = [
                "-N", "-T",
                "-o", "ExitOnForwardFailure=yes",
                "-o", "ServerAliveInterval=30",
                "-o", "ServerAliveCountMax=3",
                "-o", "StrictHostKeyChecking=accept-new",
                "-o", "ConnectTimeout=15",
                "-L", forwardSpec,
                "-p", String(sshPort)
            ]

            let authMode = rule.effectiveSshAuthMode
            let sshPassword = rule.sshPassword ?? ""
            let sshPassphrase = rule.sshPassphrase ?? ""
            let sshKeyPath = (rule.sshKeyPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasPassword = !sshPassword.isEmpty
            let hasPassphrase = !sshPassphrase.isEmpty
            let useAskpass = (authMode == "password" && hasPassword)
                || (authMode == "key" && hasPassphrase)
                || (authMode == "key_password" && (hasPassword || hasPassphrase))

            if authMode == "password" {
                args += ["-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive"]
            } else {
                if !sshKeyPath.isEmpty {
                    args += ["-i", sshKeyPath, "-o", "IdentitiesOnly=yes"]
                }
                if authMode == "key" && !hasPassphrase {
                    args += ["-o", "BatchMode=yes"]
                }
            }
            args.append(dest)

            let process = Process()
            process.executableURL = URL(fileURLWithPath: sshExe)
            process.arguments = args
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errPipe

            var env = ProcessInfo.processInfo.environment
            if useAskpass {
                do {
                    let path = try SshAskpassHelper.createAskpassScript()
                    askpassPath = path
                    env["SSH_ASKPASS"] = path
                    env["SSH_ASKPASS_REQUIRE"] = "force"
                    env["DISPLAY"] = "pfm:0"
                    env["PFM_SSH_PASS"] = sshPassword
                    env["PFM_SSH_PASSPHRASE"] = sshPassphrase
                } catch {
                    lock.lock()
                    if generation == gen && !cancelled {
                        _status = .error
                        _lastError = "创建 Askpass 脚本失败: \(error.localizedDescription)"
                    }
                    lock.unlock()
                    logCallback(rule.id, "SSH 启动失败: \(error.localizedDescription)", true)
                    break
                }
            }
            process.environment = env

            var stderrRemainder = ""
            errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                errLock.lock()
                stderrRemainder += chunk
                let parts = stderrRemainder.components(separatedBy: CharacterSet.newlines)
                if parts.count > 1 {
                    for line in parts.dropLast() {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            lastStderr = trimmed
                            self?.logCallback(rule.id, "[SSH] \(trimmed)", true)
                        }
                    }
                    stderrRemainder = parts.last ?? ""
                }
                errLock.unlock()
            }

            lock.lock()
            if cancelled || generation != gen {
                lock.unlock()
                break
            }
            sshProcess = process
            askpassFile = askpassPath
            _status = .running
            _lastError = nil
            proc = process
            lock.unlock()

            logCallback(rule.id, "SSH 隧道启动: \(listenHost):\(rule.listenPort) -> \(targetHost):\(rule.targetPort) (经由 \(dest):\(sshPort))", false)

            let exitSem = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exitSem.signal() }

            do {
                try process.run()
            } catch {
                if isActive(gen: gen) {
                    lock.lock()
                    _status = .error
                    _lastError = error.localizedDescription
                    lock.unlock()
                    logCallback(rule.id, "SSH 异常: \(error.localizedDescription)", true)
                }
                break
            }

            while process.isRunning && isActive(gen: gen) {
                _ = exitSem.wait(timeout: .now() + 0.25)
            }

            errPipe.fileHandleForReading.readabilityHandler = nil
            errLock.lock()
            let tail = stderrRemainder.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                lastStderr = tail
                logCallback(rule.id, "[SSH] \(tail)", true)
            }
            let finalStderr = lastStderr
            errLock.unlock()

            if !isActive(gen: gen) {
                break
            }

            let ranSeconds = Date().timeIntervalSince(launchTime)
            let exitCode = process.terminationStatus

            if ranSeconds >= 5.0 {
                let msg = "连接断开 (退出码 \(exitCode))，5秒后自动重连..."
                lock.lock()
                if generation == gen && !cancelled { _lastError = msg }
                lock.unlock()
                logCallback(rule.id, "SSH \(msg)", true)

                for _ in 0..<20 {
                    if !isActive(gen: gen) { break }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                continue
            } else {
                let errText = (finalStderr?.isEmpty == false) ? finalStderr! : "SSH 连接失败 (退出码 \(exitCode))"
                lock.lock()
                if generation == gen && !cancelled {
                    _status = .error
                    _lastError = errText
                }
                lock.unlock()
                logCallback(rule.id, "SSH 启动失败: \(errText)", true)
                break
            }
        }
    }

    public func stop() {
        lock.lock()
        let wasActive = (!cancelled || sshProcess != nil)
        let proc = sshProcess
        let askpass = askpassFile
        let isSshRule = rule.isSsh
        let ruleId = rule.id
        let listenDesc = "\(rule.listenHost):\(rule.listenPort)"

        generation &+= 1
        cancelled = true
        sshProcess = nil
        askpassFile = nil
        _status = .stopped
        lock.unlock()

        ioQueue.sync {
            if let lSock = self.listenSocket {
                self.listenSocket = nil
                lSock.close()
            }
            let bridges = Array(self.activeBridges.values)
            for b in bridges {
                b.close()
            }
            self.activeBridges.removeAll()
        }

        lock.lock()
        _activeConnections = 0
        sshCachedConnections.removeAll()
        lock.unlock()

        if let p = proc {
            Self.terminateProcessSafely(p)
        }
        if let path = askpass {
            try? FileManager.default.removeItem(atPath: path)
        }
        if wasActive {
            logCallback(ruleId, "\(isSshRule ? "SSH 隧道" : "转发")已停止: \(listenDesc)", false)
        }
    }

    // MARK: - Connection Inspection & Control

    public func getActiveConnections() -> [ConnectionSnapshot] {
        let currentRule = rule
        if currentRule.isSsh {
            refreshSshConnectionsAsync(force: true)
            lock.lock(); defer { lock.unlock() }
            return sshCachedConnections
        }
        var result: [ConnectionSnapshot] = []
        ioQueue.sync {
            result = self.activeBridges.values
                .sorted { $0.id < $1.id }
                .map { $0.snapshot(ruleId: currentRule.id, ruleName: currentRule.name) }
        }
        return result
    }

    @discardableResult
    public func closeConnection(id: UInt64) -> Bool {
        if rule.isSsh {
            return false
        }
        var closedAddr: String?
        ioQueue.sync {
            if let bridge = self.activeBridges[id] {
                closedAddr = bridge.snapshot(ruleId: self.rule.id, ruleName: self.rule.name).clientAddress
                bridge.close()
            }
        }
        if let addr = closedAddr {
            logCallback(rule.id, "已手动断开连接 #\(id) (\(addr))", false)
            return true
        }
        return false
    }

    @discardableResult
    public func closeAllConnections() -> Int {
        if rule.isSsh {
            lock.lock()
            let wasRunning = (_status == .running)
            let count = sshCachedConnections.count
            lock.unlock()
            if wasRunning {
                logCallback(rule.id, "正在重置 SSH 隧道以断开全部活动连接...", false)
                stop()
                _ = start()
            }
            return count
        }

        var closedCount = 0
        ioQueue.sync {
            let bridges = Array(self.activeBridges.values)
            closedCount = bridges.count
            for b in bridges {
                b.close()
            }
        }
        if closedCount > 0 {
            logCallback(rule.id, "已手动断开全部 \(closedCount) 条活跃连接（监听保持运行）", false)
        }
        return closedCount
    }

    /// Periodically probes active ESTABLISHED client sockets on the SSH tunnel process via lsof.
    public func refreshSshConnectionsAsync(force: Bool = false) {
        guard rule.isSsh else { return }
        lock.lock()
        let isRunning = (_status == .running)
        let pid = sshProcess?.isRunning == true ? sshProcess!.processIdentifier : 0
        let now = Date()
        if !isRunning || pid <= 0 {
            sshCachedConnections.removeAll()
            lock.unlock()
            return
        }
        if sshRefreshing || (!force && now.timeIntervalSince(lastSshProbeAt) < 2.5) {
            lock.unlock()
            return
        }
        sshRefreshing = true
        lastSshProbeAt = now
        let snapRule = rule
        let myGen = generation
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.probeSshConnections(pid: pid, rule: snapRule)
            guard let self = self else { return }
            self.lock.lock()
            self.sshRefreshing = false
            if self.generation == myGen && !self.cancelled {
                self.sshCachedConnections = found
            }
            self.lock.unlock()
        }
    }

    private static func probeSshConnections(pid: Int32, rule: RuleConfig) -> [ConnectionSnapshot] {
        guard FileManager.default.isExecutableFile(atPath: "/usr/sbin/lsof") else { return [] }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:ESTABLISHED"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        defer {
            if proc.isRunning { proc.terminate() }
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
        }

        do {
            try proc.run()
        } catch {
            return []
        }

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        if sem.wait(timeout: .now() + 1.5) == .timedOut {
            proc.terminate()
            return []
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        let listenPortSuffix = ":\(rule.listenPort)"
        var snapshots: [ConnectionSnapshot] = []
        var seq: UInt64 = 1
        let now = Date()

        for line in output.components(separatedBy: CharacterSet.newlines) {
            guard line.contains("->"), line.contains("(ESTABLISHED)") else { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let arrowToken = parts.first(where: { $0.contains("->") }) else { continue }
            let endpoints = arrowToken.components(separatedBy: "->")
            guard endpoints.count == 2 else { continue }
            let localSide = endpoints[0]
            let remoteSide = endpoints[1]
            // Match incoming forwarded client connections accepted on rule.listenPort
            guard localSide.hasSuffix(listenPortSuffix) else { continue }

            snapshots.append(ConnectionSnapshot(
                id: seq,
                ruleId: rule.id,
                ruleName: rule.name,
                isSsh: true,
                clientAddress: remoteSide,
                targetAddress: "\(rule.targetHost):\(rule.targetPort) (经由 \(rule.sshHost ?? ""))",
                state: "SSH 已建立",
                connectedAt: now,
                bytesIn: 0,
                bytesOut: 0,
                canCloseIndividually: false
            ))
            seq += 1
        }
        return snapshots
    }
}

public enum SshAskpassHelper {
    public static func createAskpassScript(prefix: String = "pfm-askpass") throws -> String {
        let filename = "\(prefix)-\(UUID().uuidString.replacingOccurrences(of: "-", with: "")).sh"
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent(filename)
        let script = """
        #!/bin/sh
        case "$1" in
          *passphrase*|*Passphrase*) printf '%s\\n' "$PFM_SSH_PASSPHRASE" ;;
          *) printf '%s\\n' "$PFM_SSH_PASS" ;;
        esac
        """
        try script.write(toFile: path, atomically: true, encoding: .utf8)
        chmod(path, 0o700)
        return path
    }
}

public final class SshTestToken {
    private let lock = NSLock()
    private var _cancelled = false
    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }
    public func cancel() {
        lock.lock()
        _cancelled = true
        lock.unlock()
    }
}

public enum SshTester {
    public static func runTest(
        sshExe: String,
        authMode: String,
        sshHost: String,
        sshPort: Int,
        sshUser: String,
        sshKeyPath: String,
        sshPassphrase: String,
        sshPassword: String,
        token: SshTestToken
    ) -> (Bool, String) {
        let start = Date()
        var askpassPath: String?
        let proc = Process()
        let errPipe = Pipe()

        defer {
            if proc.isRunning { proc.terminate() }
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            if let path = askpassPath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }

        let hasPassword = !sshPassword.isEmpty
        let hasPassphrase = !sshPassphrase.isEmpty
        let useAskpass = (authMode == "password" && hasPassword)
            || (authMode == "key" && hasPassphrase)
            || (authMode == "key_password" && (hasPassword || hasPassphrase))

        var args: [String] = [
            "-T",
            "-o", "ConnectTimeout=10",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "NumberOfPasswordPrompts=1",
            "-p", String(sshPort)
        ]

        if authMode == "password" {
            args += ["-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive"]
        } else {
            let trimmedKey = sshKeyPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                args += ["-i", trimmedKey, "-o", "IdentitiesOnly=yes"]
            }
            if authMode == "key" && !hasPassphrase {
                args += ["-o", "BatchMode=yes"]
            }
        }

        let dest = sshUser.isEmpty ? sshHost : "\(sshUser)@\(sshHost)"
        args += [dest, "exit 0"]

        proc.executableURL = URL(fileURLWithPath: sshExe)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        var env = ProcessInfo.processInfo.environment
        if useAskpass {
            do {
                let path = try SshAskpassHelper.createAskpassScript(prefix: "pfm-test-askpass")
                askpassPath = path
                env["SSH_ASKPASS"] = path
                env["SSH_ASKPASS_REQUIRE"] = "force"
                env["DISPLAY"] = "pfm:0"
                env["PFM_SSH_PASS"] = sshPassword
                env["PFM_SSH_PASSPHRASE"] = sshPassphrase
            } catch {
                return (false, error.localizedDescription)
            }
        }
        proc.environment = env

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }

        do {
            try proc.run()
        } catch {
            return (false, error.localizedDescription)
        }

        var waitedMs = 0
        while proc.isRunning && waitedMs < 15000 {
            if token.isCancelled {
                proc.terminate()
                return (false, "测试已取消")
            }
            if sem.wait(timeout: .now() + 0.1) == .success {
                break
            }
            waitedMs += 100
        }

        if proc.isRunning {
            proc.terminate()
            return (false, "连接超时 (15秒)")
        }

        let elapsedMs = Int(Date().timeIntervalSince(start) * 1000)
        if proc.terminationStatus == 0 {
            return (true, "✓ 连接成功 (\(elapsedMs) ms)")
        }

        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = (String(data: errData, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if errText.isEmpty {
            return (false, "认证或连接失败 (退出码 \(proc.terminationStatus))")
        }
        let lines = errText.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (false, lines.last ?? errText)
    }
}
