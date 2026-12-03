import Foundation

/// Supported archive formats for browsing, extraction, and creation.
public enum ArchiveFormat: String, CaseIterable, Sendable {
    case zip
    case tar
    case tarGz
    case tarBz2
    case tarXz

    public var displayName: String {
        switch self {
        case .zip: return "ZIP (.zip)"
        case .tar: return "TAR (.tar)"
        case .tarGz: return "TAR.GZ (.tar.gz)"
        case .tarBz2: return "TAR.BZ2 (.tar.bz2)"
        case .tarXz: return "TAR.XZ (.tar.xz)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .tar: return "tar"
        case .tarGz: return "tar.gz"
        case .tarBz2: return "tar.bz2"
        case .tarXz: return "tar.xz"
        }
    }

    public static func detect(from url: URL) -> ArchiveFormat? {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") { return .tarGz }
        if lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tbz2") || lower.hasSuffix(".tbz") { return .tarBz2 }
        if lower.hasSuffix(".tar.xz") || lower.hasSuffix(".txz") { return .tarXz }
        if lower.hasSuffix(".zip") { return .zip }
        if lower.hasSuffix(".tar") { return .tar }
        return nil
    }

    public static func isSupportedArchive(_ url: URL) -> Bool {
        detect(from: url) != nil
    }
}

/// Entry parsed from an archive listing.
public struct ArchiveEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let name: String
    public let parentPath: String
    public let isDirectory: Bool
    public let uncompressedSize: Int64
    public let compressedSize: Int64?
    public let modificationDate: Date?

    public init(
        path: String,
        isDirectory: Bool,
        uncompressedSize: Int64 = 0,
        compressedSize: Int64? = nil,
        modificationDate: Date? = nil
    ) {
        let cleaned = ArchiveEntry.normalizePath(path)
        self.id = cleaned
        self.path = cleaned
        let parts = cleaned.split(separator: "/").map(String.init)
        self.name = parts.last ?? cleaned
        self.parentPath = parts.dropLast().joined(separator: "/")
        self.isDirectory = isDirectory
        self.uncompressedSize = uncompressedSize
        self.compressedSize = compressedSize
        self.modificationDate = modificationDate
    }

    public static func normalizePath(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("./") {
            trimmed.removeFirst(2)
        }
        while trimmed.hasPrefix("/") {
            trimmed.removeFirst()
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}
