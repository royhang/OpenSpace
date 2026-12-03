import Foundation

/// Compares and synchronizes two local directory trees.
public struct FolderSyncService: Sendable {
    private struct IndexedEntry {
        let relativePath: String
        let url: URL
        let isDirectory: Bool
        let size: Int64
        let modified: Date?
    }

    private let fileService = FileSystemService()

    public init() {}

    public func compare(
        leftDir: URL,
        rightDir: URL,
        options: SyncOptions = SyncOptions()
    ) async throws -> [SyncDiffItem] {
        let leftMap = try indexTree(root: leftDir, options: options)
        let rightMap = try indexTree(root: rightDir, options: options)

        let allPaths = Set(leftMap.keys).union(rightMap.keys).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }

        var diffs: [SyncDiffItem] = []
        diffs.reserveCapacity(allPaths.count)

        for relPath in allPaths {
            try Task.checkCancellation()
            let left = leftMap[relPath]
            let right = rightMap[relPath]

            let status: SyncDiffStatus
            switch (left, right) {
            case (let l?, nil):
                status = .onlyLeft
                let action = defaultAction(for: status, isDirectory: l.isDirectory, preset: options.preset)
                diffs.append(
                    SyncDiffItem(
                        relativePath: relPath,
                        isDirectory: l.isDirectory,
                        leftURL: l.url,
                        rightURL: nil,
                        leftSize: l.isDirectory ? nil : l.size,
                        rightSize: nil,
                        leftModified: l.modified,
                        rightModified: nil,
                        status: status,
                        action: action
                    )
                )

            case (nil, let r?):
                status = .onlyRight
                let action = defaultAction(for: status, isDirectory: r.isDirectory, preset: options.preset)
                diffs.append(
                    SyncDiffItem(
                        relativePath: relPath,
                        isDirectory: r.isDirectory,
                        leftURL: nil,
                        rightURL: r.url,
                        leftSize: nil,
                        rightSize: r.isDirectory ? nil : r.size,
                        leftModified: nil,
                        rightModified: r.modified,
                        status: status,
                        action: action
                    )
                )

            case (let l?, let r?):
                if l.isDirectory != r.isDirectory {
                    status = .typeMismatch
                } else if l.isDirectory && r.isDirectory {
                    status = .identical
                } else {
                    status = try await compareFiles(left: l, right: r, options: options)
                }

                let action = defaultAction(for: status, isDirectory: l.isDirectory, preset: options.preset)
                diffs.append(
                    SyncDiffItem(
                        relativePath: relPath,
                        isDirectory: l.isDirectory,
                        leftURL: l.url,
                        rightURL: r.url,
                        leftSize: l.isDirectory ? nil : l.size,
                        rightSize: r.isDirectory ? nil : r.size,
                        leftModified: l.modified,
                        rightModified: r.modified,
                        status: status,
                        action: action
                    )
                )

            case (nil, nil):
                continue
            }
        }

        return diffs
    }

    public func applyDefaultActions(
        to items: [SyncDiffItem],
        preset: SyncPresetDirection
    ) -> [SyncDiffItem] {
        items.map { item in
            var updated = item
            updated.action = defaultAction(for: item.status, isDirectory: item.isDirectory, preset: preset)
            return updated
        }
    }

    public func execute(
        items: [SyncDiffItem],
        leftDir: URL,
        rightDir: URL,
        moveDeletedToTrash: Bool = true,
        progress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> SyncExecutionReport {
        var report = SyncExecutionReport()
        let fm = FileManager.default
        let actionable = items.filter { $0.action != .skip }
        report.skipped = items.count - actionable.count

        // Execute directories first for copies, and deepest paths first for deletes.
        let copyItems = actionable.filter { $0.action == .copyLeftToRight || $0.action == .copyRightToLeft }
            .sorted { ($0.isDirectory ? 0 : 1) < ($1.isDirectory ? 0 : 1) }
        let deleteItems = actionable.filter { $0.action == .deleteLeft || $0.action == .deleteRight }
            .sorted { $0.relativePath.count > $1.relativePath.count }

        let total = copyItems.count + deleteItems.count
        var step = 0

        for item in copyItems {
            try Task.checkCancellation()
            step += 1
            progress?(step, total, item.relativePath)

            do {
                switch item.action {
                case .copyLeftToRight:
                    guard let src = item.leftURL else { continue }
                    let dest = rightDir.appendingPathComponent(item.relativePath)
                    try copyEntry(from: src, to: dest, isDirectory: item.isDirectory, fileManager: fm)
                    report.copiedToRight += 1
                case .copyRightToLeft:
                    guard let src = item.rightURL else { continue }
                    let dest = leftDir.appendingPathComponent(item.relativePath)
                    try copyEntry(from: src, to: dest, isDirectory: item.isDirectory, fileManager: fm)
                    report.copiedToLeft += 1
                default:
                    break
                }
            } catch {
                report.errors.append("\(item.relativePath): \(error.localizedDescription)")
            }
        }

        for item in deleteItems {
            try Task.checkCancellation()
            step += 1
            progress?(step, total, item.relativePath)

            do {
                switch item.action {
                case .deleteLeft:
                    if let target = item.leftURL, fm.fileExists(atPath: target.path) {
                        try removeEntry(at: target, moveToTrash: moveDeletedToTrash, fileManager: fm)
                        report.deletedLeft += 1
                    }
                case .deleteRight:
                    if let target = item.rightURL, fm.fileExists(atPath: target.path) {
                        try removeEntry(at: target, moveToTrash: moveDeletedToTrash, fileManager: fm)
                        report.deletedRight += 1
                    }
                default:
                    break
                }
            } catch {
                report.errors.append("\(item.relativePath): \(error.localizedDescription)")
            }
        }

        return report
    }

    // MARK: - Helpers

    private func compareFiles(
        left: IndexedEntry,
        right: IndexedEntry,
        options: SyncOptions
    ) async throws -> SyncDiffStatus {
        if options.comparisonMode == .contentHash {
            if left.size != right.size {
                return compareMTimeStatus(left: left, right: right, tolerance: options.mtimeToleranceSeconds) ?? .differentSize
            }
            let lHash = try await fileService.computeSHA256(for: left.url)
            let rHash = try await fileService.computeSHA256(for: right.url)
            if lHash == rHash {
                return .identical
            }
            return compareMTimeStatus(left: left, right: right, tolerance: options.mtimeToleranceSeconds) ?? .differentContent
        } else {
            if let mtimeStatus = compareMTimeStatus(left: left, right: right, tolerance: options.mtimeToleranceSeconds) {
                return mtimeStatus
            }
            if left.size != right.size {
                return .differentSize
            }
            return .identical
        }
    }

    private func compareMTimeStatus(
        left: IndexedEntry,
        right: IndexedEntry,
        tolerance: TimeInterval
    ) -> SyncDiffStatus? {
        guard let lDate = left.modified, let rDate = right.modified else {
            return nil
        }
        let delta = lDate.timeIntervalSince(rDate)
        if delta > tolerance { return .leftNewer }
        if delta < -tolerance { return .rightNewer }
        return nil
    }

    private func defaultAction(
        for status: SyncDiffStatus,
        isDirectory: Bool,
        preset: SyncPresetDirection
    ) -> SyncItemAction {
        switch preset {
        case .leftToRightIncremental:
            switch status {
            case .onlyLeft, .leftNewer, .differentSize, .differentContent:
                return .copyLeftToRight
            case .onlyRight, .rightNewer, .identical, .typeMismatch:
                return .skip
            }
        case .leftToRightMirror:
            switch status {
            case .onlyLeft, .leftNewer, .rightNewer, .differentSize, .differentContent:
                return .copyLeftToRight
            case .onlyRight:
                return .deleteRight
            case .identical, .typeMismatch:
                return .skip
            }
        case .rightToLeftIncremental:
            switch status {
            case .onlyRight, .rightNewer, .differentSize, .differentContent:
                return .copyRightToLeft
            case .onlyLeft, .leftNewer, .identical, .typeMismatch:
                return .skip
            }
        case .rightToLeftMirror:
            switch status {
            case .onlyRight, .rightNewer, .leftNewer, .differentSize, .differentContent:
                return .copyRightToLeft
            case .onlyLeft:
                return .deleteLeft
            case .identical, .typeMismatch:
                return .skip
            }
        case .bidirectional:
            switch status {
            case .onlyLeft, .leftNewer:
                return .copyLeftToRight
            case .onlyRight, .rightNewer:
                return .copyRightToLeft
            case .differentSize, .differentContent, .identical, .typeMismatch:
                return .skip
            }
        }
    }

    private func indexTree(root: URL, options: SyncOptions) throws -> [String: IndexedEntry] {
        let stdRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : stdRoot.path + "/"
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .fileSizeKey, .contentModificationDateKey]
        let enumOptions: FileManager.DirectoryEnumerationOptions = options.includeHidden ? [] : [.skipsHiddenFiles]
        let ignoredSet = Set(options.ignorePatterns)

        guard let enumerator = FileManager.default.enumerator(
            at: stdRoot,
            includingPropertiesForKeys: Array(keys),
            options: enumOptions,
            errorHandler: { _, _ in true }
        ) else {
            return [:]
        }

        var result: [String: IndexedEntry] = [:]
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if ignoredSet.contains(name) || (!options.includeHidden && name.hasPrefix(".")) {
                enumerator.skipDescendants()
                continue
            }

            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            let fullPath = resolved.path
            guard fullPath.hasPrefix(rootPrefix) else { continue }
            let relPath = String(fullPath.dropFirst(rootPrefix.count))
            guard !relPath.isEmpty else { continue }

            let values = try? url.resourceValues(forKeys: keys)
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let size = Int64(values?.fileSize ?? 0)
            let modified = values?.contentModificationDate

            result[relPath] = IndexedEntry(
                relativePath: relPath,
                url: url,
                isDirectory: isDir,
                size: size,
                modified: modified
            )
        }
        return result
    }

    private func copyEntry(
        from src: URL,
        to dest: URL,
        isDirectory: Bool,
        fileManager fm: FileManager
    ) throws {
        if isDirectory {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            return
        }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: src, to: dest)
    }

    private func removeEntry(
        at url: URL,
        moveToTrash: Bool,
        fileManager fm: FileManager
    ) throws {
        if moveToTrash {
            var ignored: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &ignored)
        } else {
            try fm.removeItem(at: url)
        }
    }
}
