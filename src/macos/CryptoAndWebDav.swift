import Foundation
import CommonCrypto
import Security

public enum SyncError: LocalizedError {
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .message(let msg): return msg
        }
    }
}

/// 100% binary-compatible with Windows PortForwardManager SyncCrypto ("PFM1").
/// Envelope layout: Magic("PFM1", 4B) || Salt(16B) || IV(16B) || HMAC-SHA256(32B) || AES-256-CBC-PKCS7(ciphertext)
/// KDF: PBKDF2-HMAC-SHA1, 100,000 iterations, 64 bytes -> encKey[0..<32], macKey[32..<64]
public enum SyncCrypto {
    private static let magic: [UInt8] = Array("PFM1".utf8)
    private static let saltLen = 16
    private static let ivLen = 16
    private static let macLen = 32
    private static let iterations: UInt32 = 100_000

    public static func encrypt(plaintext: Data, masterPassword: String) throws -> Data {
        let salt = try randomBytes(count: saltLen)
        let iv = try randomBytes(count: ivLen)
        let (encKey, macKey) = try deriveKeys(password: masterPassword, salt: salt)

        let cipherData = try aes256Cbc(operation: CCOperation(kCCEncrypt), data: plaintext, key: encKey, iv: iv)
        let mac = computeHmac(macKey: macKey, magic: Data(magic), salt: salt, iv: iv, cipher: cipherData)

        var envelope = Data()
        envelope.reserveCapacity(magic.count + saltLen + ivLen + macLen + cipherData.count)
        envelope.append(contentsOf: magic)
        envelope.append(salt)
        envelope.append(iv)
        envelope.append(mac)
        envelope.append(cipherData)
        return envelope
    }

    public static func decrypt(envelope: Data, masterPassword: String) throws -> Data {
        let headerLen = magic.count + saltLen + ivLen + macLen
        guard envelope.count > headerLen else {
            throw SyncError.message("云端备份文件格式无效或已损坏。")
        }

        let prefix = Array(envelope.prefix(magic.count))
        guard prefix == magic else {
            throw SyncError.message("云端文件不是有效的 PortForwardManager 加密备份。")
        }

        var offset = magic.count
        let salt = envelope.subdata(in: offset..<(offset + saltLen)); offset += saltLen
        let iv = envelope.subdata(in: offset..<(offset + ivLen)); offset += ivLen
        let storedMac = envelope.subdata(in: offset..<(offset + macLen)); offset += macLen
        let cipherData = envelope.subdata(in: offset..<envelope.count)

        let (encKey, macKey) = try deriveKeys(password: masterPassword, salt: salt)
        let computedMac = computeHmac(macKey: macKey, magic: Data(magic), salt: salt, iv: iv, cipher: cipherData)

        var diff: UInt8 = 0
        for i in 0..<macLen {
            diff |= storedMac[i] ^ computedMac[i]
        }
        guard diff == 0 else {
            throw SyncError.message("同步主密码错误，或云端备份文件已被篡改。")
        }

        return try aes256Cbc(operation: CCOperation(kCCDecrypt), data: cipherData, key: encKey, iv: iv)
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw SyncError.message("生成随机数失败 (OSStatus \(status))。")
        }
        return Data(bytes)
    }

    private static func deriveKeys(password: String, salt: Data) throws -> (Data, Data) {
        let passwordData = Data(password.utf8)
        var derived = [UInt8](repeating: 0, count: 64)
        let status: Int32 = passwordData.withUnsafeBytes { passPtr in
            salt.withUnsafeBytes { saltPtr in
                let passBase = passPtr.bindMemory(to: Int8.self).baseAddress
                let saltBase = saltPtr.bindMemory(to: UInt8.self).baseAddress
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passBase,
                    passwordData.count,
                    saltBase,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    iterations,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw SyncError.message("密钥派生失败 (CCStatus \(status))。")
        }
        return (Data(derived[0..<32]), Data(derived[32..<64]))
    }

    private static func aes256Cbc(operation: CCOperation, data: Data, key: Data, iv: Data) throws -> Data {
        let outLength = data.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outLength)
        var numBytesProcessed: size_t = 0

        let status: CCCryptorStatus = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                data.withUnsafeBytes { dataPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress,
                        kCCKeySizeAES256,
                        ivPtr.baseAddress,
                        dataPtr.baseAddress,
                        data.count,
                        &outBytes,
                        outLength,
                        &numBytesProcessed
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw SyncError.message(operation == CCOperation(kCCEncrypt) ? "AES 加密失败。" : "AES 解密失败，请确认同步主密码正确。")
        }
        return Data(outBytes.prefix(numBytesProcessed))
    }

    private static func computeHmac(macKey: Data, magic: Data, salt: Data, iv: Data, cipher: Data) -> Data {
        var ctx = CCHmacContext()
        macKey.withUnsafeBytes { keyPtr in
            CCHmacInit(&ctx, CCHmacAlgorithm(kCCHmacAlgSHA256), keyPtr.baseAddress, macKey.count)
        }
        for chunk in [magic, salt, iv, cipher] {
            chunk.withUnsafeBytes { ptr in
                if let base = ptr.baseAddress, chunk.count > 0 {
                    CCHmacUpdate(&ctx, base, chunk.count)
                }
            }
        }
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CCHmacFinal(&ctx, &out)
        return Data(out)
    }
}

public enum WebDavClient {
    private static let defaultFileName = "port-forward-sync.pfmenc"

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }()

    public static func resolveUrls(_ rawUrl: String) throws -> (folderUrl: String, fileUrl: String) {
        let url = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = url.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else {
            throw SyncError.message("WebDAV 地址必须以 http:// 或 https:// 开头。")
        }

        if lower.hasSuffix(".pfmenc") || lower.hasSuffix(".bin") || lower.hasSuffix(".dat") {
            let fileUrl = url
            if let idx = url.lastIndex(of: "/"), url.distance(from: url.startIndex, to: idx) > 8 {
                let folderUrl = String(url[...idx])
                return (folderUrl, fileUrl)
            }
            return (url, fileUrl)
        } else {
            let folderUrl = url.hasSuffix("/") ? url : (url + "/")
            let fileUrl = folderUrl + defaultFileName
            return (folderUrl, fileUrl)
        }
    }

    private static func makeRequest(urlString: String, method: String, username: String, password: String) throws -> URLRequest {
        guard let url = URL(string: urlString) else {
            throw SyncError.message("无效的 WebDAV 地址：\(urlString)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("PortForwardManager/1.0", forHTTPHeaderField: "User-Agent")
        if !username.isEmpty {
            let raw = "\(username):\(password)"
            let token = Data(raw.utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private static func performSync(_ req: URLRequest) throws -> (Data, HTTPURLResponse) {
        let sem = DispatchSemaphore(value: 0)
        var resultData: Data?
        var resultResp: URLResponse?
        var resultErr: Error?

        let task = session.dataTask(with: req) { data, resp, err in
            resultData = data
            resultResp = resp
            resultErr = err
            sem.signal()
        }
        task.resume()
        sem.wait()

        if let err = resultErr {
            throw SyncError.message("网络错误: \(err.localizedDescription)")
        }
        guard let httpResp = resultResp as? HTTPURLResponse else {
            throw SyncError.message("无效的服务器响应。")
        }
        return (resultData ?? Data(), httpResp)
    }

    public static func testConnection(rawUrl: String, username: String, password: String) throws -> String {
        let (folderUrl, fileUrl) = try resolveUrls(rawUrl)
        var req = try makeRequest(urlString: folderUrl, method: "PROPFIND", username: username, password: password)
        req.setValue("0", forHTTPHeaderField: "Depth")

        let (_, resp) = try performSync(req)
        let code = resp.statusCode
        if (200...299).contains(code) {
            return "连接成功 (HTTP \(code))，同步目标: \(fileUrl)"
        }
        if code == 404 {
            return "认证通过，目标目录尚不存在（首次上传时将自动创建）"
        }
        if code == 401 || code == 403 {
            throw SyncError.message("认证失败 (HTTP \(code))，请检查 WebDAV 账号和应用密码。")
        }
        throw SyncError.message("WebDAV 返回错误: HTTP \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))")
    }

    private static func ensureFolderExists(folderUrl: String, username: String, password: String) {
        guard let req = try? makeRequest(urlString: folderUrl, method: "MKCOL", username: username, password: password) else {
            return
        }
        _ = try? performSync(req)
    }

    public static func upload(rawUrl: String, username: String, password: String, data: Data) throws -> String {
        let (folderUrl, fileUrl) = try resolveUrls(rawUrl)
        ensureFolderExists(folderUrl: folderUrl, username: username, password: password)

        var req = try makeRequest(urlString: fileUrl, method: "PUT", username: username, password: password)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = data

        let (_, resp) = try performSync(req)
        let code = resp.statusCode
        if (200...299).contains(code) {
            return fileUrl
        }
        if code == 401 || code == 403 {
            throw SyncError.message("WebDAV 认证失败 (HTTP \(code))，请检查账号和应用密码。")
        }
        throw SyncError.message("上传失败: HTTP \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))")
    }

    public static func download(rawUrl: String, username: String, password: String) throws -> Data {
        let (_, fileUrl) = try resolveUrls(rawUrl)
        let req = try makeRequest(urlString: fileUrl, method: "GET", username: username, password: password)

        let (data, resp) = try performSync(req)
        let code = resp.statusCode
        if (200...299).contains(code) {
            return data
        }
        if code == 404 {
            throw SyncError.message("云端尚未找到备份文件 (\(fileUrl))，请先在旧机器上执行上传。")
        }
        if code == 401 || code == 403 {
            throw SyncError.message("WebDAV 认证失败 (HTTP \(code))，请检查账号和应用密码。")
        }
        throw SyncError.message("下载失败: HTTP \(code) \(HTTPURLResponse.localizedString(forStatusCode: code))")
    }
}
