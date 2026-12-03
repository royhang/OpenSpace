import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("BatchRenameService Tests")
struct BatchRenameServiceTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpaceBatchRenameTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Chained find/replace, regex, prefix/suffix, numbering, case transform, and extension change")
    func chainedRulesPreview() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let urls = [
            root.appendingPathComponent("IMG_001 raw.JPEG"),
            root.appendingPathComponent("IMG_002 raw.JPEG")
        ]

        let rules: [BatchRenameRule] = [
            .findReplace(find: #"^IMG_(\d+)\s+raw$"#, replace: "photo-$1", isRegex: true, caseSensitive: false, scope: .stemOnly),
            .caseTransform(mode: .snakeCase, scope: .stemOnly),
            .prefixSuffix(prefix: "2026_", suffix: "_final", applyToFullName: false),
            .numbering(template: "{n}_{name}", start: 1, step: 1, padding: 2),
            .changeExtension(newExtension: "", lowercaseOnly: true)
        ]

        let service = BatchRenameService()
        let preview = service.preview(urls: urls, rules: rules)

        #expect(preview.count == 2)
        #expect(preview[0].newName == "01_2026_photo_001_final.jpeg")
        #expect(preview[1].newName == "02_2026_photo_002_final.jpeg")
        #expect(preview.allSatisfy { $0.status == .ready })
    }

    @Test("Detects duplicate target names, existing sibling conflicts, and invalid characters")
    func conflictAndValidationDetection() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        let unselected = root.appendingPathComponent("taken.txt")
        try Data().write(to: a)
        try Data().write(to: b)
        try Data().write(to: unselected)

        let service = BatchRenameService()

        // Duplicate target collision between selected files
        let dupPreview = service.preview(
            urls: [a, b],
            rules: [.findReplace(find: #"^[ab]$"#, replace: "same", isRegex: true, caseSensitive: false, scope: .stemOnly)]
        )
        #expect(dupPreview.allSatisfy {
            if case .conflict = $0.status { return true }
            return false
        })

        // Collision with unselected file on disk
        let siblingPreview = service.preview(
            urls: [a],
            rules: [.findReplace(find: "a", replace: "taken", isRegex: false, caseSensitive: false, scope: .stemOnly)]
        )
        if case .conflict = siblingPreview[0].status {
            // expected
        } else {
            Issue.record("Expected conflict with unselected sibling file")
        }

        // Invalid slash in name
        let invalidPreview = service.preview(
            urls: [a],
            rules: [.prefixSuffix(prefix: "bad/", suffix: "", applyToFullName: false)]
        )
        if case .invalid = invalidPreview[0].status {
            // expected
        } else {
            Issue.record("Expected invalid status for slash in filename")
        }
    }

    @Test("Two-phase atomic execution handles circular swap rename and undo cleanly")
    func circularSwapAndUndo() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileA = root.appendingPathComponent("a.txt")
        let fileB = root.appendingPathComponent("b.txt")
        try Data("fromA".utf8).write(to: fileA)
        try Data("fromB".utf8).write(to: fileB)

        let service = BatchRenameService()
        let items = [
            BatchRenamePreviewItem(originalURL: fileA, originalName: "a.txt", newName: "b.txt", status: .ready),
            BatchRenamePreviewItem(originalURL: fileB, originalName: "b.txt", newName: "a.txt", status: .ready)
        ]

        let undoRecord = try service.execute(previewItems: items)
        #expect(try String(contentsOf: fileA, encoding: .utf8) == "fromB")
        #expect(try String(contentsOf: fileB, encoding: .utf8) == "fromA")

        try FileSystemService().undo(undoRecord)
        #expect(try String(contentsOf: fileA, encoding: .utf8) == "fromA")
        #expect(try String(contentsOf: fileB, encoding: .utf8) == "fromB")
    }
}
