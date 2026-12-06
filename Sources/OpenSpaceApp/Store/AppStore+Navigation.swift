import AppKit
import Foundation
import OpenSpaceCore

/// Navigation, directory loading, file watching, selection, and Quick Look coordination.
extension AppStore {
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
        if case .local(let localURL) = location {
            recordRecentDirectory(localURL)
        }
        saveSession()
        loadPane(targetID)
    }

    func recordRecentDirectory(_ url: URL) {
        let std = url.standardizedFileURL
        recentDirectories.removeAll { $0.standardizedFileURL.path == std.path }
        recentDirectories.insert(std, at: 0)
        if recentDirectories.count > 20 {
            recentDirectories = Array(recentDirectories.prefix(20))
        }
        persistence.saveRecentPaths(recentDirectories.map(\.path))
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

    func setSort(field: FileSortField, direction: SortOrderDirection? = nil, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let idx = panes.firstIndex(where: { $0.id == targetID }) else { return }
        var tab = panes[idx].activeTab
        if let direction {
            tab.sortConfig.field = field
            tab.sortConfig.direction = direction
        } else if tab.sortConfig.field == field {
            tab.sortConfig.direction = tab.sortConfig.direction.toggled
        } else {
            tab.sortConfig.field = field
            tab.sortConfig.direction = (field == .dateModified || field == .dateCreated || field == .size) ? .descending : .ascending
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
                    self.applyLoadedItems(items, for: paneID)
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
                    self.applyLoadedItems(children, for: paneID)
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
                    let sorted = FileSystemService.sortItems(mapped, by: sort)
                    self.applyLoadedItems(sorted, for: paneID)
                } catch {
                    guard !Task.isCancelled else { return }
                    self.itemsByPane[paneID] = []
                    self.errorByPane[paneID] = error.localizedDescription
                    self.loadingByPane[paneID] = false
                }
            }
        }
    }

    private func applyLoadedItems(_ items: [FileItem], for paneID: UUID) {
        itemsByPane[paneID] = items
        loadingByPane[paneID] = false

        // Preserve any still-valid selection across directory refreshes.
        if let existing = selectionByPane[paneID], !existing.isEmpty {
            let validIDs = Set(items.map(\.id))
            let retained = existing.intersection(validIDs)
            if retained != existing {
                selectionByPane[paneID] = retained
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

    func setSelection(_ ids: Set<String>, in paneID: UUID) {
        activePaneID = paneID
        if selectionByPane[paneID] != ids {
            selectionByPane[paneID] = ids
            if let first = ids.first {
                lastAnchorByPane[paneID] = first
            }
            syncQuickLookWithSelection()
        }
    }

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

    func syncQuickLookWithSelection() {
        guard quickLookController.isPanelVisible else { return }
        let localURLs = selectedLocalURLs(for: activePaneID)
        if !localURLs.isEmpty {
            quickLookController.updateSelection(urls: localURLs)
        }
    }
}
