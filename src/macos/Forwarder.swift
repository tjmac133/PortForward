import Foundation
import Darwin

private struct SocketError: Error {
    let message: String
}

public final class ForwarderInstance {
    public var rule: RuleConfig
    private let lock = NSLock()

    private var _status: RuleStatus = .stopped
    private var _lastError: String?
    private var _activeConnections: Int32 = 0
    private var _totalConnections: Int64 = 0
    private var _bytesIn: Int64 = 0
    private var _bytesOut: Int64 = 0

    private var listenerFd: Int32 = -1
    private var clientFds = Set<Int32>()
    private var sshProcess: Process?
    private var askpassFile: String?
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
            listenerFd = fd
            generation &+= 1
            let myGen = generation
            cancelled = false
            _status = .running
            lock.unlock()

            logCallback(ruleId, "转发已启动: \(effectiveHost):\(port) -> \(targetHost):\(targetPort)", false)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.acceptLoop(listenFd: fd, gen: myGen, ruleId: ruleId, targetHost: targetHost, targetPort: targetPort)
            }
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

    private func acceptLoop(listenFd: Int32, gen: UInt64, ruleId: String, targetHost: String, targetPort: Int) {
        while isActive(gen: gen) {
            var storage = sockaddr_storage()
            var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let clientFd = withUnsafeMutablePointer(to: &storage) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.accept(listenFd, sa, &len)
                }
            }

            if clientFd < 0 {
                let err = errno
                if !isActive(gen: gen) { break }
                if err == EINTR { continue }
                if err == EBADF || err == EINVAL { break }
                logCallback(ruleId, "接受连接异常: \(String(cString: strerror(err)))", true)
                Thread.sleep(forTimeInterval: 0.1)
                continue
            }

            let remoteAddr = formatSockaddr(&storage)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFd: clientFd, remoteAddr: remoteAddr, gen: gen, ruleId: ruleId, targetHost: targetHost, targetPort: targetPort)
            }
        }
    }

    private func handleClient(clientFd: Int32, remoteAddr: String, gen: UInt64, ruleId: String, targetHost: String, targetPort: Int) {
        var yes: Int32 = 1
        _ = setsockopt(clientFd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        lock.lock()
        if cancelled || generation != gen {
            lock.unlock()
            Darwin.close(clientFd)
            return
        }
        clientFds.insert(clientFd)
        _activeConnections += 1
        _totalConnections += 1
        lock.unlock()

        var targetFd: Int32 = -1
        defer {
            lock.lock()
            clientFds.remove(clientFd)
            if targetFd >= 0 { clientFds.remove(targetFd) }
            if _activeConnections > 0 { _activeConnections -= 1 }
            lock.unlock()

            Darwin.shutdown(clientFd, SHUT_RDWR)
            Darwin.close(clientFd)
            if targetFd >= 0 {
                Darwin.shutdown(targetFd, SHUT_RDWR)
                Darwin.close(targetFd)
            }
        }

        let connRes = connectToTarget(host: targetHost, port: targetPort)
        switch connRes {
        case .failure(let err):
            if isActive(gen: gen) {
                logCallback(ruleId, "[\(remoteAddr)] 转发连接错误 (\(targetHost):\(targetPort)): \(err.message)", true)
            }
            return
        case .success(let fd):
            targetFd = fd
        }

        lock.lock()
        if cancelled || generation != gen {
            lock.unlock()
            return
        }
        clientFds.insert(targetFd)
        lock.unlock()

        let doneGroup = DispatchGroup()
        doneGroup.enter()
        let tFd = targetFd
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.pump(from: clientFd, to: tFd, isInbound: true, gen: gen)
            Darwin.shutdown(tFd, SHUT_WR)
            doneGroup.leave()
        }

        pump(from: tFd, to: clientFd, isInbound: false, gen: gen)
        Darwin.shutdown(clientFd, SHUT_WR)
        doneGroup.wait()
    }

    private func connectToTarget(host: String, port: Int) -> Result<Int32, SocketError> {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var res: UnsafeMutablePointer<addrinfo>?
        let portStr = String(port)
        let rc = getaddrinfo(host, portStr, &hints, &res)
        if rc != 0 {
            return .failure(SocketError(message: String(cString: gai_strerror(rc))))
        }
        defer { if let r = res { freeaddrinfo(r) } }

        var lastErr: Int32 = ECONNREFUSED
        var ptr = res
        while let current = ptr {
            let fd = Darwin.socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                var yes: Int32 = 1
                _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
                _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

                if Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0 {
                    return .success(fd)
                }
                lastErr = errno
                Darwin.close(fd)
            } else {
                lastErr = errno
            }
            ptr = current.pointee.ai_next
        }
        return .failure(SocketError(message: String(cString: strerror(lastErr))))
    }

    private func pump(from src: Int32, to dst: Int32, isInbound: Bool, gen: UInt64) {
        var buffer = [UInt8](repeating: 0, count: 16384)
        while isActive(gen: gen) {
            let nRead = buffer.withUnsafeMutableBytes { buf in
                Darwin.recv(src, buf.baseAddress, buf.count, 0)
            }
            if nRead < 0 {
                if errno == EINTR { continue }
                break
            }
            if nRead == 0 { break }

            var written = 0
            while written < nRead {
                let nSent = buffer.withUnsafeBytes { buf in
                    Darwin.send(dst, buf.baseAddress!.advanced(by: written), nRead - written, 0)
                }
                if nSent < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if nSent == 0 { return }
                written += nSent
            }

            lock.lock()
            if isInbound {
                _bytesIn += Int64(nRead)
            } else {
                _bytesOut += Int64(nRead)
            }
            lock.unlock()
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
            let launchTime = Date()
            var lastStderr: String?
            let errLock = NSLock()

            defer {
                if let p = proc, p.isRunning {
                    p.terminate()
                }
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

            let errPipe = Pipe()
            process.standardError = errPipe
            process.standardOutput = Pipe()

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
                errPipe.fileHandleForReading.readabilityHandler = nil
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
                errPipe.fileHandleForReading.readabilityHandler = nil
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
            // Flush any trailing stderr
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
        let wasActive = (listenerFd >= 0 || sshProcess != nil || !cancelled)
        let lFd = listenerFd
        let cFds = Array(clientFds)
        let proc = sshProcess
        let askpass = askpassFile
        let isSshRule = rule.isSsh
        let ruleId = rule.id
        let listenDesc = "\(rule.listenHost):\(rule.listenPort)"

        generation &+= 1
        cancelled = true
        listenerFd = -1
        clientFds.removeAll()
        sshProcess = nil
        askpassFile = nil
        _status = .stopped
        _activeConnections = 0
        lock.unlock()

        if lFd >= 0 {
            Darwin.shutdown(lFd, SHUT_RDWR)
            Darwin.close(lFd)
        }
        for fd in cFds {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
        if let p = proc, p.isRunning {
            p.terminate()
        }
        if let path = askpass {
            try? FileManager.default.removeItem(atPath: path)
        }
        if wasActive {
            logCallback(ruleId, "\(isSshRule ? "SSH 隧道" : "转发")已停止: \(listenDesc)", false)
        }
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

        defer {
            if proc.isRunning { proc.terminate() }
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

        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()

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
