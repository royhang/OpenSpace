import AppKit
import Foundation
import OpenSpaceCore

/// Archives, folder size computation, Stash Shelf, Favorites, Workspaces, Remotes, Volumes, and external tools.
extension AppStore {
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

        let handle = Task { [weak self] in
            guard let self else { return }
            defer { self.transferTaskHandles.removeValue(forKey: taskID) }
            do {
                let archiveURL = try await archiveService.createArchive(from: urls, format: format, destinationURL: dest)
                finishTransfer(id: taskID, status: .completed, detail: archiveURL.lastPathComponent)
                refreshAllVisiblePanes()
                showToast("已创建压缩包 \(archiveURL.lastPathComponent)")
            } catch is CancellationError {
                finishTransfer(id: taskID, status: .cancelled, detail: "已取消")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("压缩失败：\(error.localizedDescription)", isError: true)
            }
        }
        transferTaskHandles[taskID] = handle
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

        let handle = Task { [weak self] in
            guard let self else { return }
            defer { self.transferTaskHandles.removeValue(forKey: taskID) }
            do {
                _ = try await archiveService.extractAll(archiveURL: archiveURL, to: dest)
                finishTransfer(id: taskID, status: .completed, detail: "已完成")
                refreshAllVisiblePanes()
                showToast("已解压至 \(dest.lastPathComponent)")
            } catch is CancellationError {
                finishTransfer(id: taskID, status: .cancelled, detail: "已取消")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("解压失败：\(error.localizedDescription)", isError: true)
            }
        }
        transferTaskHandles[taskID] = handle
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
        initiateTransfer(urls: urls, to: dest, isMove: false)
    }

    func moveStashToActivePane() {
        guard let dest = activeLocalDirectory else {
            showToast("请先选中一个本地文件夹窗格", isError: true)
            return
        }
        let urls = stashItems.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        initiateTransfer(urls: urls, to: dest, isMove: true) { [weak self] in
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

        let handle = Task { [weak self] in
            guard let self else { return }
            defer { self.transferTaskHandles.removeValue(forKey: taskID) }
            do {
                for (idx, url) in urls.enumerated() {
                    try Task.checkCancellation()
                    updateTransferProgress(id: taskID, done: idx, total: urls.count, detail: url.lastPathComponent)
                    try await remoteService.uploadFile(localURL: url, profile: profile, to: remoteDir, password: password)
                }
                finishTransfer(id: taskID, status: .completed, detail: "上传完成")
                refreshAllVisiblePanes()
                showToast("已上传 \(urls.count) 个文件")
            } catch is CancellationError {
                finishTransfer(id: taskID, status: .cancelled, detail: "已取消")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("上传失败：\(error.localizedDescription)", isError: true)
            }
        }
        transferTaskHandles[taskID] = handle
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
}
