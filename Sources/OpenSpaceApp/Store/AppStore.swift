import AppKit
import Foundation
import Observation
import OpenSpaceCore

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Central @MainActor observable store coordinating panes, tabs, filesystem actions,
/// stash shelf, transfers, Quick Look, workspaces, and remote connections.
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
    var showWorkspaceSheet: Bool = false
    var showTransferPopover: Bool = false
    var inspectorItem: FileItem?
    var permanentDeleteConfirmationURLs: [URL]?
    var toastMessage: ToastMessage?

    // MARK: - Services & Controllers
    let fileService = FileSystemService()
    let archiveService = ArchiveService()
    let searchService = SearchService()
    let batchRenameService = BatchRenameService()
    let folderSyncService = FolderSyncService()
    let folderSizeService = FolderSizeService()
    let remoteService = RemoteService()
    let persistence: PersistenceService
    let quickLookController = QuickLookController()

    private var watchers: [UUID: DirectoryWatcher] = [:]
    private var loadTasks: [UUID: Task<Void, Never>] = [:]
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

    // MARK: - Navigation & Listing

    func navigate(paneID: UUID? = nil, to location: PaneLocation) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }

        if panes[idx].activeTab.isLocked {
            // QSpace behavior: navigating inside a locked tab opens a new tab instead.
            panes[idx].addTab(location: location)
        } else {
            var tab = panes[idx].activeTab
            tab.navigate(to: location)
            panes[idx].activeTab = tab
        }

        activePaneID = targetID
        selectionByPane[targetID] = []
        lastAnchorByPane[targetID] = nil
        renamingItemID = nil
        saveSession()
        loadPane(targetID)
    }

    func navigateToPathString(_ rawPath: String, in paneID: UUID) {
        let expanded = (rawPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return }
        let url = URL(fileURLWithPath: expanded)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            if isDir.boolValue {
                navigate(paneID: paneID, to: .local(url))
            } else if ArchiveFormat.isSupportedArchive(url) {
                navigate(paneID: paneID, to: .archive(archiveURL: url, innerPath: ""))
            } else {
                navigate(paneID: paneID, to: .local(url.deletingLastPathComponent()))
                selectionByPane[paneID] = [url.standardizedFileURL.path]
            }
        } else {
            showToast("路径不存在：\(expanded)", isError: true)
        }
    }

    func goBack(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        guard tab.goBack() else { return }
        panes[idx].activeTab = tab
        selectionByPane[targetID] = []
        saveSession()
        loadPane(targetID)
    }

    func goForward(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        guard tab.goForward() else { return }
        panes[idx].activeTab = tab
        selectionByPane[targetID] = []
        saveSession()
        loadPane(targetID)
    }

    func goUp(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        if let parent = panes[idx].activeTab.parentLocation() {
            navigate(paneID: targetID, to: parent)
        }
    }

    func setViewMode(_ mode: FileViewMode, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        tab.viewMode = mode
        panes[idx].activeTab = tab
        saveSession()
    }

    func setSort(field: FileSortField, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        if tab.sortConfig.field == field {
            tab.sortConfig.direction = tab.sortConfig.direction.toggled
        } else {
            tab.sortConfig.field = field
            tab.sortConfig.direction = field == .dateModified || field == .dateCreated || field == .size ? .descending : .ascending
        }
        panes[idx].activeTab = tab
        saveSession()
        loadPane(targetID)
    }

    func toggleFoldersFirst(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        tab.sortConfig.foldersFirst.toggle()
        panes[idx].activeTab = tab
        saveSession()
        loadPane(targetID)
    }

    func toggleShowHidden(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        tab.showHidden.toggle()
        panes[idx].activeTab = tab
        saveSession()
        loadPane(targetID)
    }

    func setFilterText(_ text: String, in paneID: UUID) {
        guard let idx = panes.firstIndex(where: { $0.id == paneID }) else { return }
        var tab = panes[idx].activeTab
        tab.filterText = text
        panes[idx].activeTab = tab
    }

    func refreshAllVisiblePanes() {
        let visibleIDs = Set(visiblePanes.map(\.id))
        for (id, watcher) in watchers where !visibleIDs.contains(id) {
            watcher.stop()
            watchers.removeValue(forKey: id)
        }
        for pane in visiblePanes {
            loadPane(pane.id)
        }
    }

    func loadPane(_ paneID: UUID) {
        guard let pane = pane(for: paneID) else { return }
        let tab = pane.activeTab
        let location = tab.location
        let showHidden = tab.showHidden
        let sort = tab.sortConfig

        loadTasks[paneID]?.cancel()
        loadingByPane[paneID] = true
        errorByPane[paneID] = nil

        switch location {
        case .local(let url):
            setupWatcher(for: paneID, url: url)
            loadTasks[paneID] = Task {
                do {
                    let fileSvc = self.fileService
                    let items = try await Task.detached(priority: .userInitiated) {
                        try fileSvc.listDirectory(at: url, showHidden: showHidden, sort: sort)
                    }.value
                    guard !Task.isCancelled else { return }
                    self.itemsByPane[paneID] = items
                    self.loadingByPane[paneID] = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.itemsByPane[paneID] = []
                    self.errorByPane[paneID] = error.localizedDescription
                    self.loadingByPane[paneID] = false
                }
            }

        case .archive(let archiveURL, let innerPath):
            watchers[paneID]?.stop()
            watchers.removeValue(forKey: paneID)
            loadTasks[paneID] = Task {
                do {
                    let entries: [ArchiveEntry]
                    if let cached = self.archiveEntriesCache[archiveURL] {
                        entries = cached
                    } else {
                        entries = try await self.archiveService.listEntries(of: archiveURL)
                        self.archiveEntriesCache[archiveURL] = entries
                    }
                    guard !Task.isCancelled else { return }
                    let children = self.archiveService.children(
                        of: entries,
                        atVirtualPath: innerPath,
                        archiveURL: archiveURL,
                        sort: sort
                    )
                    self.itemsByPane[paneID] = children
                    self.loadingByPane[paneID] = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.itemsByPane[paneID] = []
                    self.errorByPane[paneID] = error.localizedDescription
                    self.loadingByPane[paneID] = false
                }
            }

        case .remote(let profileID, let remotePath):
            watchers[paneID]?.stop()
            watchers.removeValue(forKey: paneID)
            guard let profile = remoteProfiles.first(where: { $0.id == profileID }) else {
                errorByPane[paneID] = "找不到远程连接配置"
                loadingByPane[paneID] = false
                return
            }
            let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
            loadTasks[paneID] = Task {
                do {
                    let entries = try await self.remoteService.listDirectory(
                        profile: profile,
                        path: remotePath,
                        password: password
                    )
                    guard !Task.isCancelled else { return }
                    let mapped = entries.map { entry in
                        FileItem(
                            id: "remote://\(profile.id.uuidString)\(entry.path)",
                            url: URL(fileURLWithPath: entry.path),
                            name: entry.name,
                            isDirectory: entry.isDirectory,
                            isHidden: entry.name.hasPrefix("."),
                            size: entry.size,
                            modificationDate: entry.modificationDate,
                            kindDescription: entry.isDirectory ? "远程文件夹" : "远程文件",
                            permissionsOctal: entry.permissions,
                            source: .remote(profileID: profile.id, remotePath: entry.path)
                        )
                    }.filter { showHidden || !$0.isHidden }
                    self.itemsByPane[paneID] = FileSystemService.sortItems(mapped, by: sort)
                    self.loadingByPane[paneID] = false
                } catch {
                    guard !Task.isCancelled else { return }
                    self.itemsByPane[paneID] = []
                    self.errorByPane[paneID] = error.localizedDescription
                    self.loadingByPane[paneID] = false
                }
            }
        }
    }

    private func setupWatcher(for paneID: UUID, url: URL) {
        let watcher = watchers[paneID] ?? DirectoryWatcher()
        watchers[paneID] = watcher
        watcher.start(watching: url) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.pane(for: paneID)?.activeTab.location == .local(url) {
                    self.loadPane(paneID)
                }
            }
        }
    }

    // MARK: - Selection

    func selectItem(
        _ item: FileItem,
        in paneID: UUID,
        extending: Bool,
        toggling: Bool
    ) {
        activePaneID = paneID
        let items = filteredItems(for: paneID)
        var current = selectionByPane[paneID] ?? []

        if toggling {
            if current.contains(item.id) {
                current.remove(item.id)
            } else {
                current.insert(item.id)
            }
            lastAnchorByPane[paneID] = item.id
        } else if extending,
                  let anchorID = lastAnchorByPane[paneID],
                  let anchorIndex = items.firstIndex(where: { $0.id == anchorID }),
                  let targetIndex = items.firstIndex(where: { $0.id == item.id }) {
            let range = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
            current = Set(items[range].map(\.id))
        } else {
            current = [item.id]
            lastAnchorByPane[paneID] = item.id
        }

        selectionByPane[paneID] = current
        syncQuickLookWithSelection()
    }

    func clearSelection(in paneID: UUID) {
        selectionByPane[paneID] = []
        activePaneID = paneID
    }

    func selectAll(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        let items = filteredItems(for: targetID)
        selectionByPane[targetID] = Set(items.map(\.id))
        syncQuickLookWithSelection()
    }

    func moveSelection(delta: Int) {
        let items = filteredItems(for: activePaneID)
        guard !items.isEmpty else { return }

        let current = selectionByPane[activePaneID] ?? []
        let nextIndex: Int
        if let firstSelected = current.first,
           let currentIndex = items.firstIndex(where: { $0.id == firstSelected }) {
            nextIndex = max(0, min(items.count - 1, currentIndex + delta))
        } else {
            nextIndex = delta >= 0 ? 0 : items.count - 1
        }

        let target = items[nextIndex]
        selectionByPane[activePaneID] = [target.id]
        lastAnchorByPane[activePaneID] = target.id
        syncQuickLookWithSelection()
    }

    // MARK: - Open & Quick Look

    func openSelected(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        let selected = selectedItems(for: targetID)
        guard let first = selected.first else { return }
        if selected.count == 1 {
            openItem(first, in: targetID)
        } else {
            for item in selected where !item.isNavigableFolder {
                openItem(item, in: targetID)
            }
        }
    }

    func openItem(_ item: FileItem, in paneID: UUID) {
        activePaneID = paneID
        switch item.source {
        case .local:
            if item.isNavigableFolder {
                navigate(paneID: paneID, to: .local(item.url))
            } else if item.isArchive {
                navigate(paneID: paneID, to: .archive(archiveURL: item.url, innerPath: ""))
            } else {
                NSWorkspace.shared.open(item.url)
            }

        case .archive(let archiveURL, let innerPath):
            if item.isDirectory {
                navigate(paneID: paneID, to: .archive(archiveURL: archiveURL, innerPath: innerPath))
            } else {
                Task {
                    do {
                        let tempDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("OpenSpacePreview/\(UUID().uuidString)", isDirectory: true)
                        let extracted = try await archiveService.extractEntry(
                            archiveURL: archiveURL,
                            entryPath: innerPath,
                            to: tempDir
                        )
                        NSWorkspace.shared.open(extracted)
                    } catch {
                        showToast("打开压缩包内文件失败：\(error.localizedDescription)", isError: true)
                    }
                }
            }

        case .remote(let profileID, let remotePath):
            if item.isDirectory {
                navigate(paneID: paneID, to: .remote(profileID: profileID, path: remotePath))
            } else if let profile = remoteProfiles.first(where: { $0.id == profileID }) {
                Task {
                    do {
                        let tempDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("OpenSpaceRemote/\(UUID().uuidString)", isDirectory: true)
                        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                        let localFile = tempDir.appendingPathComponent(item.name)
                        let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
                        let downloaded = try await remoteService.downloadFile(
                            profile: profile,
                            remotePath: remotePath,
                            to: localFile,
                            password: password
                        )
                        NSWorkspace.shared.open(downloaded)
                    } catch {
                        showToast("下载远程文件失败：\(error.localizedDescription)", isError: true)
                    }
                }
            }
        }
    }

    func toggleQuickLook() {
        if quickLookController.isPanelVisible {
            quickLookController.toggle(urls: [])
            return
        }
        let selected = selectedItems(for: activePaneID)
        guard !selected.isEmpty else { return }

        let localURLs = selected.compactMap { item -> URL? in
            if case .local = item.source { return item.url }
            return nil
        }
        if !localURLs.isEmpty {
            quickLookController.toggle(urls: localURLs)
            return
        }

        // Extract archive or download remote first item for Quick Look preview.
        guard let first = selected.first, !first.isDirectory else { return }
        switch first.source {
        case .archive(let archiveURL, let innerPath):
            Task {
                if let extracted = try? await archiveService.extractEntry(
                    archiveURL: archiveURL,
                    entryPath: innerPath,
                    to: FileManager.default.temporaryDirectory.appendingPathComponent("OpenSpaceQL/\(UUID().uuidString)")
                ) {
                    quickLookController.toggle(urls: [extracted])
                }
            }
        case .remote(let profileID, let remotePath):
            if let profile = remoteProfiles.first(where: { $0.id == profileID }) {
                Task {
                    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OpenSpaceQL/\(UUID().uuidString)")
                    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    let target = tempDir.appendingPathComponent(first.name)
                    let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
                    if let downloaded = try? await remoteService.downloadFile(
                        profile: profile,
                        remotePath: remotePath,
                        to: target,
                        password: password
                    ) {
                        quickLookController.toggle(urls: [downloaded])
                    }
                }
            }
        case .local:
            break
        }
    }

    private func syncQuickLookWithSelection() {
        guard quickLookController.isPanelVisible else { return }
        let localURLs = selectedLocalURLs(for: activePaneID)
        if !localURLs.isEmpty {
            quickLookController.updateSelection(urls: localURLs)
        }
    }

    // MARK: - Local File Mutations

    func createNewFolder(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let loc = pane(for: targetID)?.activeTab.location else { return }

        switch loc {
        case .local(let dirURL):
            do {
                let created = try fileService.createFolder(in: dirURL)
                undoStack.append(.create(createdURL: created))
                loadPane(targetID)
                selectionByPane[targetID] = [created.standardizedFileURL.path]
                renamingItemID = created.standardizedFileURL.path
            } catch {
                showToast("新建文件夹失败：\(error.localizedDescription)", isError: true)
            }
        case .remote(let profileID, let path):
            guard let profile = remoteProfiles.first(where: { $0.id == profileID }) else { return }
            let newPath = (path.hasSuffix("/") ? path : path + "/") + "new_folder_\(Int(Date().timeIntervalSince1970))"
            let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
            Task {
                do {
                    try await remoteService.createDirectory(profile: profile, path: newPath, password: password)
                    loadPane(targetID)
                    showToast("已在远程创建文件夹")
                } catch {
                    showToast("远程新建文件夹失败：\(error.localizedDescription)", isError: true)
                }
            }
        case .archive:
            showToast("压缩包视图为只读，请先解压后再修改", isError: true)
        }
    }

    func createNewFile(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let dirURL = pane(for: targetID)?.activeTab.location.localURL else {
            showToast("当前位置不支持新建空白文件", isError: true)
            return
        }
        do {
            let created = try fileService.createFile(in: dirURL)
            undoStack.append(.create(createdURL: created))
            loadPane(targetID)
            selectionByPane[targetID] = [created.standardizedFileURL.path]
            renamingItemID = created.standardizedFileURL.path
        } catch {
            showToast("新建文件失败：\(error.localizedDescription)", isError: true)
        }
    }

    func beginInlineRename() {
        let selected = selectedItems(for: activePaneID)
        guard let first = selected.first, case .local = first.source else { return }
        renamingItemID = first.id
    }

    func cancelInlineRename() {
        renamingItemID = nil
    }

    func commitInlineRename(item: FileItem, newName: String) {
        renamingItemID = nil
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        do {
            let renamedURL = try fileService.rename(itemAt: item.url, to: trimmed)
            undoStack.append(.rename(from: item.url, to: renamedURL))
            refreshAllVisiblePanes()
            selectionByPane[activePaneID] = [renamedURL.standardizedFileURL.path]
        } catch {
            showToast("重命名失败：\(error.localizedDescription)", isError: true)
        }
    }

    func copySelected(from paneID: UUID? = nil) {
        let urls = selectedLocalURLs(for: paneID ?? activePaneID)
        guard !urls.isEmpty else { return }
        clipboard = FileClipboardState(urls: urls, operation: .copy)
        writeURLsToSystemPasteboard(urls)
        showToast("已复制 \(urls.count) 个项目")
    }

    func cutSelected(from paneID: UUID? = nil) {
        let urls = selectedLocalURLs(for: paneID ?? activePaneID)
        guard !urls.isEmpty else { return }
        clipboard = FileClipboardState(urls: urls, operation: .cut)
        writeURLsToSystemPasteboard(urls)
        showToast("已剪切 \(urls.count) 个项目（移动模式）")
    }

    func pasteIntoActivePane(forceMove: Bool = false) {
        guard let destDir = activeLocalDirectory else {
            showToast("目标窗格不是本地目录", isError: true)
            return
        }

        let sourceURLs: [URL]
        let isMove: Bool
        if let internalClip = clipboard, !internalClip.urls.isEmpty {
            sourceURLs = internalClip.urls
            isMove = forceMove || internalClip.operation == .cut
        } else {
            let systemURLs = readURLsFromSystemPasteboard()
            guard !systemURLs.isEmpty else { return }
            sourceURLs = systemURLs
            isMove = forceMove
        }

        performTransfer(urls: sourceURLs, to: destDir, isMove: isMove) { [weak self] in
            if isMove {
                self?.clipboard = nil
            }
        }
    }

    func copyToOtherPane() {
        guard let targetPane = secondaryPane else {
            showToast("请切换到多窗格布局以使用跨窗格传输", isError: true)
            return
        }
        let urls = selectedLocalURLs(for: activePaneID)
        guard !urls.isEmpty else { return }

        switch targetPane.activeTab.location {
        case .local(let destDir):
            performTransfer(urls: urls, to: destDir, isMove: false)
        case .remote(let profileID, let remotePath):
            uploadLocalFiles(urls, toProfileID: profileID, remoteDir: remotePath)
        case .archive:
            showToast("无法直接复制到压缩包内", isError: true)
        }
    }

    func moveToOtherPane() {
        guard let targetPane = secondaryPane else {
            showToast("请切换到多窗格布局以使用跨窗格传输", isError: true)
            return
        }
        guard let destDir = targetPane.activeTab.location.localURL else {
            showToast("另一窗格不是本地目录", isError: true)
            return
        }
        let urls = selectedLocalURLs(for: activePaneID)
        guard !urls.isEmpty else { return }
        performTransfer(urls: urls, to: destDir, isMove: true)
    }

    func duplicateSelected() {
        let urls = selectedLocalURLs(for: activePaneID)
        guard !urls.isEmpty else { return }
        do {
            let created = try fileService.duplicateItems(urls)
            undoStack.append(.copy(createdURLs: created))
            refreshAllVisiblePanes()
            showToast("已创建 \(created.count) 个副本")
        } catch {
            showToast("创建副本失败：\(error.localizedDescription)", isError: true)
        }
    }

    func trashSelected(in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        let selected = selectedItems(for: targetID)
        guard !selected.isEmpty else { return }

        if case .remote(let profileID, _) = pane(for: targetID)?.activeTab.location,
           let profile = remoteProfiles.first(where: { $0.id == profileID }) {
            let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
            Task {
                for item in selected {
                    let entry = RemoteEntry(
                        name: item.name,
                        path: item.url.path,
                        isDirectory: item.isDirectory
                    )
                    try? await remoteService.deleteItem(profile: profile, entry: entry, password: password)
                }
                loadPane(targetID)
                showToast("已删除远程项目")
            }
            return
        }

        let urls = selectedLocalURLs(for: targetID)
        guard !urls.isEmpty else { return }
        do {
            let pairs = try fileService.trashItems(urls)
            undoStack.append(.trash(pairs: pairs))
            selectionByPane[targetID] = []
            refreshAllVisiblePanes()
            showToast("已将 \(pairs.count) 项移至废纸篓")
        } catch {
            showToast("移至废纸篓失败：\(error.localizedDescription)", isError: true)
        }
    }

    func requestPermanentDeleteSelected() {
        let urls = selectedLocalURLs(for: activePaneID)
        guard !urls.isEmpty else { return }
        if settings.confirmPermanentDelete {
            permanentDeleteConfirmationURLs = urls
        } else {
            confirmPermanentDelete(urls: urls)
        }
    }

    func confirmPermanentDelete(urls: [URL]) {
        permanentDeleteConfirmationURLs = nil
        do {
            try fileService.permanentlyDeleteItems(urls)
            selectionByPane[activePaneID] = []
            refreshAllVisiblePanes()
            showToast("已永久删除 \(urls.count) 个项目")
        } catch {
            showToast("永久删除失败：\(error.localizedDescription)", isError: true)
        }
    }

    func undoLastAction() {
        guard let record = undoStack.popLast() else {
            showToast("没有可撤销的文件操作")
            return
        }
        do {
            try fileService.undo(record)
            refreshAllVisiblePanes()
            showToast(record.summary)
        } catch {
            showToast("撤销失败：\(error.localizedDescription)", isError: true)
        }
    }

    func handleDrop(
        urls: [URL],
        ontoDestination destinationDir: URL,
        inPaneID paneID: UUID,
        isCopy: Bool
    ) {
        activePaneID = paneID
        guard !urls.isEmpty else { return }

        if let targetLocation = pane(for: paneID)?.activeTab.location,
           case .remote(let profileID, let remotePath) = targetLocation {
            uploadLocalFiles(urls, toProfileID: profileID, remoteDir: remotePath)
            return
        }

        let filtered = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != destinationDir.standardizedFileURL }
        guard !filtered.isEmpty else { return }

        // Same volume defaults to move unless Option (isCopy) is held; cross-volume defaults to copy.
        let sameVolume = areOnSameVolume(filtered[0], destinationDir)
        let shouldMove = sameVolume && !isCopy
        performTransfer(urls: filtered, to: destinationDir, isMove: shouldMove)
    }

    private func areOnSameVolume(_ a: URL, _ b: URL) -> Bool {
        let vA = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let vB = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let vA, let vB { return vA == vB }
        return true
    }

    private func performTransfer(
        urls: [URL],
        to destinationDir: URL,
        isMove: Bool,
        completion: (@MainActor () -> Void)? = nil
    ) {
        let taskID = UUID()
        let kind: TransferKind = isMove ? .move : .copy
        let taskItem = TransferTaskItem(
            id: taskID,
            kind: kind,
            title: "\(kind.rawValue) \(urls.count) 项到 \(destinationDir.lastPathComponent)",
            detail: "准备中...",
            progress: 0,
            completedItems: 0,
            totalItems: urls.count,
            status: .running
        )
        transferTasks.insert(taskItem, at: 0)

        let policy = settings.defaultConflictPolicy
        let fileSvc = self.fileService

        let reportProgress: @Sendable (Int, Int, String) -> Void = { [weak self] done, total, name in
            Task { @MainActor [weak self] in
                self?.updateTransferProgress(id: taskID, done: done, total: total, detail: name)
            }
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                if isMove {
                    let pairs = try await Task.detached(priority: .userInitiated) {
                        try fileSvc.moveItems(urls, to: destinationDir, conflictPolicy: policy, progress: reportProgress)
                    }.value
                    undoStack.append(.move(pairs: pairs))
                } else {
                    let created = try await Task.detached(priority: .userInitiated) {
                        try fileSvc.copyItems(urls, to: destinationDir, conflictPolicy: policy, progress: reportProgress)
                    }.value
                    undoStack.append(.copy(createdURLs: created))
                }
                finishTransfer(id: taskID, status: .completed, detail: "已完成")
                completion?()
                refreshAllVisiblePanes()
                showToast("\(kind.rawValue)完成（\(urls.count) 项）")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("\(kind.rawValue)失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func updateTransferProgress(id: UUID, done: Int, total: Int, detail: String) {
        guard let idx = transferTasks.firstIndex(where: { $0.id == id }) else { return }
        transferTasks[idx].completedItems = done
        transferTasks[idx].totalItems = max(1, total)
        transferTasks[idx].progress = Double(done) / Double(max(1, total))
        transferTasks[idx].detail = detail
    }

    private func finishTransfer(id: UUID, status: TransferStatus, detail: String) {
        guard let idx = transferTasks.firstIndex(where: { $0.id == id }) else { return }
        transferTasks[idx].status = status
        transferTasks[idx].progress = status == .completed ? 1.0 : transferTasks[idx].progress
        transferTasks[idx].detail = detail
    }

    func clearFinishedTransfers() {
        transferTasks.removeAll { $0.status.isFinished }
    }

    // MARK: - Archives

    func compressSelected(format: ArchiveFormat = .zip) {
        let urls = selectedLocalURLs(for: activePaneID)
        guard let first = urls.first else { return }
        let parent = first.deletingLastPathComponent()
        let baseName = urls.count == 1 ? first.deletingPathExtension().lastPathComponent : "归档"
        let dest = fileService.uniqueDestinationURL(in: parent, for: "\(baseName).\(format.fileExtension)")

        let taskID = UUID()
        transferTasks.insert(
            TransferTaskItem(
                id: taskID,
                kind: .compress,
                title: "压缩为 \(dest.lastPathComponent)",
                detail: "正在打包 \(urls.count) 项...",
                progress: 0.3,
                totalItems: urls.count
            ),
            at: 0
        )

        Task {
            do {
                let archiveURL = try await archiveService.createArchive(from: urls, format: format, destinationURL: dest)
                finishTransfer(id: taskID, status: .completed, detail: archiveURL.lastPathComponent)
                refreshAllVisiblePanes()
                showToast("已创建压缩包 \(archiveURL.lastPathComponent)")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("压缩失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func extractArchiveToCurrentFolder(_ archiveURL: URL) {
        let baseName = archiveURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: ".tar", with: "")
        let parent = archiveURL.deletingLastPathComponent()
        let dest = fileService.uniqueDestinationURL(in: parent, for: baseName)

        let taskID = UUID()
        transferTasks.insert(
            TransferTaskItem(
                id: taskID,
                kind: .extract,
                title: "解压 \(archiveURL.lastPathComponent)",
                detail: dest.lastPathComponent,
                progress: 0.4
            ),
            at: 0
        )

        Task {
            do {
                _ = try await archiveService.extractAll(archiveURL: archiveURL, to: dest)
                finishTransfer(id: taskID, status: .completed, detail: "已完成")
                refreshAllVisiblePanes()
                showToast("已解压至 \(dest.lastPathComponent)")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("解压失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func extractSelectedArchiveEntries(archiveURL: URL, in paneID: UUID) {
        let selected = selectedItems(for: paneID)
        let entryPaths = selected.compactMap { item -> String? in
            if case .archive(_, let innerPath) = item.source { return innerPath }
            return nil
        }
        guard !entryPaths.isEmpty else { return }

        let targetDir = fileService.uniqueDestinationURL(
            in: archiveURL.deletingLastPathComponent(),
            for: "\(archiveURL.deletingPathExtension().lastPathComponent)_提取"
        )
        Task {
            do {
                for entryPath in entryPaths {
                    _ = try await archiveService.extractEntry(archiveURL: archiveURL, entryPath: entryPath, to: targetDir)
                }
                showToast("已提取 \(entryPaths.count) 项到 \(targetDir.lastPathComponent)")
            } catch {
                showToast("提取失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Folder Sizes

    func calculateFolderSizes(for paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        let folders = (itemsByPane[targetID] ?? []).filter { $0.isNavigableFolder && $0.source == .local }
        guard !folders.isEmpty else { return }

        Task {
            for folder in folders {
                let bytes = await folderSizeService.calculateSize(of: folder.url, forceRefresh: true)
                folderSizes[folder.url.standardizedFileURL] = bytes
            }
            showToast("已完成 \(folders.count) 个文件夹体积计算")
        }
    }

    // MARK: - Stash Shelf

    func addToStash(urls: [URL]) {
        var added = 0
        for url in urls {
            let std = url.standardizedFileURL
            if !stashItems.contains(where: { $0.url.standardizedFileURL == std }) {
                stashItems.append(StashItem(url: std))
                added += 1
            }
        }
        if added > 0 {
            if !showStashShelf { showStashShelf = true }
            persistence.saveStash(stashItems)
            showToast("已加入暂存架（+\(added) 项）")
        }
    }

    func removeFromStash(_ id: UUID) {
        stashItems.removeAll { $0.id == id }
        persistence.saveStash(stashItems)
    }

    func clearStash() {
        stashItems.removeAll()
        persistence.saveStash(stashItems)
    }

    func copyStashToActivePane() {
        guard let dest = activeLocalDirectory else {
            showToast("请先选中一个本地文件夹窗格", isError: true)
            return
        }
        let urls = stashItems.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        performTransfer(urls: urls, to: dest, isMove: false)
    }

    func moveStashToActivePane() {
        guard let dest = activeLocalDirectory else {
            showToast("请先选中一个本地文件夹窗格", isError: true)
            return
        }
        let urls = stashItems.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        performTransfer(urls: urls, to: dest, isMove: true) { [weak self] in
            self?.clearStash()
        }
    }

    func compressStashToZip() {
        guard let destDir = activeLocalDirectory else {
            showToast("当前窗格不是本地目录", isError: true)
            return
        }
        let urls = stashItems.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        let dest = fileService.uniqueDestinationURL(in: destDir, for: "暂存架打包.zip")
        Task {
            do {
                _ = try await archiveService.createArchive(from: urls, format: .zip, destinationURL: dest)
                refreshAllVisiblePanes()
                showToast("已将暂存架打包为 \(dest.lastPathComponent)")
            } catch {
                showToast("打包失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Favorites, Workspaces, Remotes & Volumes

    func addFavorite(url: URL) {
        let std = url.standardizedFileURL.path
        guard !favorites.contains(where: { $0.path == std }) else { return }
        let fav = FavoriteItem(name: url.lastPathComponent.isEmpty ? std : url.lastPathComponent, path: std)
        favorites.append(fav)
        persistence.saveFavorites(favorites)
        showToast("已添加到收藏：\(fav.name)")
    }

    func removeFavorite(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        persistence.saveFavorites(favorites)
    }

    func saveCurrentWorkspace(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let ws = WorkspaceConfig(name: trimmed, layoutMode: layoutMode, panes: panes)
        workspaces.insert(ws, at: 0)
        persistence.saveWorkspaces(workspaces)
        showToast("已保存工作区“\(trimmed)”")
    }

    func loadWorkspace(_ workspace: WorkspaceConfig) {
        layoutMode = workspace.layoutMode
        var loaded = workspace.panes
        while loaded.count < 4 {
            loaded.append(PaneState())
        }
        panes = Array(loaded.prefix(4))
        activePaneID = panes[0].id
        selectionByPane.removeAll()
        saveSession()
        refreshAllVisiblePanes()
        showToast("已载入工作区“\(workspace.name)”")
    }

    func deleteWorkspace(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        persistence.saveWorkspaces(workspaces)
    }

    func renameWorkspace(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[idx].name = trimmed
        workspaces[idx].updatedAt = Date()
        persistence.saveWorkspaces(workspaces)
    }

    func saveRemoteProfile(_ profile: RemoteConnectionProfile, password: String?) {
        if let idx = remoteProfiles.firstIndex(where: { $0.id == profile.id }) {
            remoteProfiles[idx] = profile
        } else {
            remoteProfiles.append(profile)
        }
        if let password, !password.isEmpty {
            try? KeychainHelper.savePassword(password, for: profile.id.uuidString)
        }
        persistence.saveRemotes(remoteProfiles)
    }

    func deleteRemoteProfile(_ id: UUID) {
        remoteProfiles.removeAll { $0.id == id }
        KeychainHelper.deletePassword(for: id.uuidString)
        persistence.saveRemotes(remoteProfiles)
    }

    func connectRemoteProfile(_ profile: RemoteConnectionProfile, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        if profile.protocolType == .smb {
            let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
            Task {
                do {
                    let mountURL = try await remoteService.mountSMB(profile: profile, password: password)
                    refreshVolumes()
                    navigate(paneID: targetID, to: .local(mountURL))
                    showToast("SMB 共享已挂载")
                } catch {
                    showToast("SMB 挂载失败：\(error.localizedDescription)", isError: true)
                }
            }
        } else {
            navigate(paneID: targetID, to: .remote(profileID: profile.id, path: profile.remotePath))
        }
    }

    func uploadLocalFiles(_ urls: [URL], toProfileID profileID: UUID, remoteDir: String) {
        guard let profile = remoteProfiles.first(where: { $0.id == profileID }) else { return }
        let password = KeychainHelper.loadPassword(for: profile.id.uuidString)
        let taskID = UUID()
        transferTasks.insert(
            TransferTaskItem(
                id: taskID,
                kind: .remoteUpload,
                title: "上传 \(urls.count) 项到 \(profile.name)",
                detail: remoteDir,
                totalItems: urls.count
            ),
            at: 0
        )

        Task {
            do {
                for (idx, url) in urls.enumerated() {
                    updateTransferProgress(id: taskID, done: idx, total: urls.count, detail: url.lastPathComponent)
                    try await remoteService.uploadFile(localURL: url, profile: profile, to: remoteDir, password: password)
                }
                finishTransfer(id: taskID, status: .completed, detail: "上传完成")
                refreshAllVisiblePanes()
                showToast("已上传 \(urls.count) 个文件")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("上传失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func refreshVolumes() {
        mountedVolumes = fileService.listMountedVolumes()
    }

    func ejectVolume(_ volume: MountedVolumeInfo) {
        Task {
            do {
                try await remoteService.unmountVolume(at: volume.url)
                refreshVolumes()
                showToast("已推出卷宗“\(volume.name)”")
            } catch {
                showToast("推出失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Utilities & External Apps

    func copySelectedPaths() {
        let items = selectedItems(for: activePaneID)
        let paths = items.map { $0.url.path }.joined(separator: "\n")
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths, forType: .string)
        showToast("已复制 \(items.count) 条路径")
    }

    func revealSelectedInFinder() {
        let urls = selectedLocalURLs(for: activePaneID)
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        } else if let dir = activeLocalDirectory {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    func openActiveInTerminal() {
        guard let dir = activeLocalDirectory else {
            showToast("当前窗格不是本地目录", isError: true)
            return
        }
        let appName = settings.preferredTerminal
        Task {
            try? await fileService.openInTerminal(directory: dir, appName: appName)
        }
    }

    func openSelectedInEditor() {
        guard let target = selectedLocalURLs(for: activePaneID).first ?? activeLocalDirectory else { return }
        let appName = settings.preferredEditor
        Task {
            try? await fileService.openInEditor(url: target, appName: appName)
        }
    }

    func toggleTag(_ tagName: String, on item: FileItem) {
        guard case .local = item.source else { return }
        var tags = item.tagNames
        if let idx = tags.firstIndex(of: tagName) {
            tags.remove(at: idx)
        } else {
            tags.append(tagName)
        }
        do {
            try fileService.setFinderTags(tags, on: item.url)
            refreshAllVisiblePanes()
            if inspectorItem?.id == item.id {
                inspectorItem = fileService.makeFileItem(from: item.url)
            }
        } catch {
            showToast("设置标签失败：\(error.localizedDescription)", isError: true)
        }
    }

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

    // MARK: - Pasteboard & Volume Observers

    private func writeURLsToSystemPasteboard(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    private func readURLsFromSystemPasteboard() -> [URL] {
        NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] ?? []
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
