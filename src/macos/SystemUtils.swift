import Cocoa
import Foundation

public struct DepCheckResult {
    public let name: String
    public let installed: Bool
    public let versionOrDetail: String
    public let executablePath: String
    public let requiredFor: String
    public let downloadUrl: String
    public let installHint: String?
}

public enum AppPaths {
    /// Resolves data directory for rules.json, sync.json, keys/.
    /// 1. PFM_DATA_DIR environment variable (if set)
    /// 2. Sibling directory next to PortForwardManager.app if rules.json already exists there (portable mode)
    /// 3. Standard macOS ~/Library/Application Support/PortForwardManager
    public static let dataDir: URL = {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment["PFM_DATA_DIR"], !envDir.isEmpty {
            let url = URL(fileURLWithPath: envDir, isDirectory: true)
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        let bundleUrl = Bundle.main.bundleURL
        let siblingDir: URL
        if bundleUrl.pathExtension.lowercased() == "app" {
            siblingDir = bundleUrl.deletingLastPathComponent()
        } else {
            siblingDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        }

        let siblingRules = siblingDir.appendingPathComponent("rules.json")
        if fm.fileExists(atPath: siblingRules.path), fm.isWritableFile(atPath: siblingDir.path) {
            return siblingDir
        }

        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("PortForwardManager", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static var rulesPath: URL { dataDir.appendingPathComponent("rules.json") }
    public static var syncConfigPath: URL { dataDir.appendingPathComponent("sync.json") }
    public static var keysDir: URL { dataDir.appendingPathComponent("keys", isDirectory: true) }
}

public enum EnvironmentChecker {
    public static let openSshUrl = "https://www.openssh.com/"
    public static let homebrewUrl = "https://brew.sh/"

    public static func findSshExe() -> String? {
        let fm = FileManager.default
        let commonPaths = [
            "/usr/bin/ssh",
            "/opt/homebrew/bin/ssh",
            "/usr/local/bin/ssh"
        ]
        for p in commonPaths where fm.isExecutableFile(atPath: p) {
            return p
        }
        return findInPath("ssh")
    }

    public static func findShellExe() -> String? {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: "/bin/sh") {
            return "/bin/sh"
        }
        return findInPath("sh")
    }

    private static func findInPath(_ exeName: String) -> String? {
        let fm = FileManager.default
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
        for rawDir in pathEnv.split(separator: ":") {
            let dir = String(rawDir).trimmingCharacters(in: .whitespacesAndNewlines)
            if dir.isEmpty { continue }
            let candidate = (dir as NSString).appendingPathComponent(exeName)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func getCommandVersion(_ exePath: String, arguments: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: exePath)
        proc.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        proc.standardInput = FileHandle.nullDevice

        defer {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
        }

        do {
            try proc.run()
            let sem = DispatchSemaphore(value: 0)
            proc.terminationHandler = { _ in sem.signal() }
            if sem.wait(timeout: .now() + 2.0) == .timedOut {
                proc.terminate()
                return ""
            }
            let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let combined = (outStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? errStr : outStr)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let nl = combined.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
                return String(combined[..<nl]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return combined
        } catch {
            return ""
        }
    }

    public static func cpuArchString() -> String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #elseif arch(x86_64)
        return "Intel (x86_64)"
        #else
        return "Unknown"
        #endif
    }

    public static func checkAll() -> [DepCheckResult] {
        var results: [DepCheckResult] = []

        // 1. macOS Runtime & Arch
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        results.append(DepCheckResult(
            name: "macOS 原生运行环境",
            installed: true,
            versionOrDetail: "macOS \(osVer) · \(cpuArchString())",
            executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0],
            requiredFor: "程序主界面与本地 TCP 转发",
            downloadUrl: "https://support.apple.com/macos",
            installHint: nil
        ))

        // 2. OpenSSH Client
        let sshPath = findSshExe()
        let sshVer = sshPath.map { getCommandVersion($0, arguments: ["-V"]) } ?? ""
        results.append(DepCheckResult(
            name: "OpenSSH 客户端 (ssh)",
            installed: sshPath != nil,
            versionOrDetail: sshPath != nil ? (sshVer.isEmpty ? "已安装" : sshVer) : "未检测到，SSH 隧道转发不可用",
            executablePath: sshPath ?? "",
            requiredFor: "SSH 隧道转发（远程端口映射）",
            downloadUrl: openSshUrl,
            installHint: "可在终端运行 brew install openssh 安装"
        ))

        // 3. POSIX Shell (for SSH_ASKPASS)
        let shPath = findShellExe()
        results.append(DepCheckResult(
            name: "POSIX Shell (/bin/sh)",
            installed: shPath != nil,
            versionOrDetail: shPath != nil ? "已就绪" : "未检测到，SSH 密码/通行短语自动填充可能受限",
            executablePath: shPath ?? "",
            requiredFor: "SSH 密码与证书通行短语静默认证",
            downloadUrl: homebrewUrl,
            installHint: nil
        ))

        return results
    }

    public static func hasMissingDependencies(_ results: [DepCheckResult]) -> Bool {
        return results.contains { !$0.installed }
    }

    public static func openUrl(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }
}

public enum StartupManager {
    private static let label = "com.portforwardmanager.app"

    private static var plistUrl: URL {
        let fm = FileManager.default
        let launchAgents = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return launchAgents.appendingPathComponent("\(label).plist")
    }

    public static func isEnabled() -> Bool {
        return FileManager.default.fileExists(atPath: plistUrl.path)
    }

    public static func setEnabled(_ enabled: Bool) throws {
        let fm = FileManager.default
        let url = plistUrl
        if enabled {
            let dir = url.deletingLastPathComponent()
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)

            let execPath = Bundle.main.executablePath ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [execPath, "--minimized"],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
        } else {
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
    }
}

public enum IconFactory {
    /// Blue rounded-rect icon with white bidirectional arrows, matching Windows IconFactory.
    public static func createAppIcon(size: CGFloat = 128) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }

        let scale = size / 32.0
        NSGraphicsContext.current?.shouldAntialias = true

        // Rounded rect background (#2563EB)
        let bgRect = NSRect(x: 1 * scale, y: 1 * scale, width: 30 * scale, height: 30 * scale)
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 7 * scale, yRadius: 7 * scale)
        NSColor(calibratedRed: 37/255.0, green: 99/255.0, blue: 235/255.0, alpha: 1.0).setFill()
        bgPath.fill()

        // White arrows (note: AppKit y=0 is bottom, so top arrow is at y=21, bottom arrow is at y=11)
        NSColor.white.setStroke()
        let lineWidth = 2.4 * scale

        let topArrow = NSBezierPath()
        topArrow.lineWidth = lineWidth
        topArrow.lineCapStyle = .round
        topArrow.lineJoinStyle = .round
        topArrow.move(to: NSPoint(x: 7 * scale, y: 21 * scale))
        topArrow.line(to: NSPoint(x: 24 * scale, y: 21 * scale))
        topArrow.move(to: NSPoint(x: 19 * scale, y: 25 * scale))
        topArrow.line(to: NSPoint(x: 24 * scale, y: 21 * scale))
        topArrow.line(to: NSPoint(x: 19 * scale, y: 17 * scale))
        topArrow.stroke()

        let bottomArrow = NSBezierPath()
        bottomArrow.lineWidth = lineWidth
        bottomArrow.lineCapStyle = .round
        bottomArrow.lineJoinStyle = .round
        bottomArrow.move(to: NSPoint(x: 25 * scale, y: 11 * scale))
        bottomArrow.line(to: NSPoint(x: 8 * scale, y: 11 * scale))
        bottomArrow.move(to: NSPoint(x: 13 * scale, y: 15 * scale))
        bottomArrow.line(to: NSPoint(x: 8 * scale, y: 11 * scale))
        bottomArrow.line(to: NSPoint(x: 13 * scale, y: 7 * scale))
        bottomArrow.stroke()

        return img
    }

    /// Crisp 18x18 template icon for macOS menu bar (auto adapts to Light/Dark menu bar).
    public static func createMenuBarIcon() -> NSImage {
        let size: CGFloat = 18
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        defer { img.unlockFocus() }

        NSGraphicsContext.current?.shouldAntialias = true
        NSColor.black.setStroke()

        let topArrow = NSBezierPath()
        topArrow.lineWidth = 1.7
        topArrow.lineCapStyle = .round
        topArrow.lineJoinStyle = .round
        topArrow.move(to: NSPoint(x: 2.5, y: 12.2))
        topArrow.line(to: NSPoint(x: 15.0, y: 12.2))
        topArrow.move(to: NSPoint(x: 11.5, y: 15.2))
        topArrow.line(to: NSPoint(x: 15.0, y: 12.2))
        topArrow.line(to: NSPoint(x: 11.5, y: 9.2))
        topArrow.stroke()

        let bottomArrow = NSBezierPath()
        bottomArrow.lineWidth = 1.7
        bottomArrow.lineCapStyle = .round
        bottomArrow.lineJoinStyle = .round
        bottomArrow.move(to: NSPoint(x: 15.5, y: 5.8))
        bottomArrow.line(to: NSPoint(x: 3.0, y: 5.8))
        bottomArrow.move(to: NSPoint(x: 6.5, y: 8.8))
        bottomArrow.line(to: NSPoint(x: 3.0, y: 5.8))
        bottomArrow.line(to: NSPoint(x: 6.5, y: 2.8))
        bottomArrow.stroke()

        img.isTemplate = true
        return img
    }
}

public final class SingleInstanceManager {
    public static let showWindowNotification = Notification.Name("com.portforwardmanager.app.showWindow")
    private var lockFd: Int32 = -1

    public init() {}

    /// Acquires an exclusive file lock. Returns true if this is the primary instance.
    /// If another instance is already running, notifies it to restore its window and returns false.
    public func acquireOrActivateExisting() -> Bool {
        let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("PortForwardManager-\(getuid()).lock")
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else {
            return true
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            DistributedNotificationCenter.default().postNotificationName(
                Self.showWindowNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            return false
        }
        lockFd = fd
        return true
    }

    public func release() {
        if lockFd >= 0 {
            flock(lockFd, LOCK_UN)
            close(lockFd)
            lockFd = -1
        }
    }

    deinit {
        release()
    }
}

public func isValidIPAddress(_ host: String) -> Bool {
    var addr4 = in_addr()
    if host.withCString({ inet_pton(AF_INET, $0, &addr4) }) == 1 {
        return true
    }
    var addr6 = in6_addr()
    if host.withCString({ inet_pton(AF_INET6, $0, &addr6) }) == 1 {
        return true
    }
    return false
}
