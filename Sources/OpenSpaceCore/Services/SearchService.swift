import Foundation

/// Structured parameters for recursive search.
public struct SearchQuery: Sendable {
    public var text: String
    public var isRegex: Bool
    public var caseSensitive: Bool
    public var extensions: [String]
    public var minSizeBytes: Int64?
    public var maxSizeBytes: Int64?
    public var modifiedAfter: Date?
    public var includeHidden: Bool
    public var useSpotlight: Bool
    public var maxResults: Int

    public init(
        text: String = "",
        isRegex: Bool = false,
        caseSensitive: Bool = false,
        extensions: [String] = [],
        minSizeBytes: Int64? = nil,
        maxSizeBytes: Int64? = nil,
        modifiedAfter: Date? = nil,
        includeHidden: Bool = false,
        useSpotlight: Bool = false,
        maxResults: Int = 1000
    ) {
        self.text = text
        self.isRegex = isRegex
        self.caseSensitive = caseSensitive
        self.extensions = extensions
        self.minSizeBytes = minSizeBytes
        self.maxSizeBytes = maxSizeBytes
        self.modifiedAfter = modifiedAfter
        self.includeHidden = includeHidden
        self.useSpotlight = useSpotlight
        self.maxResults = maxResults
    }
}

/// Real-time in-folder filtering and recursive / Spotlight file search.
public struct SearchService: Sendable {
    private let fileService = FileSystemService()

    public init() {}

    /// Instant case-insensitive name filter for the active directory listing.
    public func filter(_ items: [FileItem], query: String) -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let lowered = trimmed.lowercased()
        return items.filter { item in
            item.name.lowercased().contains(lowered)
                || item.tagNames.contains(where: { $0.lowercased().contains(lowered) })
        }
    }

    /// Streams matching items in batches so large directory searches populate results immediately.
    public func recursiveSearchStream(
        in root: URL,
        query: SearchQuery,
        batchSize: Int = 25
    ) -> AsyncThrowingStream<[FileItem], Error> {
        AsyncThrowingStream { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    if query.useSpotlight,
                       !query.isRegex,
                       !query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       query.extensions.isEmpty,
                       query.minSizeBytes == nil,
                       query.maxSizeBytes == nil,
                       query.modifiedAfter == nil {
                        if let spotlightItems = try? await spotlightSearch(
                            in: root,
                            text: query.text,
                            includeHidden: query.includeHidden,
                            maxResults: query.maxResults
                        ), !spotlightItems.isEmpty {
                            continuation.yield(spotlightItems)
                            continuation.finish()
                            return
                        }
                    }

                    let compiledRegex: NSRegularExpression?
                    if query.isRegex && !query.text.isEmpty {
                        let options: NSRegularExpression.Options = query.caseSensitive ? [] : [.caseInsensitive]
                        compiledRegex = try NSRegularExpression(pattern: query.text, options: options)
                    } else {
                        compiledRegex = nil
                    }

                    let normalizedExtensions = Set(
                        query.extensions
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() }
                            .filter { !$0.isEmpty }
                    )

                    let options: FileManager.DirectoryEnumerationOptions = query.includeHidden ? [] : [.skipsHiddenFiles]
                    guard let enumerator = FileManager.default.enumerator(
                        at: root,
                        includingPropertiesForKeys: FileSystemService.resourceKeys,
                        options: options,
                        errorHandler: { _, _ in true }
                    ) else {
                        continuation.finish()
                        return
                    }

                    var batch: [FileItem] = []
                    var totalEmitted = 0
                    var visited = 0
                    let chunk = max(1, batchSize)

                    while let url = enumerator.nextObject() as? URL {
                        visited += 1
                        if visited % 128 == 0 {
                            try Task.checkCancellation()
                        }

                        let item = fileService.makeFileItem(from: url)
                        if !matches(item: item, query: query, normalizedExtensions: normalizedExtensions, regex: compiledRegex) {
                            continue
                        }

                        batch.append(item)
                        totalEmitted += 1
                        if batch.count >= chunk {
                            continuation.yield(batch)
                            batch.removeAll(keepingCapacity: true)
                        }
                        if totalEmitted >= query.maxResults {
                            break
                        }
                    }

                    if !batch.isEmpty {
                        continuation.yield(batch)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    public func recursiveSearch(in root: URL, query: SearchQuery) async throws -> [FileItem] {
        var collected: [FileItem] = []
        for try await batch in recursiveSearchStream(in: root, query: query, batchSize: 100) {
            collected.append(contentsOf: batch)
        }
        return collected
    }

    private func matches(
        item: FileItem,
        query: SearchQuery,
        normalizedExtensions: Set<String>,
        regex: NSRegularExpression?
    ) -> Bool {
        if !query.includeHidden && item.isHidden {
            return false
        }
        if !matchesText(name: item.name, query: query, regex: regex) {
            return false
        }
        if !normalizedExtensions.isEmpty && !normalizedExtensions.contains(item.fileExtension) {
            return false
        }
        if let minSize = query.minSizeBytes {
            guard let size = item.size, size >= minSize else { return false }
        }
        if let maxSize = query.maxSizeBytes {
            guard let size = item.size, size <= maxSize else { return false }
        }
        if let modifiedAfter = query.modifiedAfter {
            guard let mod = item.modificationDate, mod >= modifiedAfter else { return false }
        }
        return true
    }

    private func matchesText(name: String, query: SearchQuery, regex: NSRegularExpression?) -> Bool {
        let needle = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }

        if let regex {
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            return regex.firstMatch(in: name, options: [], range: range) != nil
        }

        if query.caseSensitive {
            return name.contains(needle)
        }
        return name.localizedCaseInsensitiveContains(needle)
    }

    private func spotlightSearch(
        in root: URL,
        text: String,
        includeHidden: Bool,
        maxResults: Int
    ) async throws -> [FileItem] {
        let result = try await ProcessRunner.run(
            executable: "/usr/bin/mdfind",
            arguments: ["-onlyin", root.path, "-name", text]
        )
        guard result.exitCode == 0 else { return [] }
        let lines = result.stdoutString
            .split(separator: "\n", omittingEmptySubsequences: true)
            .prefix(maxResults)

        var items: [FileItem] = []
        for line in lines {
            let url = URL(fileURLWithPath: String(line))
            let item = fileService.makeFileItem(from: url)
            if !includeHidden && item.isHidden {
                continue
            }
            items.append(item)
        }
        return items
    }
}
