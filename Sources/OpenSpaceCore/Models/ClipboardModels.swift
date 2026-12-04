import Foundation

/// Clipboard intent for file operations.
public enum ClipboardOperation: String, Codable, Sendable {
    case copy
    case cut
}

/// Current internal file clipboard state.
public struct FileClipboardState: Sendable {
    public let urls: [URL]
    public let operation: ClipboardOperation
    public let timestamp: Date

    public init(urls: [URL], operation: ClipboardOperation, timestamp: Date = Date()) {
        self.urls = urls
        self.operation = operation
        self.timestamp = timestamp
    }
}

/// Behavior when a destination path already exists.
public enum FileConflictPolicy: String, CaseIterable, Codable, Sendable {
    case ask
    case rename
    case overwrite
    case skip

    public var displayName: String {
        switch self {
        case .ask: return "每次询问处理方式"
        case .rename: return "自动重命名保留两者"
        case .overwrite: return "覆盖已有项目"
        case .skip: return "跳过冲突项目"
        }
    }
}

/// Detailed metadata for a colliding destination path shown in the conflict dialog.
public struct FileConflictItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let sourceURL: URL
    public let destinationURL: URL
    public let sourceSize: Int64?
    public let destinationSize: Int64?
    public let sourceModified: Date?
    public let destinationModified: Date?
    public let isDirectory: Bool

    public init(
        sourceURL: URL,
        destinationURL: URL,
        sourceSize: Int64?,
        destinationSize: Int64?,
        sourceModified: Date?,
        destinationModified: Date?,
        isDirectory: Bool
    ) {
        self.id = destinationURL.standardizedFileURL.path
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.sourceSize = sourceSize
        self.destinationSize = destinationSize
        self.sourceModified = sourceModified
        self.destinationModified = destinationModified
        self.isDirectory = isDirectory
    }
}

/// Undoable file operation record.
public enum UndoRecord: Identifiable, Sendable {
    case rename(id: UUID = UUID(), from: URL, to: URL)
    case batchRename(id: UUID = UUID(), pairs: [(from: URL, to: URL)])
    case move(id: UUID = UUID(), pairs: [(from: URL, to: URL)])
    case copy(id: UUID = UUID(), createdURLs: [URL])
    case create(id: UUID = UUID(), createdURL: URL)
    case trash(id: UUID = UUID(), pairs: [(original: URL, trashed: URL)])

    public var id: UUID {
        switch self {
        case .rename(let id, _, _),
             .batchRename(let id, _),
             .move(let id, _),
             .copy(let id, _),
             .create(let id, _),
             .trash(let id, _):
            return id
        }
    }

    public var summary: String {
        switch self {
        case .rename(_, let from, let to):
            return "撤销重命名 \(to.lastPathComponent) → \(from.lastPathComponent)"
        case .batchRename(_, let pairs):
            return "撤销批量重命名（\(pairs.count) 项）"
        case .move(_, let pairs):
            return "撤销移动（\(pairs.count) 项）"
        case .copy(_, let created):
            return "撤销复制（移至废纸篓 \(created.count) 项）"
        case .create(_, let url):
            return "撤销新建 \(url.lastPathComponent)"
        case .trash(_, let pairs):
            return "放回废纸篓项目（\(pairs.count) 项）"
        }
    }
}
