import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Detailed metadata shown in the File Inspector popover.
public struct FileInspectorInfo: Sendable {
    public let item: FileItem
    public let exactByteSize: Int64?
    public let permissionsText: String
    public let ownerName: String
    public let symlinkTarget: String?

    public init(
        item: FileItem,
        exactByteSize: Int64?,
        permissionsText: String,
        ownerName: String,
        symlinkTarget: String?
    ) {
        self.item = item
        self.exactByteSize = exactByteSize
        self.permissionsText = permissionsText
        self.ownerName = ownerName
        self.symlinkTarget = symlinkTarget
    }
}

/// Errors thrown by FileSystemService.
public enum FileSystemError: LocalizedError, Sendable {
    case invalidName(String)
    case itemAlreadyExists(String)
    case notFound(String)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let msg): return msg
        case .itemAlreadyExists(let name): return "“\(name)”已存在"
        case .notFound(let path): return "找不到路径：\(path)"
        case .operationFailed(let msg): return msg
        }
    }
}

/// Core local filesystem operations: listing, sorting, CRUD, conflict handling, undo, and metadata.
public struct FileSystemService: Sendable {
    public static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isPackageKey,
        .isSymbolicLinkKey,
        .isHiddenKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .creationDateKey,
        .contentTypeKey,
        .localizedTypeDescriptionKey,
        .tagNamesKey
    ]

    public init() {}

    public func listDirectory(
        at url: URL,
        showHidden: Bool,
        sort: SortDescriptorConfig
    ) throws -> [FileItem] {
        let fm = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let urls = try fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Self.resourceKeys,
            options: options
        )

        let items = urls.compactMap { entryURL -> FileItem? in
            if !showHidden && entryURL.lastPathComponent.hasPrefix(".") {
                return nil
            }
            return makeFileItem(from: entryURL)
        }

        return Self.sortItems(items, by: sort)
    }

    public func makeFileItem(from url: URL) -> FileItem {
        let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys))
        let isDir = values?.isDirectory ?? false
        let isPkg = values?.isPackage ?? false
        let isSym = values?.isSymbolicLink ?? false
        let isHid = (values?.isHidden ?? false) || url.lastPathComponent.hasPrefix(".")
        let size: Int64? = (isDir && !isPkg) ? nil : values?.fileSize.map(Int64.init)
        let modDate = values?.contentModificationDate
        let createDate = values?.creationDate
        let uti = values?.contentType?.identifier
        let kind = values?.localizedTypeDescription ?? (isDir ? "文件夹" : "文稿")
        let tags = values?.tagNames ?? []
        let isArchive = (!isDir || isPkg) && ArchiveFormat.isSupportedArchive(url)

        return FileItem(
            id: url.standardizedFileURL.path,
            url: url,
            name: url.lastPathComponent,
            isDirectory: isDir,
            isPackage: isPkg,
            isSymlink: isSym,
            isHidden: isHid,
            isArchive: isArchive,
            size: size,
            modificationDate: modDate,
            creationDate: createDate,
            contentTypeIdentifier: uti,
            kindDescription: kind,
            tagNames: tags,
            source: .local
        )
    }

    public static func sortItems(_ items: [FileItem], by sort: SortDescriptorConfig) -> [FileItem] {
        items.sorted { lhs, rhs in
            if sort.foldersFirst && lhs.isNavigableFolder != rhs.isNavigableFolder {
                return lhs.isNavigableFolder
            }

            let comparison: ComparisonResult
            switch sort.field {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            case .dateModified:
                let lDate = lhs.modificationDate ?? .distantPast
                let rDate = rhs.modificationDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .dateCreated:
                let lDate = lhs.creationDate ?? .distantPast
                let rDate = rhs.creationDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let kindCmp = lhs.kindDescription.localizedStandardCompare(rhs.kindDescription)
                comparison = kindCmp == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : kindCmp
            case .fileExtension:
                let extCmp = lhs.fileExtension.localizedStandardCompare(rhs.fileExtension)
                comparison = extCmp == .orderedSame ? lhs.name.localizedStandardCompare(rhs.name) : extCmp
            }

            if comparison == .orderedSame {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return sort.direction == .ascending
                ? comparison == .orderedAscending
                : comparison == .orderedDescending
        }
    }

    public func listMountedVolumes() -> [MountedVolumeInfo] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsLocalKey
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else {
            return []
        }

        return urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = values?.volumeName ?? (url.path == "/" ? "Macintosh HD" : url.lastPathComponent)
            let total = values?.volumeTotalCapacity.map(Int64.init)
            let availImportant = values?.volumeAvailableCapacityForImportantUsage
            let availRegular = values?.volumeAvailableCapacity.map(Int64.init)
            let available = availImportant ?? availRegular
            let isLocal = values?.volumeIsLocal ?? true
            return MountedVolumeInfo(
                id: url.path,
                name: name,
                url: url,
                totalCapacity: total,
                availableCapacity: available,
                isRemovable: values?.volumeIsRemovable ?? false,
                isEjectable: values?.volumeIsEjectable ?? false,
                isNetwork: !isLocal
            )
        }
    }

    public func diskSpace(for url: URL) -> (available: Int64, total: Int64)? {
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ])
        let available = values?.volumeAvailableCapacityForImportantUsage
            ?? values?.volumeAvailableCapacity.map(Int64.init)
        let total = values?.volumeTotalCapacity.map(Int64.init)
        if let available, let total {
            return (available, total)
        }
        return nil
    }

    public func uniqueDestinationURL(in directory: URL, for filename: String) -> URL {
        let fm = FileManager.default
        let candidate = directory.appendingPathComponent(filename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }

        let ext = (filename as NSString).pathExtension
        let stem = (filename as NSString).deletingPathExtension
        var index = 2
        while true {
            let nextName = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            let nextURL = directory.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: nextURL.path) {
                return nextURL
            }
            index += 1
        }
    }

    public func createFolder(in parent: URL, preferredName: String = "未命名文件夹") throws -> URL {
        let trimmed = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw FileSystemError.invalidName("文件夹名称无效")
        }
        let target = uniqueDestinationURL(in: parent, for: trimmed)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        return target
    }

    public func createFile(
        in parent: URL,
        preferredName: String = "未命名文件.txt",
        content: Data = Data()
    ) throws -> URL {
        let trimmed = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw FileSystemError.invalidName("文件名无效")
        }
        let target = uniqueDestinationURL(in: parent, for: trimmed)
        let ok = FileManager.default.createFile(atPath: target.path, contents: content)
        if !ok {
            throw FileSystemError.operationFailed("无法创建文件 \(target.lastPathComponent)")
        }
        return target
    }

    public func createFile(in parent: URL, template: NewFileTemplate) throws -> URL {
        let data = Data(template.defaultContent.utf8)
        let url = try createFile(in: parent, preferredName: template.defaultFilename, content: data)
        if template.isExecutable {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return url
    }

    public func rename(itemAt url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/") else {
            throw FileSystemError.invalidName("名称不能为空且不能包含斜杠 “/”")
        }

        let parent = url.deletingLastPathComponent()
        let destination = parent.appendingPathComponent(trimmed)
        if url.lastPathComponent == trimmed {
            return url
        }

        let fm = FileManager.default
        let isCaseOnlyChange = url.lastPathComponent.lowercased() == trimmed.lowercased()

        if isCaseOnlyChange {
            // APFS is typically case-insensitive; bounce through a unique temp name first.
            let tempURL = parent.appendingPathComponent(".openspace_rename_\(UUID().uuidString)")
            try fm.moveItem(at: url, to: tempURL)
            do {
                try fm.moveItem(at: tempURL, to: destination)
            } catch {
                try? fm.moveItem(at: tempURL, to: url)
                throw error
            }
            return destination
        }

        if fm.fileExists(atPath: destination.path) {
            throw FileSystemError.itemAlreadyExists(trimmed)
        }

        try fm.moveItem(at: url, to: destination)
        return destination
    }

    public func detectConflicts(sources: [URL], destinationDir: URL) -> [FileConflictItem] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        var conflicts: [FileConflictItem] = []

        for source in sources {
            let dest = destinationDir.appendingPathComponent(source.lastPathComponent)
            guard source.standardizedFileURL != dest.standardizedFileURL,
                  fm.fileExists(atPath: dest.path) else {
                continue
            }
            let srcValues = try? source.resourceValues(forKeys: keys)
            let dstValues = try? dest.resourceValues(forKeys: keys)
            let isDir = (dstValues?.isDirectory ?? false) && !(dstValues?.isPackage ?? false)
            conflicts.append(
                FileConflictItem(
                    sourceURL: source,
                    destinationURL: dest,
                    sourceSize: srcValues?.fileSize.map(Int64.init),
                    destinationSize: dstValues?.fileSize.map(Int64.init),
                    sourceModified: srcValues?.contentModificationDate,
                    destinationModified: dstValues?.contentModificationDate,
                    isDirectory: isDir
                )
            )
        }
        return conflicts
    }

    public func copyItems(
        _ urls: [URL],
        to destinationDir: URL,
        conflictPolicy: FileConflictPolicy = .rename,
        progress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) throws -> [URL] {
        let fm = FileManager.default
        var created: [URL] = []
        let total = urls.count

        for (idx, source) in urls.enumerated() {
            try Task.checkCancellation()
            progress?(idx, total, source.lastPathComponent)
            let name = source.lastPathComponent
            var dest = destinationDir.appendingPathComponent(name)

            if source.standardizedFileURL == dest.standardizedFileURL {
                dest = uniqueDestinationURL(in: destinationDir, for: "\(source.deletingPathExtension().lastPathComponent) 副本\(source.pathExtension.isEmpty ? "" : ".\(source.pathExtension)")")
            } else if fm.fileExists(atPath: dest.path) {
                switch conflictPolicy {
                case .rename, .ask:
                    dest = uniqueDestinationURL(in: destinationDir, for: name)
                case .skip:
                    continue
                case .overwrite:
                    try fm.removeItem(at: dest)
                }
            }

            try fm.copyItem(at: source, to: dest)
            created.append(dest)
            progress?(idx + 1, total, name)
        }
        return created
    }

    public func moveItems(
        _ urls: [URL],
        to destinationDir: URL,
        conflictPolicy: FileConflictPolicy = .rename,
        progress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) throws -> [(from: URL, to: URL)] {
        let fm = FileManager.default
        var moved: [(from: URL, to: URL)] = []
        let total = urls.count

        for (idx, source) in urls.enumerated() {
            try Task.checkCancellation()
            progress?(idx, total, source.lastPathComponent)
            let name = source.lastPathComponent
            var dest = destinationDir.appendingPathComponent(name)

            if source.standardizedFileURL == dest.standardizedFileURL {
                continue
            }

            // Prevent moving a folder into itself or a child of itself.
            let srcPath = source.standardizedFileURL.path
            let dstDirPath = destinationDir.standardizedFileURL.path
            if dstDirPath == srcPath || dstDirPath.hasPrefix(srcPath + "/") {
                throw FileSystemError.operationFailed("不能将文件夹“\(name)”移动到其自身内部")
            }

            if fm.fileExists(atPath: dest.path) {
                switch conflictPolicy {
                case .rename, .ask:
                    dest = uniqueDestinationURL(in: destinationDir, for: name)
                case .skip:
                    continue
                case .overwrite:
                    try fm.removeItem(at: dest)
                }
            }

            do {
                try fm.moveItem(at: source, to: dest)
            } catch {
                // Cross-volume fallback: copy then remove original.
                try fm.copyItem(at: source, to: dest)
                try fm.removeItem(at: source)
            }
            moved.append((from: source, to: dest))
            progress?(idx + 1, total, name)
        }
        return moved
    }

    public func duplicateItems(_ urls: [URL]) throws -> [URL] {
        let fm = FileManager.default
        var created: [URL] = []
        for source in urls {
            let parent = source.deletingLastPathComponent()
            let ext = source.pathExtension
            let stem = source.deletingPathExtension().lastPathComponent
            let preferred = ext.isEmpty ? "\(stem) 副本" : "\(stem) 副本.\(ext)"
            let dest = uniqueDestinationURL(in: parent, for: preferred)
            try fm.copyItem(at: source, to: dest)
            created.append(dest)
        }
        return created
    }

    public func trashItems(_ urls: [URL]) throws -> [(original: URL, trashed: URL)] {
        let fm = FileManager.default
        var results: [(original: URL, trashed: URL)] = []
        for url in urls {
            var resultingURL: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &resultingURL)
            if let trashed = resultingURL as URL? {
                results.append((original: url, trashed: trashed))
            }
        }
        return results
    }

    public func permanentlyDeleteItems(_ urls: [URL]) throws {
        let fm = FileManager.default
        for url in urls {
            try fm.removeItem(at: url)
        }
    }

    public func undo(_ record: UndoRecord) throws {
        let fm = FileManager.default
        switch record {
        case .rename(_, let from, let to):
            guard fm.fileExists(atPath: to.path) else {
                throw FileSystemError.notFound(to.path)
            }
            _ = try rename(itemAt: to, to: from.lastPathComponent)

        case .batchRename(_, let pairs):
            let reversed = pairs.map {
                BatchRenamePreviewItem(
                    originalURL: $0.to,
                    originalName: $0.to.lastPathComponent,
                    newName: $0.from.lastPathComponent,
                    status: .ready
                )
            }
            let service = BatchRenameService()
            _ = try service.execute(previewItems: reversed)

        case .move(_, let pairs):
            for (original, current) in pairs.reversed() {
                guard fm.fileExists(atPath: current.path) else { continue }
                if !fm.fileExists(atPath: original.path) {
                    try fm.moveItem(at: current, to: original)
                }
            }

        case .copy(_, let createdURLs):
            for url in createdURLs where fm.fileExists(atPath: url.path) {
                var ignored: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &ignored)
            }

        case .create(_, let createdURL):
            if fm.fileExists(atPath: createdURL.path) {
                var ignored: NSURL?
                try fm.trashItem(at: createdURL, resultingItemURL: &ignored)
            }

        case .trash(_, let pairs):
            for (original, trashed) in pairs.reversed() {
                guard fm.fileExists(atPath: trashed.path) else { continue }
                let dest = fm.fileExists(atPath: original.path)
                    ? uniqueDestinationURL(in: original.deletingLastPathComponent(), for: original.lastPathComponent)
                    : original
                try fm.moveItem(at: trashed, to: dest)
            }
        }
    }

    public func computeSHA256(for url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1024 * 1024
        while true {
            try Task.checkCancellation()
            let data = try handle.read(upToCount: chunkSize) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func fileInspectorMetadata(for url: URL) throws -> FileInspectorInfo {
        let item = makeFileItem(from: url)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let exactSize = (attrs[.size] as? NSNumber)?.int64Value
        let owner = (attrs[.ownerAccountName] as? String) ?? "-"
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let permString = Self.formatPOSIXPermissions(posix)
        let symTarget = item.isSymlink ? (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) : nil

        return FileInspectorInfo(
            item: item,
            exactByteSize: item.isNavigableFolder ? nil : exactSize,
            permissionsText: permString,
            ownerName: owner,
            symlinkTarget: symTarget
        )
    }

    public func setFinderTags(_ tags: [String], on url: URL) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    public func openInTerminal(directory: URL, appName: String = "Terminal") async throws {
        _ = try await ProcessRunner.run(
            executable: "/usr/bin/open",
            arguments: ["-a", appName, directory.path]
        )
    }

    public func openInEditor(url: URL, appName: String) async throws {
        _ = try await ProcessRunner.run(
            executable: "/usr/bin/open",
            arguments: ["-a", appName, url.path]
        )
    }

    public static func formatPOSIXPermissions(_ mode: Int) -> String {
        let chars = ["---", "--x", "-w-", "-wx", "r--", "r-x", "rw-", "rwx"]
        let owner = chars[(mode >> 6) & 0x7]
        let group = chars[(mode >> 3) & 0x7]
        let other = chars[mode & 0x7]
        return "\(owner)\(group)\(other) (\(String(format: "%o", mode & 0o777)))"
    }
}
