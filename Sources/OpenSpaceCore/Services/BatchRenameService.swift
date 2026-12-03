import Foundation

/// Errors thrown during batch rename validation or execution.
public enum BatchRenameError: LocalizedError, Sendable {
    case conflictsPresent
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .conflictsPresent:
            return "存在命名冲突或非法文件名，请先修正后再执行。"
        case .executionFailed(let message):
            return message
        }
    }
}

/// Computes live previews and executes atomic two-phase batch renames.
public struct BatchRenameService: Sendable {
    public init() {}

    public func preview(urls: [URL], rules: [BatchRenameRule]) -> [BatchRenamePreviewItem] {
        guard !urls.isEmpty else { return [] }

        var candidateNames: [String] = []
        candidateNames.reserveCapacity(urls.count)

        for (index, url) in urls.enumerated() {
            var current = url.lastPathComponent
            for rule in rules {
                current = apply(rule: rule, to: current, index: index)
            }
            candidateNames.append(current)
        }

        // Count target frequencies (case-insensitive for APFS safety)
        var targetCounts: [String: Int] = [:]
        for name in candidateNames {
            targetCounts[name.lowercased(), default: 0] += 1
        }

        let selectedStandardizedPaths = Set(urls.map { $0.standardizedFileURL.path })
        let fm = FileManager.default

        return zip(urls, candidateNames).map { url, newName in
            let originalName = url.lastPathComponent

            if let validationError = validate(filename: newName) {
                return BatchRenamePreviewItem(
                    originalURL: url,
                    originalName: originalName,
                    newName: newName,
                    status: .invalid(validationError)
                )
            }

            if newName == originalName {
                return BatchRenamePreviewItem(
                    originalURL: url,
                    originalName: originalName,
                    newName: newName,
                    status: .unchanged
                )
            }

            if (targetCounts[newName.lowercased()] ?? 0) > 1 {
                return BatchRenamePreviewItem(
                    originalURL: url,
                    originalName: originalName,
                    newName: newName,
                    status: .conflict("目标列表中存在重名 “\(newName)”")
                )
            }

            let destinationURL = url.deletingLastPathComponent().appendingPathComponent(newName)
            let destPath = destinationURL.standardizedFileURL.path
            let isCaseOnlySameFile = originalName.lowercased() == newName.lowercased()

            if !isCaseOnlySameFile,
               fm.fileExists(atPath: destPath),
               !selectedStandardizedPaths.contains(destPath) {
                return BatchRenamePreviewItem(
                    originalURL: url,
                    originalName: originalName,
                    newName: newName,
                    status: .conflict("磁盘上已存在未选中的同名项目")
                )
            }

            return BatchRenamePreviewItem(
                originalURL: url,
                originalName: originalName,
                newName: newName,
                status: .ready
            )
        }
    }

    @discardableResult
    public func execute(previewItems: [BatchRenamePreviewItem]) throws -> UndoRecord {
        if previewItems.contains(where: { $0.status.isError }) {
            throw BatchRenameError.conflictsPresent
        }

        let itemsToRename = previewItems.filter { $0.status == .ready && $0.originalName != $0.newName }
        guard !itemsToRename.isEmpty else {
            return .batchRename(pairs: [])
        }

        let fm = FileManager.default
        var staged: [(original: URL, temp: URL, final: URL)] = []

        // Phase 1: Move all affected items to unique temporary names to avoid collisions & case-only issues.
        do {
            for item in itemsToRename {
                let parent = item.originalURL.deletingLastPathComponent()
                let tempURL = parent.appendingPathComponent(".openspace_br_\(UUID().uuidString)")
                let finalURL = parent.appendingPathComponent(item.newName)
                try fm.moveItem(at: item.originalURL, to: tempURL)
                staged.append((original: item.originalURL, temp: tempURL, final: finalURL))
            }
        } catch {
            // Rollback phase 1
            for entry in staged {
                try? fm.moveItem(at: entry.temp, to: entry.original)
            }
            throw BatchRenameError.executionFailed("暂存重命名失败：\(error.localizedDescription)")
        }

        // Phase 2: Move from temporary names to final target names.
        var completed: [(from: URL, to: URL)] = []
        do {
            for entry in staged {
                try fm.moveItem(at: entry.temp, to: entry.final)
                completed.append((from: entry.original, to: entry.final))
            }
        } catch {
            // Best-effort rollback
            for done in completed {
                try? fm.moveItem(at: done.to, to: done.from)
            }
            for entry in staged.dropFirst(completed.count) {
                try? fm.moveItem(at: entry.temp, to: entry.original)
            }
            throw BatchRenameError.executionFailed("执行重命名失败：\(error.localizedDescription)")
        }

        return .batchRename(pairs: completed)
    }

    private func validate(filename: String) -> String? {
        if filename.isEmpty {
            return "文件名不能为空"
        }
        if filename == "." || filename == ".." {
            return "文件名不能为 . 或 .."
        }
        if filename.contains("/") || filename.contains(":") {
            return "文件名不能包含 / 或 :"
        }
        return nil
    }

    private func splitName(_ filename: String) -> (stem: String, ext: String) {
        let ns = filename as NSString
        let ext = ns.pathExtension
        if ext.isEmpty {
            return (filename, "")
        }
        let stem = ns.deletingPathExtension
        return (stem, ext)
    }

    private func joinName(stem: String, ext: String) -> String {
        ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    private func apply(rule: BatchRenameRule, to filename: String, index: Int) -> String {
        switch rule {
        case .findReplace(_, let find, let replace, let isRegex, let caseSensitive, let scope):
            guard !find.isEmpty else { return filename }
            let transform: (String) -> String = { input in
                if isRegex {
                    let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
                    guard let regex = try? NSRegularExpression(pattern: find, options: options) else {
                        return input
                    }
                    let range = NSRange(input.startIndex..<input.endIndex, in: input)
                    return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: replace)
                } else {
                    let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
                    return input.replacingOccurrences(of: find, with: replace, options: options)
                }
            }
            return applyToScope(scope, filename: filename, transform: transform)

        case .prefixSuffix(_, let prefix, let suffix, let applyToFullName):
            if applyToFullName {
                return "\(prefix)\(filename)\(suffix)"
            }
            let (stem, ext) = splitName(filename)
            return joinName(stem: "\(prefix)\(stem)\(suffix)", ext: ext)

        case .numbering(_, let template, let start, let step, let padding):
            let (stem, ext) = splitName(filename)
            let numberValue = start + (index * step)
            let width = max(1, padding)
            let formattedNumber = String(format: "%0\(width)d", numberValue)
            let effectiveTemplate = template.isEmpty ? "{name}_{n}" : template
            let newStem = effectiveTemplate
                .replacingOccurrences(of: "{name}", with: stem)
                .replacingOccurrences(of: "{n}", with: formattedNumber)
            return joinName(stem: newStem, ext: ext)

        case .caseTransform(_, let mode, let scope):
            return applyToScope(scope, filename: filename) { Self.transformCase($0, mode: mode) }

        case .changeExtension(_, let newExtension, let lowercaseOnly):
            let (stem, ext) = splitName(filename)
            if lowercaseOnly {
                return joinName(stem: stem, ext: ext.lowercased())
            }
            let cleanExt = newExtension
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return joinName(stem: stem, ext: cleanExt)
        }
    }

    private func applyToScope(
        _ scope: RenameTargetScope,
        filename: String,
        transform: (String) -> String
    ) -> String {
        switch scope {
        case .fullName:
            return transform(filename)
        case .stemOnly:
            let (stem, ext) = splitName(filename)
            return joinName(stem: transform(stem), ext: ext)
        case .extensionOnly:
            let (stem, ext) = splitName(filename)
            guard !ext.isEmpty else { return filename }
            return joinName(stem: stem, ext: transform(ext))
        }
    }

    public static func transformCase(_ text: String, mode: CaseTransformMode) -> String {
        switch mode {
        case .uppercase:
            return text.uppercased()
        case .lowercase:
            return text.lowercased()
        case .titleCase:
            return text.localizedCapitalized
        case .camelCase:
            let words = tokenizeWords(text)
            guard let first = words.first else { return text }
            let head = first.lowercased()
            let tail = words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            return ([head] + tail).joined()
        case .snakeCase:
            let words = tokenizeWords(text)
            return words.isEmpty ? text : words.map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            let words = tokenizeWords(text)
            return words.isEmpty ? text : words.map { $0.lowercased() }.joined(separator: "-")
        }
    }

    private static func tokenizeWords(_ text: String) -> [String] {
        // Split camelCase boundaries, underscores, hyphens, and whitespace.
        var normalized = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            if i > 0 && ch.isUppercase && (chars[i - 1].isLowercase || chars[i - 1].isNumber) {
                normalized.append(" ")
            }
            if ch == "_" || ch == "-" || ch.isWhitespace {
                normalized.append(" ")
            } else {
                normalized.append(ch)
            }
        }
        return normalized
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }
}
