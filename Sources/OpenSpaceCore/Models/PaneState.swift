import Foundation

/// State of a single file pane containing one or more tabs.
public struct PaneState: Identifiable, Codable, Sendable {
    public let id: UUID
    public var tabs: [TabState]
    public var activeTabID: UUID

    public init(
        id: UUID = UUID(),
        tabs: [TabState]? = nil,
        defaultLocation: PaneLocation = .local(FileManager.default.homeDirectoryForCurrentUser)
    ) {
        self.id = id
        let resolvedTabs: [TabState]
        if let tabs, !tabs.isEmpty {
            resolvedTabs = tabs
        } else {
            resolvedTabs = [TabState(location: defaultLocation)]
        }
        self.tabs = resolvedTabs
        self.activeTabID = resolvedTabs[0].id
    }

    public var activeTab: TabState {
        get {
            tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
        }
        set {
            if let index = tabs.firstIndex(where: { $0.id == newValue.id }) {
                tabs[index] = newValue
            }
        }
    }

    @discardableResult
    public mutating func addTab(location: PaneLocation? = nil) -> TabState {
        let targetLocation = location ?? activeTab.location
        let newTab = TabState(
            location: targetLocation,
            viewMode: activeTab.viewMode,
            sortConfig: activeTab.sortConfig,
            showHidden: activeTab.showHidden
        )
        tabs.append(newTab)
        activeTabID = newTab.id
        return newTab
    }

    @discardableResult
    public mutating func closeTab(id: UUID) -> Bool {
        guard tabs.count > 1 else { return false }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return false }
        if tabs[index].isLocked { return false }
        tabs.remove(at: index)
        if activeTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            activeTabID = tabs[nextIndex].id
        }
        return true
    }

    @discardableResult
    public mutating func duplicateTab(id: UUID) -> TabState? {
        guard let source = tabs.first(where: { $0.id == id }) else { return nil }
        var copy = TabState(
            location: source.location,
            viewMode: source.viewMode,
            sortConfig: source.sortConfig,
            showHidden: source.showHidden,
            isLocked: false,
            filterText: ""
        )
        copy.history = source.history
        copy.historyIndex = source.historyIndex
        if let idx = tabs.firstIndex(where: { $0.id == id }) {
            tabs.insert(copy, at: idx + 1)
        } else {
            tabs.append(copy)
        }
        activeTabID = copy.id
        return copy
    }

    public mutating func toggleLock(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].isLocked.toggle()
    }

    public mutating func closeOtherTabs(keeping id: UUID) {
        tabs.removeAll { $0.id != id && !$0.isLocked }
        if !tabs.contains(where: { $0.id == activeTabID }), let first = tabs.first {
            activeTabID = first.id
        }
    }
}
