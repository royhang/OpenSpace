import AppKit
import Foundation
import Observation
import OpenSpaceCore

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct PendingConflictSession: Identifiable {
    let id = UUID()
    let urls: [URL]
    let destinationDir: URL
    let isMove: Bool
    let conflicts: [FileConflictItem]
    let completion: (@MainActor () -> Void)?
}

/// Central @MainActor observable store coordinating panes, tabs, filesystem actions,
/// stash shelf, transfers, Quick Look, workspaces, and remote connections.
/// Logic is partitioned across `AppStore+Navigation`, `AppStore+FileOperations`, and `AppStore+Tools`.
@MainActor
@Observable
final class AppStore {
    // MARK: - Core Layout & Panes
    var layoutMode: PaneLayoutMode = .single
    var panes: [PaneState] = []
    var activePaneID: UUID

    // MARK: - Per-Pane Runtime State
    var itemsByPane: [UUID: [FileItem]] = [:]
    var selectionByPane: [UUID: Set<String>] = [:]
    var lastAnchorByPane: [UUID: String] = [:]
    var loadingByPane: [UUID: Bool] = [:]
    var errorByPane: [UUID: String] = [:]
    var folderSizes: [URL: Int64] = [:]
    var archiveEntriesCache: [URL: [ArchiveEntry]] = [:]

    // MARK: - Shell Visibility & Persisted Collections
    var showSidebar: Bool = true
    var showStashShelf: Bool = false
    var favorites: [FavoriteItem] = []
    var workspaces: [WorkspaceConfig] = []
    var mountedVolumes: [MountedVolumeInfo] = []
    var remoteProfiles: [RemoteConnectionProfile] = []
    var stashItems: [StashItem] = []
    var recentDirectories: [URL] = []
    var settings: AppSettings = AppSettings()

    // MARK: - Clipboard, Dragging, Transfers & Undo
    var clipboard: FileClipboardState?
    var draggingURLs: [URL] = []
    var transferTasks: [TransferTaskItem] = []
    var undoStack: [UndoRecord] = []

    // MARK: - Inline Editing & Modals
    var renamingItemID: String?
    var editingPathPaneID: UUID?
    var focusFilterPaneID: UUID?

    var showBatchRenameSheet: Bool = false
    var showFolderSyncSheet: Bool = false
    var showRemoteManagerSheet: Bool = false
    var showSearchSheet: Bool = false
    var showQuickJumpSheet: Bool = false
    var showWorkspaceSheet: Bool = false
    var showTransferPopover: Bool = false
    var inspectorItem: FileItem?
    var permanentDeleteConfirmationURLs: [URL]?
    var pendingConflictSession: PendingConflictSession?
    var toastMessage: ToastMessage?

    // MARK: - Services & Controllers
    let fileService = FileSystemService()
    let archiveService = ArchiveService()
    let searchService = SearchService()
    let batchRenameService = BatchRenameService()
    let folderSyncService = FolderSyncService()
    let folderSizeService = FolderSizeService()
    let remoteService = RemoteService()
    let pathCompletionService = PathCompletionService()
    let persistence: PersistenceService
    let quickLookController = QuickLookController()

    var watchers: [UUID: DirectoryWatcher] = [:]
    var loadTasks: [UUID: Task<Void, Never>] = [:]
    var transferTaskHandles: [UUID: Task<Void, Never>] = [:]
    private var toastDismissTask: Task<Void, Never>?
    private var workspaceObservers: [NSObjectProtocol] = []

    init(persistence: PersistenceService = PersistenceService()) {
        self.persistence = persistence
        let loadedSettings = persistence.loadSettings()
        self.settings = loadedSettings
        self.favorites = persistence.loadFavorites()
        self.workspaces = persistence.loadWorkspaces()
        self.remoteProfiles = persistence.loadRemotes()
        self.stashItems = persistence.loadStash()
        self.recentDirectories = persistence.loadRecentPaths()
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }

        let home = FileManager.default.homeDirectoryForCurrentUser
        let desktop = home.appendingPathComponent("Desktop")
        let downloads = home.appendingPathComponent("Downloads")
        let documents = home.appendingPathComponent("Documents")

        if let session = persistence.loadSession(), !session.panes.isEmpty {
            self.layoutMode = session.layoutMode
            var restoredPanes = session.panes
            let fallbackDirs = [home, desktop, downloads, documents]
            while restoredPanes.count < 4 {
                let dir = fallbackDirs[restoredPanes.count % fallbackDirs.count]
                restoredPanes.append(PaneState(defaultLocation: .local(dir)))
            }
            self.panes = Array(restoredPanes.prefix(4))
            self.activePaneID = restoredPanes.contains(where: { $0.id == session.activePaneID })
                ? session.activePaneID
                : restoredPanes[0].id
            self.showSidebar = session.showSidebar
            self.showStashShelf = session.showStashShelf
        } else {
            self.layoutMode = loadedSettings.defaultLayout
            self.showStashShelf = false
            let defaultPanes = [
                PaneState(defaultLocation: .local(home)),
                PaneState(defaultLocation: .local(desktop)),
                PaneState(defaultLocation: .local(downloads)),
                PaneState(defaultLocation: .local(documents))
            ]
            self.panes = defaultPanes
            self.activePaneID = defaultPanes[0].id
        }

        refreshVolumes()
        installWorkspaceObservers()
        refreshAllVisiblePanes()
    }

    // MARK: - Computed Helpers

    var visiblePanes: [PaneState] {
        Array(panes.prefix(layoutMode.visiblePaneCount))
    }

    var activePane: PaneState {
        panes.first(where: { $0.id == activePaneID }) ?? panes[0]
    }

    var secondaryPane: PaneState? {
        let visible = visiblePanes
        guard visible.count > 1 else { return nil }
        guard let idx = visible.firstIndex(where: { $0.id == activePaneID }) else {
            return visible.first
        }
        return visible[(idx + 1) % visible.count]
    }

    var activeItems: [FileItem] {
        filteredItems(for: activePaneID)
    }

    func pane(for id: UUID) -> PaneState? {
        panes.first(where: { $0.id == id })
    }

    func filteredItems(for paneID: UUID) -> [FileItem] {
        let raw = itemsByPane[paneID] ?? []
        guard let pane = pane(for: paneID) else { return raw }
        return searchService.filter(raw, query: pane.activeTab.filterText)
    }

    func selectedItems(for paneID: UUID) -> [FileItem] {
        let selectedIDs = selectionByPane[paneID] ?? []
        return filteredItems(for: paneID).filter { selectedIDs.contains($0.id) }
    }

    func selectedLocalURLs(for paneID: UUID) -> [URL] {
        selectedItems(for: paneID).compactMap { item in
            if case .local = item.source { return item.url }
            return nil
        }
    }

    var activeLocalDirectory: URL? {
        activePane.activeTab.location.localURL
    }

    var secondaryLocalDirectory: URL? {
        secondaryPane?.activeTab.location.localURL
    }

    var activeTransferCount: Int {
        transferTasks.filter { !$0.status.isFinished }.count
    }

    // MARK: - Layout & Pane Focus

    func setLayout(_ mode: PaneLayoutMode) {
        layoutMode = mode
        if !visiblePanes.contains(where: { $0.id == activePaneID }), let first = visiblePanes.first {
            activePaneID = first.id
        }
        saveSession()
        refreshAllVisiblePanes()
    }

    func focusPane(_ paneID: UUID) {
        guard activePaneID != paneID else { return }
        activePaneID = paneID
        saveSession()
    }

    func focusNextPane() {
        let visible = visiblePanes
        guard visible.count > 1,
              let idx = visible.firstIndex(where: { $0.id == activePaneID }) else { return }
        let next = visible[(idx + 1) % visible.count]
        activePaneID = next.id
        saveSession()
    }

    // MARK: - Tabs

    func addTab(in paneID: UUID? = nil, location: PaneLocation? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        panes[idx].addTab(location: location)
        activePaneID = targetID
        saveSession()
        loadPane(targetID)
    }

    func selectTab(_ tabID: UUID, in paneID: UUID) {
        guard let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        panes[idx].activeTabID = tabID
        activePaneID = paneID
        selectionByPane[paneID] = []
        saveSession()
        loadPane(paneID)
    }

    func closeTab(_ tabID: UUID, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        if panes[idx].tabs.first(where: { $0.id == tabID })?.isLocked == true {
            showToast("标签页已锁定，请先解锁再关闭", isError: true)
            return
        }
        if panes[idx].closeTab(id: tabID) {
            selectionByPane[targetID] = []
            saveSession()
            loadPane(targetID)
        }
    }

    func duplicateTab(_ tabID: UUID, in paneID: UUID) {
        guard let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        _ = panes[idx].duplicateTab(id: tabID)
        saveSession()
        loadPane(paneID)
    }

    func toggleTabLock(_ tabID: UUID, in paneID: UUID) {
        guard let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        panes[idx].toggleLock(id: tabID)
        saveSession()
    }

    func closeOtherTabs(keeping tabID: UUID, in paneID: UUID) {
        guard let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        panes[idx].closeOtherTabs(keeping: tabID)
        saveSession()
        loadPane(paneID)
    }

    // MARK: - Settings, Toast & Session

    func updateSettings(_ updated: AppSettings) {
        settings = updated
        persistence.saveSettings(updated)
    }

    func showToast(_ text: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toastMessage = ToastMessage(text: text, isError: isError)
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(3.0))
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    func saveSession() {
        let snapshot = AppSessionSnapshot(
            layoutMode: layoutMode,
            panes: panes,
            activePaneID: activePaneID,
            showSidebar: showSidebar,
            showStashShelf: showStashShelf
        )
        persistence.saveSession(snapshot)
    }

    private func installWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification
        ]
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshVolumes()
                }
            }
            workspaceObservers.append(token)
        }
    }
}
