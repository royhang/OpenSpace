import Foundation

/// Supported remote file transfer / mount protocols.
public enum RemoteProtocol: String, CaseIterable, Codable, Sendable {
    case sftp
    case smb
    case webdav

    public var displayName: String {
        switch self {
        case .sftp: return "SFTP (SSH)"
        case .smb: return "SMB (局域网共享)"
        case .webdav: return "WebDAV (HTTP/HTTPS)"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .sftp: return 22
        case .smb: return 445
        case .webdav: return 443
        }
    }

    public var symbolName: String {
        switch self {
        case .sftp: return "terminal.fill"
        case .smb: return "externaldrive.connected.to.line.below.fill"
        case .webdav: return "globe"
        }
    }
}

/// Authentication method for a remote connection.
public enum RemoteAuthMethod: String, CaseIterable, Codable, Sendable {
    case password
    case sshKey
    case anonymous

    public var displayName: String {
        switch self {
        case .password: return "密码（钥匙串安全存储）"
        case .sshKey: return "SSH 私钥"
        case .anonymous: return "匿名 / 访客"
        }
    }
}

/// Remote connection profile persisted in JSON (secrets stored separately in Keychain).
public struct RemoteConnectionProfile: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var protocolType: RemoteProtocol
    public var host: String
    public var port: Int
    public var username: String
    public var remotePath: String
    public var useTLS: Bool
    public var authMethod: RemoteAuthMethod
    public var sshKeyPath: String?

    public init(
        id: UUID = UUID(),
        name: String,
        protocolType: RemoteProtocol,
        host: String,
        port: Int? = nil,
        username: String = "",
        remotePath: String = "/",
        useTLS: Bool = true,
        authMethod: RemoteAuthMethod = .password,
        sshKeyPath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.protocolType = protocolType
        self.host = host
        self.port = port ?? protocolType.defaultPort
        self.username = username
        self.remotePath = remotePath.isEmpty ? "/" : remotePath
        self.useTLS = useTLS
        self.authMethod = authMethod
        self.sshKeyPath = sshKeyPath
    }

    public var baseWebDAVURL: URL? {
        guard protocolType == .webdav else { return nil }
        let scheme = useTLS ? "https" : "http"
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        let isDefaultPort = (useTLS && port == 443) || (!useTLS && port == 80)
        if !isDefaultPort {
            components.port = port
        }
        components.path = remotePath.hasPrefix("/") ? remotePath : "/\(remotePath)"
        return components.url
    }
}

/// Entry returned when browsing a remote directory.
public struct RemoteEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64?
    public let modificationDate: Date?
    public let permissions: String?

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        size: Int64? = nil,
        modificationDate: Date? = nil,
        permissions: String? = nil
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modificationDate = modificationDate
        self.permissions = permissions
    }
}
