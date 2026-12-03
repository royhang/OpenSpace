import Foundation
import Security

/// Errors thrown by RemoteService.
public enum RemoteServiceError: LocalizedError, Sendable {
    case invalidConfiguration(String)
    case connectionFailed(String)
    case unsupportedForProtocol(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let msg): return msg
        case .connectionFailed(let msg): return msg
        case .unsupportedForProtocol(let msg): return msg
        }
    }
}

/// Keychain wrapper for storing remote connection passwords safely.
public struct KeychainHelper: Sendable {
    private static let serviceName = "com.openspace.remote-credentials"

    public static func savePassword(_ password: String, for account: String) throws {
        let data = Data(password.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        } else {
            var newItem = query
            newItem[kSecValueData as String] = data
            SecItemAdd(newItem as CFDictionary, nil)
        }
    }

    public static func loadPassword(for account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func deletePassword(for account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Parses WebDAV PROPFIND multistatus XML responses across varying namespace prefixes.
public final class WebDAVParser: NSObject, XMLParserDelegate {
    private var entries: [RemoteEntry] = []
    private var currentElement = ""
    private var currentText = ""

    private var insideResponse = false
    private var insideResourceType = false
    private var href = ""
    private var displayName = ""
    private var contentLength: Int64?
    private var lastModified: Date?
    private var isCollection = false

    private let basePath: String

    private init(basePath: String) {
        self.basePath = Self.normalizePath(basePath)
    }

    public static func parse(data: Data, requestPath: String) -> [RemoteEntry] {
        let delegate = WebDAVParser(basePath: requestPath)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()
        return delegate.entries
    }

    private static func localName(_ elementName: String) -> String {
        if let colon = elementName.lastIndex(of: ":") {
            return String(elementName[elementName.index(after: colon)...]).lowercased()
        }
        return elementName.lowercased()
    }

    private static func normalizePath(_ path: String) -> String {
        var decoded = path.removingPercentEncoding ?? path
        if let url = URL(string: path), url.scheme != nil {
            decoded = url.path
        }
        while decoded.count > 1 && decoded.hasSuffix("/") {
            decoded.removeLast()
        }
        if !decoded.hasPrefix("/") {
            decoded = "/" + decoded
        }
        return decoded
    }

    public func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = Self.localName(elementName)
        currentElement = name
        currentText = ""

        if name == "response" {
            insideResponse = true
            insideResourceType = false
            href = ""
            displayName = ""
            contentLength = nil
            lastModified = nil
            isCollection = false
        } else if insideResponse && name == "resourcetype" {
            insideResourceType = true
        } else if insideResponse && insideResourceType && name == "collection" {
            isCollection = true
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    public func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = Self.localName(elementName)
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if insideResponse {
            switch name {
            case "href":
                href = trimmed
            case "displayname":
                displayName = trimmed
            case "getcontentlength":
                contentLength = Int64(trimmed)
            case "getlastmodified":
                lastModified = Self.parseHTTPDate(trimmed)
            case "resourcetype":
                insideResourceType = false
            case "response":
                let normalizedHref = Self.normalizePath(href)
                if normalizedHref != basePath && !normalizedHref.isEmpty {
                    let fallbackName = URL(fileURLWithPath: normalizedHref).lastPathComponent
                    let finalName = displayName.isEmpty ? fallbackName : displayName
                    if !finalName.isEmpty && finalName != "." && finalName != ".." {
                        entries.append(
                            RemoteEntry(
                                name: finalName,
                                path: normalizedHref,
                                isDirectory: isCollection || href.hasSuffix("/"),
                                size: isCollection ? nil : contentLength,
                                modificationDate: lastModified
                            )
                        )
                    }
                }
                insideResponse = false
            default:
                break
            }
        }
        currentText = ""
    }

    private static func parseHTTPDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let d = formatter.date(from: string) { return d }
        let iso = ISO8601DateFormatter()
        return iso.date(from: string)
    }
}

/// Parses POSIX `ls -la` output returned by SFTP batch listing.
public struct SFTPListParser: Sendable {
    public static func parse(_ output: String, directoryPath: String) -> [RemoteEntry] {
        let base = directoryPath.hasSuffix("/") ? String(directoryPath.dropLast()) : directoryPath
        let regex = try? NSRegularExpression(
            pattern: #"^([dl\-bcps][rwxstST\-]{9}[+@]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+([A-Z][a-z]{2}\s+\d{1,2}\s+(?:\d{2}:\d{2}|\d{4}))\s+(.+)$"#
        )

        var entries: [RemoteEntry] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard !line.isEmpty, !line.hasPrefix("sftp>"), !line.hasPrefix("total ") else {
                continue
            }
            guard let regex else { continue }
            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = regex.firstMatch(in: line, options: [], range: nsRange) else {
                continue
            }

            func group(_ idx: Int) -> String {
                guard let r = Range(match.range(at: idx), in: line) else { return "" }
                return String(line[r])
            }

            let perms = group(1)
            let size = Int64(group(2))
            let dateStr = group(3)
            var name = group(4)

            if perms.hasPrefix("l"), let arrow = name.range(of: " -> ") {
                name = String(name[..<arrow.lowerBound])
            }
            guard name != ".", name != "..", !name.isEmpty else { continue }

            let isDir = perms.hasPrefix("d")
            let fullPath = base.isEmpty ? "/\(name)" : "\(base)/\(name)"

            entries.append(
                RemoteEntry(
                    name: name,
                    path: fullPath,
                    isDirectory: isDir,
                    size: isDir ? nil : size,
                    modificationDate: parseDate(dateStr),
                    permissions: perms
                )
            )
        }
        return entries
    }

    private static func parseDate(_ text: String) -> Date? {
        let normalized = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let f1 = DateFormatter()
        f1.locale = Locale(identifier: "en_US_POSIX")
        f1.dateFormat = "MMM d yyyy"
        if let d = f1.date(from: normalized) { return d }

        let year = Calendar.current.component(.year, from: Date())
        let f2 = DateFormatter()
        f2.locale = Locale(identifier: "en_US_POSIX")
        f2.dateFormat = "MMM d HH:mm yyyy"
        return f2.date(from: "\(normalized) \(year)")
    }
}

/// Service supporting SFTP, WebDAV, and SMB remote connections.
public struct RemoteService: Sendable {
    public init() {}

    public func testConnection(profile: RemoteConnectionProfile, password: String?) async throws -> String {
        switch profile.protocolType {
        case .webdav:
            let entries = try await listDirectory(profile: profile, path: profile.remotePath, password: password)
            return "WebDAV 连接成功（当前目录共 \(entries.count) 项）"
        case .sftp:
            let entries = try await listDirectory(profile: profile, path: profile.remotePath, password: password)
            return "SFTP 连接成功（当前目录共 \(entries.count) 项）"
        case .smb:
            let url = try await mountSMB(profile: profile, password: password)
            return "SMB 已挂载至 \(url.path)"
        }
    }

    public func listDirectory(
        profile: RemoteConnectionProfile,
        path: String,
        password: String?
    ) async throws -> [RemoteEntry] {
        switch profile.protocolType {
        case .webdav:
            return try await listWebDAV(profile: profile, path: path, password: password)
        case .sftp:
            return try await listSFTP(profile: profile, path: path)
        case .smb:
            throw RemoteServiceError.unsupportedForProtocol("SMB 请使用“挂载共享”并在本地路径中浏览。")
        }
    }

    public func downloadFile(
        profile: RemoteConnectionProfile,
        remotePath: String,
        to localURL: URL,
        password: String?
    ) async throws -> URL {
        switch profile.protocolType {
        case .webdav:
            guard let url = webDAVTargetURL(profile: profile, path: remotePath) else {
                throw RemoteServiceError.invalidConfiguration("无效的 WebDAV 地址")
            }
            var request = URLRequest(url: url)
            applyWebDAVAuth(to: &request, profile: profile, password: password)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw RemoteServiceError.connectionFailed("WebDAV 下载失败")
            }
            try data.write(to: localURL, options: .atomic)
            return localURL

        case .sftp:
            let escapedRemote = escapeSFTPArgument(remotePath)
            let escapedLocal = escapeSFTPArgument(localURL.path)
            _ = try await runSFTPBatch(
                profile: profile,
                commands: "get \"\(escapedRemote)\" \"\(escapedLocal)\"\n"
            )
            return localURL

        case .smb:
            throw RemoteServiceError.unsupportedForProtocol("SMB 请直接在本地挂载目录中操作。")
        }
    }

    public func uploadFile(
        localURL: URL,
        profile: RemoteConnectionProfile,
        to remoteDir: String,
        password: String?
    ) async throws {
        let filename = localURL.lastPathComponent
        let cleanDir = remoteDir.hasSuffix("/") ? String(remoteDir.dropLast()) : remoteDir
        let targetPath = cleanDir.isEmpty ? "/\(filename)" : "\(cleanDir)/\(filename)"

        switch profile.protocolType {
        case .webdav:
            guard let url = webDAVTargetURL(profile: profile, path: targetPath) else {
                throw RemoteServiceError.invalidConfiguration("无效的 WebDAV 地址")
            }
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            applyWebDAVAuth(to: &request, profile: profile, password: password)
            let data = try Data(contentsOf: localURL)
            let (_, response) = try await URLSession.shared.upload(for: request, from: data)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw RemoteServiceError.connectionFailed("WebDAV 上传失败")
            }

        case .sftp:
            let escapedLocal = escapeSFTPArgument(localURL.path)
            let escapedRemote = escapeSFTPArgument(targetPath)
            _ = try await runSFTPBatch(
                profile: profile,
                commands: "put \"\(escapedLocal)\" \"\(escapedRemote)\"\n"
            )

        case .smb:
            throw RemoteServiceError.unsupportedForProtocol("SMB 请直接在本地挂载目录中复制文件。")
        }
    }

    public func createDirectory(
        profile: RemoteConnectionProfile,
        path: String,
        password: String?
    ) async throws {
        switch profile.protocolType {
        case .webdav:
            guard let url = webDAVTargetURL(profile: profile, path: path) else {
                throw RemoteServiceError.invalidConfiguration("无效的 WebDAV 地址")
            }
            var request = URLRequest(url: url)
            request.httpMethod = "MKCOL"
            applyWebDAVAuth(to: &request, profile: profile, password: password)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw RemoteServiceError.connectionFailed("WebDAV 新建目录失败")
            }

        case .sftp:
            let escaped = escapeSFTPArgument(path)
            _ = try await runSFTPBatch(profile: profile, commands: "mkdir \"\(escaped)\"\n")

        case .smb:
            throw RemoteServiceError.unsupportedForProtocol("SMB 请直接在本地挂载目录中新建文件夹。")
        }
    }

    public func deleteItem(
        profile: RemoteConnectionProfile,
        entry: RemoteEntry,
        password: String?
    ) async throws {
        switch profile.protocolType {
        case .webdav:
            guard let url = webDAVTargetURL(profile: profile, path: entry.path) else {
                throw RemoteServiceError.invalidConfiguration("无效的 WebDAV 地址")
            }
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            applyWebDAVAuth(to: &request, profile: profile, password: password)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw RemoteServiceError.connectionFailed("WebDAV 删除失败")
            }

        case .sftp:
            let escaped = escapeSFTPArgument(entry.path)
            let cmd = entry.isDirectory ? "rmdir \"\(escaped)\"\n" : "rm \"\(escaped)\"\n"
            _ = try await runSFTPBatch(profile: profile, commands: cmd)

        case .smb:
            throw RemoteServiceError.unsupportedForProtocol("SMB 请直接在本地挂载目录中删除项目。")
        }
    }

    public func mountSMB(profile: RemoteConnectionProfile, password: String?) async throws -> URL {
        guard !profile.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RemoteServiceError.invalidConfiguration("请输入 SMB 主机地址")
        }

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let mountsRoot = appSupport.appendingPathComponent("OpenSpace/Mounts", isDirectory: true)
        let safeName = profile.name.replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mountDir = mountsRoot.appendingPathComponent(safeName.isEmpty ? profile.host : safeName, isDirectory: true)
        try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let sharePath = profile.remotePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !sharePath.isEmpty else {
            throw RemoteServiceError.invalidConfiguration("SMB 远程路径需填写共享名称（如 /Shared）")
        }

        var authPrefix = ""
        if !profile.username.isEmpty {
            let encodedUser = profile.username.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? profile.username
            if let password, !password.isEmpty {
                let encodedPass = password.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? password
                authPrefix = "\(encodedUser):\(encodedPass)@"
            } else {
                authPrefix = "\(encodedUser)@"
            }
        }

        let smbTarget = "//\(authPrefix)\(profile.host)/\(sharePath)"
        let result = try await ProcessRunner.run(
            executable: "/sbin/mount_smbfs",
            arguments: [smbTarget, mountDir.path],
            timeout: 15
        )
        guard result.exitCode == 0 else {
            throw RemoteServiceError.connectionFailed(
                result.stderrString.isEmpty ? "SMB 挂载失败" : result.stderrString
            )
        }
        return mountDir
    }

    public func unmountVolume(at url: URL) async throws {
        let result = try await ProcessRunner.run(
            executable: "/usr/sbin/diskutil",
            arguments: ["unmount", url.path]
        )
        guard result.exitCode == 0 else {
            throw RemoteServiceError.connectionFailed(
                result.stderrString.isEmpty ? "无法推出卷宗" : result.stderrString
            )
        }
    }

    // MARK: - Private

    private func listWebDAV(
        profile: RemoteConnectionProfile,
        path: String,
        password: String?
    ) async throws -> [RemoteEntry] {
        guard let url = webDAVTargetURL(profile: profile, path: path) else {
            throw RemoteServiceError.invalidConfiguration("WebDAV 主机配置无效")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "PROPFIND"
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        applyWebDAVAuth(to: &request, profile: profile, password: password)

        let propfindBody = """
        <?xml version="1.0" encoding="utf-8" ?>
        <D:propfind xmlns:D="DAV:">
          <D:prop>
            <D:displayname/>
            <D:getcontentlength/>
            <D:getlastmodified/>
            <D:resourcetype/>
          </D:prop>
        </D:propfind>
        """
        request.httpBody = Data(propfindBody.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteServiceError.connectionFailed("无效的服务器响应")
        }
        guard (200...299).contains(http.statusCode) || http.statusCode == 207 else {
            throw RemoteServiceError.connectionFailed("WebDAV 请求失败（HTTP \(http.statusCode)）")
        }
        return WebDAVParser.parse(data: data, requestPath: url.path)
    }

    private func listSFTP(profile: RemoteConnectionProfile, path: String) async throws -> [RemoteEntry] {
        let targetPath = path.isEmpty ? "." : path
        let escaped = escapeSFTPArgument(targetPath)
        let stdout = try await runSFTPBatch(profile: profile, commands: "ls -la \"\(escaped)\"\n")
        return SFTPListParser.parse(stdout, directoryPath: targetPath)
    }

    private func runSFTPBatch(profile: RemoteConnectionProfile, commands: String) async throws -> String {
        guard !profile.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RemoteServiceError.invalidConfiguration("请填写 SFTP 主机地址")
        }

        var args: [String] = [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=10",
            "-P", "\(profile.port)"
        ]
        if profile.authMethod == .sshKey, let keyPath = profile.sshKeyPath, !keyPath.isEmpty {
            args += ["-i", (keyPath as NSString).expandingTildeInPath]
        }
        args += ["-b", "-"]
        let target = profile.username.isEmpty ? profile.host : "\(profile.username)@\(profile.host)"
        args.append(target)

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/sftp",
            arguments: args,
            stdinData: Data(commands.utf8),
            timeout: 20
        )
        guard result.exitCode == 0 else {
            let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw RemoteServiceError.connectionFailed(
                err.isEmpty ? "SFTP 执行失败（退出码 \(result.exitCode)）" : "SFTP 错误：\(err)"
            )
        }
        return result.stdoutString
    }

    private func webDAVTargetURL(profile: RemoteConnectionProfile, path: String) -> URL? {
        let scheme = profile.useTLS ? "https" : "http"
        var components = URLComponents()
        components.scheme = scheme
        components.host = profile.host
        let isDefaultPort = (profile.useTLS && profile.port == 443) || (!profile.useTLS && profile.port == 80)
        if !isDefaultPort {
            components.port = profile.port
        }
        components.path = path.hasPrefix("/") ? path : "/\(path)"
        return components.url
    }

    private func applyWebDAVAuth(
        to request: inout URLRequest,
        profile: RemoteConnectionProfile,
        password: String?
    ) {
        guard profile.authMethod != .anonymous, !profile.username.isEmpty else { return }
        let raw = "\(profile.username):\(password ?? "")"
        let encoded = Data(raw.utf8).base64EncodedString()
        request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")
    }

    private func escapeSFTPArgument(_ arg: String) -> String {
        arg.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
