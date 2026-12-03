import Foundation

/// Source location of a listed file item.
public enum FileItemSource: Hashable, Codable, Sendable {
    case local
    case archive(archiveURL: URL, innerPath: String)
    case remote(profileID: UUID, remotePath: String)
}

/// Supported file sorting fields.
public enum FileSortField: String, CaseIterable, Codable, Sendable {
    case name
    case size
    case dateModified
    case dateCreated
    case kind
    case fileExtension

    public var displayName: String {
        switch self {
        case .name: return "名称"
        case .size: return "大小"
        case .dateModified: return "修改日期"
        case .dateCreated: return "创建日期"
        case .kind: return "种类"
        case .fileExtension: return "扩展名"
        }
    }
}

/// Sort direction.
public enum SortOrderDirection: String, CaseIterable, Codable, Sendable {
    case ascending
    case descending

    public var displayName: String {
        switch self {
        case .ascending: return "升序"
        case .descending: return "降序"
        }
    }

    public var toggled: SortOrderDirection {
        self == .ascending ? .descending : .ascending
    }
}

/// Complete sort configuration for a directory listing.
public struct SortDescriptorConfig: Hashable, Codable, Sendable {
    public var field: FileSortField
    public var direction: SortOrderDirection
    public var foldersFirst: Bool

    public init(
        field: FileSortField = .name,
        direction: SortOrderDirection = .ascending,
        foldersFirst: Bool = true
    ) {
        self.field = field
        self.direction = direction
        self.foldersFirst = foldersFirst
    }
}

/// Display mode for a file pane.
public enum FileViewMode: String, CaseIterable, Codable, Sendable {
    case list
    case grid
    case column

    public var displayName: String {
        switch self {
        case .list: return "列表"
        case .grid: return "图标"
        case .column: return "分栏"
        }
    }

    public var symbolName: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        case .column: return "rectangle.split.3x1"
        }
    }
}

/// Unified file entry representing a local, archive, or remote item.
public struct FileItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymlink: Bool
    public let isHidden: Bool
    public let isArchive: Bool
    public let size: Int64?
    public let modificationDate: Date?
    public let creationDate: Date?
    public let contentTypeIdentifier: String?
    public let kindDescription: String
    public let tagNames: [String]
    public let permissionsOctal: String?
    public let source: FileItemSource

    public init(
        id: String,
        url: URL,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        isSymlink: Bool = false,
        isHidden: Bool = false,
        isArchive: Bool = false,
        size: Int64? = nil,
        modificationDate: Date? = nil,
        creationDate: Date? = nil,
        contentTypeIdentifier: String? = nil,
        kindDescription: String = "文件",
        tagNames: [String] = [],
        permissionsOctal: String? = nil,
        source: FileItemSource = .local
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymlink = isSymlink
        self.isHidden = isHidden
        self.isArchive = isArchive
        self.size = size
        self.modificationDate = modificationDate
        self.creationDate = creationDate
        self.contentTypeIdentifier = contentTypeIdentifier
        self.kindDescription = kindDescription
        self.tagNames = tagNames
        self.permissionsOctal = permissionsOctal
        self.source = source
    }

    /// Treats macOS app/bundle packages as files when sorting folders first, matching Finder.
    public var isNavigableFolder: Bool {
        isDirectory && !isPackage
    }

    public var fileExtension: String {
        url.pathExtension.lowercased()
    }
}
