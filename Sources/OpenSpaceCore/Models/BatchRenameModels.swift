import Foundation

/// Portion of a filename a rename rule targets.
public enum RenameTargetScope: String, CaseIterable, Codable, Sendable {
    case stemOnly
    case fullName
    case extensionOnly

    public var displayName: String {
        switch self {
        case .stemOnly: return "仅文件名"
        case .fullName: return "完整名称"
        case .extensionOnly: return "仅扩展名"
        }
    }
}

/// Case transformation strategies.
public enum CaseTransformMode: String, CaseIterable, Codable, Sendable {
    case uppercase
    case lowercase
    case titleCase
    case camelCase
    case snakeCase
    case kebabCase

    public var displayName: String {
        switch self {
        case .uppercase: return "全部大写 (UPPER)"
        case .lowercase: return "全部小写 (lower)"
        case .titleCase: return "首字母大写 (Title Case)"
        case .camelCase: return "小驼峰 (camelCase)"
        case .snakeCase: return "下划线 (snake_case)"
        case .kebabCase: return "短横线 (kebab-case)"
        }
    }
}

/// Composable batch rename rule applied in sequence.
public enum BatchRenameRule: Identifiable, Codable, Hashable, Sendable {
    case findReplace(
        id: UUID = UUID(),
        find: String,
        replace: String,
        isRegex: Bool = false,
        caseSensitive: Bool = false,
        scope: RenameTargetScope = .stemOnly
    )
    case prefixSuffix(
        id: UUID = UUID(),
        prefix: String,
        suffix: String,
        applyToFullName: Bool = false
    )
    case numbering(
        id: UUID = UUID(),
        template: String = "{name}_{n}",
        start: Int = 1,
        step: Int = 1,
        padding: Int = 3
    )
    case caseTransform(
        id: UUID = UUID(),
        mode: CaseTransformMode,
        scope: RenameTargetScope = .stemOnly
    )
    case changeExtension(
        id: UUID = UUID(),
        newExtension: String,
        lowercaseOnly: Bool = false
    )

    public var id: UUID {
        switch self {
        case .findReplace(let id, _, _, _, _, _),
             .prefixSuffix(let id, _, _, _),
             .numbering(let id, _, _, _, _),
             .caseTransform(let id, _, _),
             .changeExtension(let id, _, _):
            return id
        }
    }

    public var displayName: String {
        switch self {
        case .findReplace: return "查找与替换"
        case .prefixSuffix: return "添加前缀 / 后缀"
        case .numbering: return "序号模板"
        case .caseTransform: return "大小写 / 命名风格"
        case .changeExtension: return "修改扩展名"
        }
    }
}

/// Validation status for each preview row.
public enum BatchRenameStatus: Equatable, Sendable {
    case unchanged
    case ready
    case conflict(String)
    case invalid(String)

    public var isError: Bool {
        switch self {
        case .conflict, .invalid: return true
        case .unchanged, .ready: return false
        }
    }
}

/// Live preview item for batch rename.
public struct BatchRenamePreviewItem: Identifiable, Sendable {
    public let id: UUID
    public let originalURL: URL
    public let originalName: String
    public let newName: String
    public let status: BatchRenameStatus

    public init(
        id: UUID = UUID(),
        originalURL: URL,
        originalName: String,
        newName: String,
        status: BatchRenameStatus
    ) {
        self.id = id
        self.originalURL = originalURL
        self.originalName = originalName
        self.newName = newName
        self.status = status
    }
}
