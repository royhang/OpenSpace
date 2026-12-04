import Foundation

/// Provides path auto-completion suggestions and longest-common-prefix completion for the editable path bar.
public struct PathCompletionService: Sendable {
    public init() {}

    public func completions(
        for rawInput: String,
        includeHidden: Bool = false,
        limit: Int = 12
    ) -> [String] {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let usesTilde = trimmed == "~" || trimmed.hasPrefix("~/")
        let homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let expanded = (trimmed as NSString).expandingTildeInPath
        let fm = FileManager.default

        let searchDir: URL
        let prefix: String

        if expanded == "/" {
            searchDir = URL(fileURLWithPath: "/")
            prefix = ""
        } else if expanded.hasSuffix("/") {
            searchDir = URL(fileURLWithPath: expanded)
            prefix = ""
        } else {
            let url = URL(fileURLWithPath: expanded)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, trimmed == "~" {
                return ["~/"]
            }
            searchDir = url.deletingLastPathComponent()
            prefix = url.lastPathComponent.lowercased()
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
        let options: FileManager.DirectoryEnumerationOptions = (includeHidden || prefix.hasPrefix(".")) ? [] : [.skipsHiddenFiles]

        guard let contents = try? fm.contentsOfDirectory(
            at: searchDir,
            includingPropertiesForKeys: keys,
            options: options
        ) else {
            return []
        }

        var dirs: [String] = []
        var files: [String] = []

        for entry in contents {
            let name = entry.lastPathComponent
            if !prefix.isEmpty && !name.lowercased().hasPrefix(prefix) {
                continue
            }
            let values = try? entry.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let formattedPath = formatSuggestion(
                url: entry,
                isDirectory: isDir,
                usesTilde: usesTilde,
                homePath: homePath
            )
            if isDir {
                dirs.append(formattedPath)
            } else {
                files.append(formattedPath)
            }
        }

        dirs.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        files.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return Array((dirs + files).prefix(limit))
    }

    public func longestCommonCompletion(
        for rawInput: String,
        includeHidden: Bool = false
    ) -> String? {
        let candidates = completions(for: rawInput, includeHidden: includeHidden, limit: 64)
        guard let first = candidates.first else { return nil }
        if candidates.count == 1 {
            return first
        }
        var common = first
        for candidate in candidates.dropFirst() {
            common = commonPrefixCaseInsensitive(common, candidate)
            if common.isEmpty { break }
        }
        return common.count > rawInput.count ? common : first
    }

    private func formatSuggestion(
        url: URL,
        isDirectory: Bool,
        usesTilde: Bool,
        homePath: String
    ) -> String {
        var path = url.standardizedFileURL.path
        if usesTilde {
            if path == homePath {
                path = "~"
            } else if path.hasPrefix(homePath + "/") {
                path = "~" + String(path.dropFirst(homePath.count))
            }
        }
        if isDirectory && !path.hasSuffix("/") {
            path += "/"
        }
        return path
    }

    private func commonPrefixCaseInsensitive(_ a: String, _ b: String) -> String {
        var result = ""
        for (c1, c2) in zip(a, b) {
            if String(c1).lowercased() == String(c2).lowercased() {
                result.append(c1)
            } else {
                break
            }
        }
        return result
    }
}
