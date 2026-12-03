import Foundation

/// Type of background or tracked file task.
public enum TransferKind: String, Sendable {
    case copy = "复制"
    case move = "移动"
    case trash = "移至废纸篓"
    case delete = "永久删除"
    case compress = "压缩"
    case extract = "解压"
    case sync = "目录同步"
    case remoteUpload = "远程上传"
    case remoteDownload = "远程下载"

    public var symbolName: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .move: return "arrow.right.doc.on.clipboard"
        case .trash: return "trash"
        case .delete: return "trash.slash"
        case .compress: return "archivebox"
        case .extract: return "archivebox.fill"
        case .sync: return "arrow.triangle.2.circlepath"
        case .remoteUpload: return "icloud.and.arrow.up"
        case .remoteDownload: return "icloud.and.arrow.down"
        }
    }
}

/// Execution status of a transfer task.
public enum TransferStatus: Equatable, Sendable {
    case queued
    case running
    case completed
    case failed(String)
    case cancelled

    public var isFinished: Bool {
        switch self {
        case .completed, .failed, .cancelled: return true
        case .queued, .running: return false
        }
    }
}

/// Tracked progress item displayed in the Transfer Queue popover.
public struct TransferTaskItem: Identifiable, Sendable {
    public let id: UUID
    public let kind: TransferKind
    public var title: String
    public var detail: String
    public var progress: Double
    public var completedItems: Int
    public var totalItems: Int
    public var status: TransferStatus
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: TransferKind,
        title: String,
        detail: String = "",
        progress: Double = 0,
        completedItems: Int = 0,
        totalItems: Int = 1,
        status: TransferStatus = .running,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.progress = progress
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.status = status
        self.createdAt = createdAt
    }
}
