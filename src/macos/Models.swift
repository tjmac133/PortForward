import Foundation

public struct RuleConfig: Codable {
    public var id: String
    public var name: String
    public var type: String // "tcp" | "ssh"
    public var listenHost: String
    public var listenPort: Int
    public var targetHost: String
    public var targetPort: Int
    public var autoStart: Bool

    // SSH tunnel fields (used when type == "ssh")
    public var sshHost: String?
    public var sshPort: Int?
    public var sshUser: String?
    public var sshAuthMode: String? // "password" | "key" | "key_password"
    public var sshKeyPath: String?
    public var sshPassphrase: String?
    public var sshPassword: String?

    public init(
        id: String = "",
        name: String = "",
        type: String = "tcp",
        listenHost: String = "0.0.0.0",
        listenPort: Int = 2081,
        targetHost: String = "127.0.0.1",
        targetPort: Int = 15556,
        autoStart: Bool = true,
        sshHost: String? = nil,
        sshPort: Int? = 22,
        sshUser: String? = nil,
        sshAuthMode: String? = nil,
        sshKeyPath: String? = nil,
        sshPassphrase: String? = nil,
        sshPassword: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.listenHost = listenHost
        self.listenPort = listenPort
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.autoStart = autoStart
        self.sshHost = sshHost
        self.sshPort = sshPort
        self.sshUser = sshUser
        self.sshAuthMode = sshAuthMode
        self.sshKeyPath = sshKeyPath
        self.sshPassphrase = sshPassphrase
        self.sshPassword = sshPassword
    }

    enum CodingKeys: String, CodingKey {
        case id, name, type, listenHost, listenPort, targetHost, targetPort, autoStart
        case sshHost, sshPort, sshUser, sshAuthMode, sshKeyPath, sshPassphrase, sshPassword
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? "tcp"
        listenHost = (try? c.decodeIfPresent(String.self, forKey: .listenHost)) ?? "0.0.0.0"
        listenPort = (try? c.decodeIfPresent(Int.self, forKey: .listenPort)) ?? 0
        targetHost = (try? c.decodeIfPresent(String.self, forKey: .targetHost)) ?? "127.0.0.1"
        targetPort = (try? c.decodeIfPresent(Int.self, forKey: .targetPort)) ?? 0
        autoStart = (try? c.decodeIfPresent(Bool.self, forKey: .autoStart)) ?? false
        sshHost = try? c.decodeIfPresent(String.self, forKey: .sshHost)
        sshPort = try? c.decodeIfPresent(Int.self, forKey: .sshPort)
        sshUser = try? c.decodeIfPresent(String.self, forKey: .sshUser)
        sshAuthMode = try? c.decodeIfPresent(String.self, forKey: .sshAuthMode)
        sshKeyPath = try? c.decodeIfPresent(String.self, forKey: .sshKeyPath)
        sshPassphrase = try? c.decodeIfPresent(String.self, forKey: .sshPassphrase)
        sshPassword = try? c.decodeIfPresent(String.self, forKey: .sshPassword)
    }

    public var isSsh: Bool {
        return type.caseInsensitiveCompare("ssh") == .orderedSame
    }

    public var effectiveSshAuthMode: String {
        if let mode = sshAuthMode, !mode.isEmpty {
            return mode
        }
        let hasKey = !(sshKeyPath ?? "").isEmpty
        let hasPass = !(sshPassword ?? "").isEmpty
        if hasKey && hasPass { return "key_password" }
        if hasPass { return "password" }
        return "key"
    }

    public var effectiveSshPort: Int {
        if let p = sshPort, p > 0 && p <= 65535 {
            return p
        }
        return 22
    }

    public mutating func normalize(existingIds: inout Set<String>) {
        if id.isEmpty || existingIds.contains(id) {
            id = "rule-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        }
        if type.isEmpty { type = "tcp" }
        if listenHost.isEmpty { listenHost = "0.0.0.0" }
        if targetHost.isEmpty { targetHost = "127.0.0.1" }
        if (sshPort ?? 0) <= 0 { sshPort = 22 }
        existingIds.insert(id)
    }
}

public struct AppConfig: Codable {
    public var rules: [RuleConfig]?
}

public struct ConnectionSnapshot {
    public let id: UInt64
    public let ruleId: String
    public let ruleName: String
    public let isSsh: Bool
    public let clientAddress: String
    public let targetAddress: String
    public let state: String
    public let connectedAt: Date
    public let bytesIn: Int64
    public let bytesOut: Int64
    public let canCloseIndividually: Bool
}

public func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
}

public enum RuleStatus: Int {
    case stopped = 0
    case running = 1
    case error = 2
}

public struct SyncConfig: Codable {
    public var webdavUrl: String?
    public var username: String?
    public var password: String?
    public var masterPassword: String?
    public var lastSyncTime: String?

    public init(
        webdavUrl: String? = nil,
        username: String? = nil,
        password: String? = nil,
        masterPassword: String? = nil,
        lastSyncTime: String? = nil
    ) {
        self.webdavUrl = webdavUrl
        self.username = username
        self.password = password
        self.masterPassword = masterPassword
        self.lastSyncTime = lastSyncTime
    }
}

public struct SyncPayload: Codable {
    public var version: Int?
    public var exportedAt: String?
    public var machineName: String?
    public var rules: [RuleConfig]?
    public var keys: [String: String]?

    public init(
        version: Int = 1,
        exportedAt: String,
        machineName: String,
        rules: [RuleConfig],
        keys: [String: String]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.machineName = machineName
        self.rules = rules
        self.keys = keys
    }
}

public enum RulesJsonSerializer {
    public static func escapeJson(_ s: String?) -> String {
        guard let s = s, !s.isEmpty else { return "" }
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\r": out += "\\r"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        return out
    }

    public static func serialize(rules: [RuleConfig]) -> String {
        var lines: [String] = []
        lines.append("{")
        lines.append("  \"rules\": [")
        for (i, r) in rules.enumerated() {
            lines.append("    {")
            lines.append("      \"id\": \"\(escapeJson(r.id))\",")
            lines.append("      \"name\": \"\(escapeJson(r.name))\",")
            lines.append("      \"type\": \"\(escapeJson(r.type.isEmpty ? "tcp" : r.type))\",")
            lines.append("      \"listenHost\": \"\(escapeJson(r.listenHost))\",")
            lines.append("      \"listenPort\": \(r.listenPort),")
            lines.append("      \"targetHost\": \"\(escapeJson(r.targetHost))\",")
            lines.append("      \"targetPort\": \(r.targetPort),")
            if r.isSsh {
                lines.append("      \"sshAuthMode\": \"\(escapeJson(r.effectiveSshAuthMode))\",")
                lines.append("      \"sshHost\": \"\(escapeJson(r.sshHost))\",")
                lines.append("      \"sshPort\": \(r.effectiveSshPort),")
                lines.append("      \"sshUser\": \"\(escapeJson(r.sshUser))\",")
                lines.append("      \"sshKeyPath\": \"\(escapeJson(r.sshKeyPath))\",")
                lines.append("      \"sshPassphrase\": \"\(escapeJson(r.sshPassphrase))\",")
                lines.append("      \"sshPassword\": \"\(escapeJson(r.sshPassword))\",")
            }
            lines.append("      \"autoStart\": \(r.autoStart ? "true" : "false")")
            lines.append(i < rules.count - 1 ? "    }," : "    }")
        }
        lines.append("  ]")
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }
}

public func formatBytes(_ bytes: Int64) -> String {
    if bytes <= 0 { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var idx = 0
    var val = Double(bytes)
    while val >= 1024 && idx < units.count - 1 {
        val /= 1024
        idx += 1
    }
    if idx == 0 {
        return String(format: "%.0f %@", val, units[idx])
    }
    return String(format: "%.1f %@", val, units[idx])
}

public func formatTimestamp(_ date: Date = Date(), format: String = "yyyy-MM-dd HH:mm:ss") -> String {
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = format
    return df.string(from: date)
}
