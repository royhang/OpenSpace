import Foundation

/// How two files in left/right directories are compared.
public enum SyncComparisonMode: String, CaseIterable, Codable, Sendable {
    case dateAndSize
    case contentHash

    public var displayName: String {
        switch self {
        case .dateAndSize: return "修改日期与大小"
        case .contentHash: return "SHA-256 内容哈希"
        }
    }
}

/// High-level sync preset mapping diff statuses to default actions.
public enum SyncPresetDirection: String, CaseIterable, Codable, Sendable {
    case leftToRightIncremental
    case leftToRightMirror
    case rightToLeftIncremental
    case rightToLeftMirror
    case bidirectional

    public var displayName: String {
        switch self {
        case .leftToRightIncremental: return "左 → 右（增量补充）"
        case .leftToRightMirror: return "左 → 右（完全镜像）"
        case .rightToLeftIncremental: return "右 → 左（增量补充）"
        case .rightToLeftMirror: return "右 → 左（完全镜像）"
        case .bidirectional: return "双向智能合并（保留较新）"
        }
    }
}

/// Difference status between left and right items at the same relative path.
public enum SyncDiffStatus: String, CaseIterable, Sendable {
    case onlyLeft
    case onlyRight
    case leftNewer
    case rightNewer
    case differentSize
    case differentContent
    case identical
    case typeMismatch

    public var displayName: String {
        switch self {
        case .onlyLeft: return "仅左侧"
        case .onlyRight: return "仅右侧"
        case .leftNewer: return "左侧较新"
        case .rightNewer: return "右侧较新"
        case .differentSize: return "大小不同"
        case .differentContent: return "内容不同"
        case .identical: return "完全一致"
        case .typeMismatch: return "类型冲突"
        }
    }
}

/// Action to take for a single diff row.
public enum SyncItemAction: String, CaseIterable, Sendable {
    case copyLeftToRight
    case copyRightToLeft
    case deleteLeft
    case deleteRight
    case skip

    public var displayName: String {
        switch self {
        case .copyLeftToRight: return "复制到右侧 →"
        case .copyRightToLeft: return "← 复制到左侧"
        case .deleteLeft: return "删除左侧"
        case .deleteRight: return "删除右侧"
        case .skip: return "跳过"
        }
    }
}

/// Single comparison row between left and right trees.
public struct SyncDiffItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let relativePath: String
    public let isDirectory: Bool
    public let leftURL: URL?
    public let rightURL: URL?
    public let leftSize: Int64?
    public let rightSize: Int64?
    public let leftModified: Date?
    public let rightModified: Date?
    public let status: SyncDiffStatus
    public var action: SyncItemAction

    public init(
        relativePath: String,
        isDirectory: Bool,
        leftURL: URL?,
        rightURL: URL?,
        leftSize: Int64?,
        rightSize: Int64?,
        leftModified: Date?,
        rightModified: Date?,
        status: SyncDiffStatus,
        action: SyncItemAction
    ) {
        self.id = relativePath
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.leftURL = leftURL
        self.rightURL = rightURL
        self.leftSize = leftSize
        self.rightSize = rightSize
        self.leftModified = leftModified
        self.rightModified = rightModified
        self.status = status
        self.action = action
    }
}

/// Configuration for directory comparison and sync.
public struct SyncOptions: Sendable {
    public var comparisonMode: SyncComparisonMode
    public var preset: SyncPresetDirection
    public var ignorePatterns: [String]
    public var includeHidden: Bool
    public var mtimeToleranceSeconds: TimeInterval
    public var moveDeletedToTrash: Bool

    public init(
        comparisonMode: SyncComparisonMode = .dateAndSize,
        preset: SyncPresetDirection = .leftToRightIncremental,
        ignorePatterns: [String] = [".DS_Store", ".Trash", ".Spotlight-V100", ".fseventsd"],
        includeHidden: Bool = false,
        mtimeToleranceSeconds: TimeInterval = 2.0,
        moveDeletedToTrash: Bool = true
    ) {
        self.comparisonMode = comparisonMode
        self.preset = preset
        self.ignorePatterns = ignorePatterns
        self.includeHidden = includeHidden
        self.mtimeToleranceSeconds = mtimeToleranceSeconds
        self.moveDeletedToTrash = moveDeletedToTrash
    }
}

/// Result summary after executing a sync plan.
public struct SyncExecutionReport: Sendable {
    public var copiedToRight: Int = 0
    public var copiedToLeft: Int = 0
    public var deletedLeft: Int = 0
    public var deletedRight: Int = 0
    public var skipped: Int = 0
    public var errors: [String] = []

    public init(
        copiedToRight: Int = 0,
        copiedToLeft: Int = 0,
        deletedLeft: Int = 0,
        deletedRight: Int = 0,
        skipped: Int = 0,
        errors: [String] = []
    ) {
        self.copiedToRight = copiedToRight
        self.copiedToLeft = copiedToLeft
        self.deletedLeft = deletedLeft
        self.deletedRight = deletedRight
        self.skipped = skipped
        self.errors = errors
    }
}
