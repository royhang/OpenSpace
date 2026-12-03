import Foundation

/// Errors thrown by ArchiveService.
public enum ArchiveServiceError: LocalizedError, Sendable {
    case unsupportedFormat(String)
    case unsafeEntryPath(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let name):
            return "不支持的压缩格式：\(name)"
        case .unsafeEntryPath(let path):
            return "检测到不安全的归档路径：\(path)"
        case .commandFailed(let message):
            return message
        }
    }
}

/// Inspects, browses, extracts, and creates ZIP / TAR / TAR.GZ / TAR.BZ2 / TAR.XZ archives.
public struct ArchiveService: Sendable {
    public init() {}

    public func listEntries(of archiveURL: URL) async throws -> [ArchiveEntry] {
        guard let format = ArchiveFormat.detect(from: archiveURL) else {
            throw ArchiveServiceError.unsupportedFormat(archiveURL.lastPathComponent)
        }

        if format == .zip {
            let zipInfo = try await ProcessRunner.run(
                executable: "/usr/bin/zipinfo",
                arguments: ["-T", "-l", archiveURL.path]
            )
            if zipInfo.exitCode == 0 {
                let parsed = Self.parseZipInfoOutput(zipInfo.stdoutString)
                if !parsed.isEmpty {
                    return parsed
                }
            }
        }

        let tarResult = try await ProcessRunner.run(
            executable: "/usr/bin/tar",
            arguments: ["-tvf", archiveURL.path]
        )
        guard tarResult.exitCode == 0 else {
            throw ArchiveServiceError.commandFailed(
                tarResult.stderrString.isEmpty ? "无法读取压缩包内容" : tarResult.stderrString
            )
        }
        return Self.parseTarListOutput(tarResult.stdoutString)
    }

    /// Builds virtual FileItems for a given directory path inside an archive, synthesizing missing parent folders.
    public func children(
        of entries: [ArchiveEntry],
        atVirtualPath path: String,
        archiveURL: URL,
        sort: SortDescriptorConfig = SortDescriptorConfig()
    ) -> [FileItem] {
        let normalizedTarget = ArchiveEntry.normalizePath(path)
        let prefix = normalizedTarget.isEmpty ? "" : normalizedTarget + "/"

        var directDirs: [String: ArchiveEntry] = [:]
        var directFiles: [String: ArchiveEntry] = [:]

        for entry in entries {
            // Skip path traversal entries
            let components = entry.path.split(separator: "/").map(String.init)
            if components.contains("..") { continue }

            guard !entry.path.isEmpty else { continue }
            if !prefix.isEmpty && !entry.path.hasPrefix(prefix) {
                continue
            }

            let remainder = prefix.isEmpty ? entry.path : String(entry.path.dropFirst(prefix.count))
            guard !remainder.isEmpty else { continue }

            if let slashIndex = remainder.firstIndex(of: "/") {
                let childDirName = String(remainder[..<slashIndex])
                let childFullPath = prefix + childDirName
                if directDirs[childDirName] == nil {
                    directDirs[childDirName] = ArchiveEntry(
                        path: childFullPath,
                        isDirectory: true,
                        uncompressedSize: 0,
                        compressedSize: nil,
                        modificationDate: entry.modificationDate
                    )
                }
            } else if entry.isDirectory {
                directDirs[remainder] = entry
            } else {
                directFiles[remainder] = entry
            }
        }

        var result: [FileItem] = []

        for (_, dirEntry) in directDirs {
            let itemURL = archiveURL.appendingPathComponent(dirEntry.path)
            result.append(
                FileItem(
                    id: "archive://\(archiveURL.path)#/\(dirEntry.path)",
                    url: itemURL,
                    name: dirEntry.name,
                    isDirectory: true,
                    size: nil,
                    modificationDate: dirEntry.modificationDate,
                    kindDescription: "压缩包内文件夹",
                    source: .archive(archiveURL: archiveURL, innerPath: dirEntry.path)
                )
            )
        }

        for (name, fileEntry) in directFiles where directDirs[name] == nil {
            let itemURL = archiveURL.appendingPathComponent(fileEntry.path)
            result.append(
                FileItem(
                    id: "archive://\(archiveURL.path)#/\(fileEntry.path)",
                    url: itemURL,
                    name: fileEntry.name,
                    isDirectory: false,
                    isArchive: ArchiveFormat.isSupportedArchive(itemURL),
                    size: fileEntry.uncompressedSize,
                    modificationDate: fileEntry.modificationDate,
                    kindDescription: "压缩包内文件",
                    source: .archive(archiveURL: archiveURL, innerPath: fileEntry.path)
                )
            )
        }

        return FileSystemService.sortItems(result, by: sort)
    }

    public func extractAll(archiveURL: URL, to destinationDir: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let result = try await ProcessRunner.run(
            executable: "/usr/bin/tar",
            arguments: ["-xf", archiveURL.path, "-C", destinationDir.path]
        )
        guard result.exitCode == 0 else {
            throw ArchiveServiceError.commandFailed(
                result.stderrString.isEmpty ? "解压失败" : result.stderrString
            )
        }
        return destinationDir
    }

    public func extractEntry(
        archiveURL: URL,
        entryPath: String,
        to destinationDir: URL
    ) async throws -> URL {
        let normalized = ArchiveEntry.normalizePath(entryPath)
        guard !normalized.isEmpty, !normalized.split(separator: "/").contains("..") else {
            throw ArchiveServiceError.unsafeEntryPath(entryPath)
        }

        try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        let result = try await ProcessRunner.run(
            executable: "/usr/bin/tar",
            arguments: ["-xf", archiveURL.path, "-C", destinationDir.path, "--", normalized]
        )
        guard result.exitCode == 0 else {
            throw ArchiveServiceError.commandFailed(
                result.stderrString.isEmpty ? "提取文件失败" : result.stderrString
            )
        }
        return destinationDir.appendingPathComponent(normalized)
    }

    @discardableResult
    public func createArchive(
        from urls: [URL],
        format: ArchiveFormat,
        destinationURL: URL
    ) async throws -> URL {
        guard let first = urls.first else {
            throw ArchiveServiceError.commandFailed("没有可打包的项目")
        }

        let parentDir = first.deletingLastPathComponent()
        let relativeNames = urls.map { $0.lastPathComponent }

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        let executable: String
        var args: [String]
        switch format {
        case .zip:
            executable = "/usr/bin/zip"
            args = ["-r", "-y", destinationURL.path] + relativeNames
        case .tar:
            executable = "/usr/bin/tar"
            args = ["-cf", destinationURL.path, "-C", parentDir.path] + relativeNames
        case .tarGz:
            executable = "/usr/bin/tar"
            args = ["-czf", destinationURL.path, "-C", parentDir.path] + relativeNames
        case .tarBz2:
            executable = "/usr/bin/tar"
            args = ["-cjf", destinationURL.path, "-C", parentDir.path] + relativeNames
        case .tarXz:
            executable = "/usr/bin/tar"
            args = ["-cJf", destinationURL.path, "-C", parentDir.path] + relativeNames
        }

        let result = try await ProcessRunner.run(
            executable: executable,
            arguments: args,
            currentDirectoryURL: parentDir
        )
        guard result.exitCode == 0 else {
            throw ArchiveServiceError.commandFailed(
                result.stderrString.isEmpty ? "打包压缩失败" : result.stderrString
            )
        }
        return destinationURL
    }

    // MARK: - Parsers

    /// Parses `zipinfo -T -l` output.
    /// Example line: `-rw-r--r--  3.0 unx     1234 tx      567 defN 20261203.235501 path/to/my file.txt`
    public static func parseZipInfoOutput(_ output: String) -> [ArchiveEntry] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd.HHmmss"

        let regex = try? NSRegularExpression(
            pattern: #"^([dl\-][rwxstST\-]{9})\s+\S+\s+\S+\s+(\d+)\s+\S+\s+(\d+)\s+\S+\s+(\d{8}\.\d{6})\s+(.+)$"#
        )

        var entries: [ArchiveEntry] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard !line.isEmpty else { continue }
            guard let regex else { continue }
            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = regex.firstMatch(in: line, options: [], range: nsRange) else {
                continue
            }

            func group(_ idx: Int) -> String {
                guard let r = Range(match.range(at: idx), in: line) else { return "" }
                return String(line[r])
            }

            let perms = group(1)
            let uncomp = Int64(group(2)) ?? 0
            let comp = Int64(group(3)) ?? 0
            let timestamp = group(4)
            let rawPath = group(5)
            let isDir = perms.hasPrefix("d") || rawPath.hasSuffix("/")
            let cleaned = ArchiveEntry.normalizePath(rawPath)
            guard !cleaned.isEmpty else { continue }

            entries.append(
                ArchiveEntry(
                    path: cleaned,
                    isDirectory: isDir,
                    uncompressedSize: uncomp,
                    compressedSize: comp,
                    modificationDate: formatter.date(from: timestamp)
                )
            )
        }
        return entries
    }

    /// Parses BSD `tar -tvf` output.
    /// Example lines:
    /// `drwxr-xr-x  0 user group       0 Dec  3 23:55 folder/`
    /// `-rw-r--r--  0 user group    1234 Dec  3  2025 path/file name.txt`
    public static func parseTarListOutput(_ output: String) -> [ArchiveEntry] {
        let regex = try? NSRegularExpression(
            pattern: #"^([dl\-bcps][rwxstST\-]{9}[+@]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+([A-Z][a-z]{2}\s+\d{1,2}\s+(?:\d{2}:\d{2}|\d{4}))\s+(.+)$"#
        )

        var entries: [ArchiveEntry] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard !line.isEmpty else { continue }
            guard let regex else { continue }
            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = regex.firstMatch(in: line, options: [], range: nsRange) else {
                continue
            }

            func group(_ idx: Int) -> String {
                guard let r = Range(match.range(at: idx), in: line) else { return "" }
                return String(line[r])
            }

            let perms = group(1)
            let size = Int64(group(2)) ?? 0
            var rawPath = group(4)

            if perms.hasPrefix("l"), let arrowRange = rawPath.range(of: " -> ") {
                rawPath = String(rawPath[..<arrowRange.lowerBound])
            } else if let hardlinkRange = rawPath.range(of: " link to ") {
                rawPath = String(rawPath[..<hardlinkRange.lowerBound])
            }

            let isDir = perms.hasPrefix("d") || rawPath.hasSuffix("/")
            let cleaned = ArchiveEntry.normalizePath(rawPath)
            guard !cleaned.isEmpty else { continue }

            entries.append(
                ArchiveEntry(
                    path: cleaned,
                    isDirectory: isDir,
                    uncompressedSize: size,
                    compressedSize: nil,
                    modificationDate: parseTarDate(group(3))
                )
            )
        }
        return entries
    }

    private static func parseTarDate(_ text: String) -> Date? {
        let normalized = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let f1 = DateFormatter()
        f1.locale = Locale(identifier: "en_US_POSIX")
        f1.dateFormat = "MMM d yyyy"
        if let d = f1.date(from: normalized) { return d }

        let year = Calendar.current.component(.year, from: Date())
        let f2 = DateFormatter()
        f2.locale = Locale(identifier: "en_US_POSIX")
        f2.dateFormat = "MMM d HH:mm yyyy"
        return f2.date(from: "\(normalized) \(year)")
    }
}
