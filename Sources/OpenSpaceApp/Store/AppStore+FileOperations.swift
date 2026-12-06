import AppKit
import Foundation
import OpenSpaceCore

/// Local file CRUD, clipboard, drag-and-drop, interactive conflict handling, undo, and cancellable transfer queue.
extension AppStore {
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

    func createNewFile(template: NewFileTemplate, in paneID: UUID? = nil) {
        let targetID = paneID ?? activePaneID
        guard let dirURL = pane(for: targetID)?.activeTab.location.localURL else {
            showToast("当前位置不支持新建模板文件", isError: true)
            return
        }
        do {
            let created = try fileService.createFile(in: dirURL, template: template)
            undoStack.append(.create(createdURL: created))
            loadPane(targetID)
            selectionByPane[targetID] = [created.standardizedFileURL.path]
            renamingItemID = created.standardizedFileURL.path
        } catch {
            showToast("新建模板文件失败：\(error.localizedDescription)", isError: true)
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

        initiateTransfer(urls: sourceURLs, to: destDir, isMove: isMove) { [weak self] in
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
            initiateTransfer(urls: urls, to: destDir, isMove: false)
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
        initiateTransfer(urls: urls, to: destDir, isMove: true)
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
        initiateTransfer(urls: filtered, to: destinationDir, isMove: shouldMove)
    }

    private func areOnSameVolume(_ a: URL, _ b: URL) -> Bool {
        let vA = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let vB = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let vA, let vB { return vA == vB }
        return true
    }

    func initiateTransfer(
        urls: [URL],
        to destinationDir: URL,
        isMove: Bool,
        completion: (@MainActor () -> Void)? = nil
    ) {
        if settings.defaultConflictPolicy == .ask {
            let conflicts = fileService.detectConflicts(sources: urls, destinationDir: destinationDir)
            if !conflicts.isEmpty {
                pendingConflictSession = PendingConflictSession(
                    urls: urls,
                    destinationDir: destinationDir,
                    isMove: isMove,
                    conflicts: conflicts,
                    completion: completion
                )
                return
            }
        }
        performTransfer(
            urls: urls,
            to: destinationDir,
            isMove: isMove,
            policy: settings.defaultConflictPolicy == .ask ? .rename : settings.defaultConflictPolicy,
            completion: completion
        )
    }

    func resolveConflictAndRun(policy: FileConflictPolicy, rememberAsDefault: Bool) {
        guard let session = pendingConflictSession else { return }
        pendingConflictSession = nil
        if rememberAsDefault && policy != .ask {
            var updated = settings
            updated.defaultConflictPolicy = policy
            updateSettings(updated)
        }
        performTransfer(
            urls: session.urls,
            to: session.destinationDir,
            isMove: session.isMove,
            policy: policy,
            completion: session.completion
        )
    }

    func cancelPendingConflict() {
        pendingConflictSession = nil
    }

    func performTransfer(
        urls: [URL],
        to destinationDir: URL,
        isMove: Bool,
        policy: FileConflictPolicy? = nil,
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

        let effectivePolicy = policy ?? (settings.defaultConflictPolicy == .ask ? .rename : settings.defaultConflictPolicy)
        let fileSvc = self.fileService

        let reportProgress: @Sendable (Int, Int, String) -> Void = { [weak self] done, total, name in
            Task { @MainActor [weak self] in
                self?.updateTransferProgress(id: taskID, done: done, total: total, detail: name)
            }
        }

        let handle = Task { [weak self] in
            guard let self else { return }
            defer { self.transferTaskHandles.removeValue(forKey: taskID) }
            do {
                if isMove {
                    let pairs = try await Task.detached(priority: .userInitiated) {
                        try fileSvc.moveItems(urls, to: destinationDir, conflictPolicy: effectivePolicy, progress: reportProgress)
                    }.value
                    undoStack.append(.move(pairs: pairs))
                } else {
                    let created = try await Task.detached(priority: .userInitiated) {
                        try fileSvc.copyItems(urls, to: destinationDir, conflictPolicy: effectivePolicy, progress: reportProgress)
                    }.value
                    undoStack.append(.copy(createdURLs: created))
                }
                finishTransfer(id: taskID, status: .completed, detail: "已完成")
                completion?()
                refreshAllVisiblePanes()
                showToast("\(kind.rawValue)完成（\(urls.count) 项）")
            } catch is CancellationError {
                finishTransfer(id: taskID, status: .cancelled, detail: "已取消")
                refreshAllVisiblePanes()
                showToast("已取消\(kind.rawValue)")
            } catch {
                finishTransfer(id: taskID, status: .failed(error.localizedDescription), detail: error.localizedDescription)
                showToast("\(kind.rawValue)失败：\(error.localizedDescription)", isError: true)
            }
        }
        transferTaskHandles[taskID] = handle
    }

    func cancelTransfer(id: UUID) {
        transferTaskHandles[id]?.cancel()
        transferTaskHandles.removeValue(forKey: id)
        finishTransfer(id: id, status: .cancelled, detail: "已取消")
    }

    func updateTransferProgress(id: UUID, done: Int, total: Int, detail: String) {
        guard let idx = transferTasks.firstIndex(where: { $0.id == id }) else { return }
        transferTasks[idx].completedItems = done
        transferTasks[idx].totalItems = max(1, total)
        transferTasks[idx].progress = Double(done) / Double(max(1, total))
        transferTasks[idx].detail = detail
    }

    func finishTransfer(id: UUID, status: TransferStatus, detail: String) {
        guard let idx = transferTasks.firstIndex(where: { $0.id == id }) else { return }
        transferTasks[idx].status = status
        transferTasks[idx].progress = status == .completed ? 1.0 : transferTasks[idx].progress
        transferTasks[idx].detail = detail
    }

    func clearFinishedTransfers() {
        transferTasks.removeAll { $0.status.isFinished }
    }

    // MARK: - Pasteboard Helpers

    private func writeURLsToSystemPasteboard(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls as [NSURL])
    }

    private func readURLsFromSystemPasteboard() -> [URL] {
        NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] ?? []
    }
}
