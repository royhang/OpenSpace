import Foundation

/// Saved multi-pane workspace layout snapshot.
public struct WorkspaceConfig: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var layoutMode: PaneLayoutMode
    public var panes: [PaneState]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        layoutMode: PaneLayoutMode,
        panes: [PaneState],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.layoutMode = layoutMode
        self.panes = panes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension PaneState: Hashable {
    public static func == (lhs: PaneState, rhs: PaneState) -> Bool {
        lhs.id == rhs.id && lhs.tabs == rhs.tabs && lhs.activeTabID == rhs.activeTabID
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(tabs)
        hasher.combine(activeTabID)
    }
}

/// Pinned folder favorite shown in sidebar.
public struct FavoriteItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var path: String
    public var symbolName: String

    public init(id: UUID = UUID(), name: String, path: String, symbolName: String = "folder.fill") {
        self.id = id
        self.name = name
        self.path = path
        self.symbolName = symbolName
    }

    public var url: URL {
        URL(fileURLWithPath: path)
    }
}

/// Information about a mounted disk or network volume.
public struct MountedVolumeInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let totalCapacity: Int64?
    public let availableCapacity: Int64?
    public let isRemovable: Bool
    public let isEjectable: Bool
    public let isNetwork: Bool

    public init(
        id: String,
        name: String,
        url: URL,
        totalCapacity: Int64? = nil,
        availableCapacity: Int64? = nil,
        isRemovable: Bool = false,
        isEjectable: Bool = false,
        isNetwork: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.totalCapacity = totalCapacity
        self.availableCapacity = availableCapacity
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isNetwork = isNetwork
    }

    public var usedFraction: Double? {
        guard let total = totalCapacity, let available = availableCapacity, total > 0 else {
            return nil
        }
        return Double(max(0, total - available)) / Double(total)
    }
}
