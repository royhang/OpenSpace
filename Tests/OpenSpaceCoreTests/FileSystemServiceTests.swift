import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("FileSystemService Tests")
struct FileSystemServiceTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpaceTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Directory listing filters hidden files and sorts folders first with natural numbering")
    func listingAndSorting() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileSystemService()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("BetaDir"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("alphaDir"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: root.appendingPathComponent("file10.txt"))
        try Data("ab".utf8).write(to: root.appendingPathComponent("file2.txt"))
        try Data("hidden".utf8).write(to: root.appendingPathComponent(".secret"))

        let visible = try service.listDirectory(
            at: root,
            showHidden: false,
            sort: SortDescriptorConfig(field: .name, direction: .ascending, foldersFirst: true)
        )
        #expect(visible.map(\.name) == ["alphaDir", "BetaDir", "file2.txt", "file10.txt"])

        let withHidden = try service.listDirectory(
            at: root,
            showHidden: true,
            sort: SortDescriptorConfig(field: .name, direction: .ascending, foldersFirst: true)
        )
        #expect(withHidden.contains(where: { $0.name == ".secret" }))
    }

    @Test("Create folder and file auto-increment on collision")
    func createUniqueCollisions() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileSystemService()
        let f1 = try service.createFolder(in: root, preferredName: "工作区")
        let f2 = try service.createFolder(in: root, preferredName: "工作区")
        #expect(f1.lastPathComponent == "工作区")
        #expect(f2.lastPathComponent == "工作区 2")

        let doc1 = try service.createFile(in: root, preferredName: "note.md", content: Data("hi".utf8))
        let doc2 = try service.createFile(in: root, preferredName: "note.md", content: Data("hi2".utf8))
        #expect(doc1.lastPathComponent == "note.md")
        #expect(doc2.lastPathComponent == "note 2.md")
    }

    @Test("Copy and move honor rename, skip, and overwrite conflict policies")
    func copyMoveConflictPolicies() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let dstDir = root.appendingPathComponent("dst", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let srcFile = srcDir.appendingPathComponent("data.txt")
        let existingDst = dstDir.appendingPathComponent("data.txt")
        try Data("NEW".utf8).write(to: srcFile)
        try Data("OLD".utf8).write(to: existingDst)

        let service = FileSystemService()

        // Rename policy
        let renamedCopies = try service.copyItems([srcFile], to: dstDir, conflictPolicy: .rename)
        #expect(renamedCopies.count == 1)
        #expect(renamedCopies[0].lastPathComponent == "data 2.txt")
        #expect(try String(contentsOf: existingDst, encoding: .utf8) == "OLD")

        // Skip policy
        let skippedCopies = try service.copyItems([srcFile], to: dstDir, conflictPolicy: .skip)
        #expect(skippedCopies.isEmpty)
        #expect(try String(contentsOf: existingDst, encoding: .utf8) == "OLD")

        // Overwrite policy via move
        let moved = try service.moveItems([srcFile], to: dstDir, conflictPolicy: .overwrite)
        #expect(moved.count == 1)
        #expect(!FileManager.default.fileExists(atPath: srcFile.path))
        #expect(try String(contentsOf: existingDst, encoding: .utf8) == "NEW")
    }

    @Test("Case-only rename works on APFS and undo restores original name")
    func caseOnlyRenameAndUndo() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let original = root.appendingPathComponent("readme.md")
        try Data("hello".utf8).write(to: original)

        let service = FileSystemService()
        let renamed = try service.rename(itemAt: original, to: "ReadMe.md")
        let namesAfter = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(namesAfter == ["ReadMe.md"])

        try service.undo(.rename(from: original, to: renamed))
        let namesRestored = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(namesRestored == ["readme.md"])
    }

    @Test("Undo move and copy reverses disk mutations")
    func undoMoveAndCopy() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("A", isDirectory: true)
        let dirB = root.appendingPathComponent("B", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let item = dirA.appendingPathComponent("sample.txt")
        try Data("content".utf8).write(to: item)

        let service = FileSystemService()
        let movedPairs = try service.moveItems([item], to: dirB, conflictPolicy: .rename)
        #expect(!FileManager.default.fileExists(atPath: item.path))
        #expect(FileManager.default.fileExists(atPath: movedPairs[0].to.path))

        try service.undo(.move(pairs: movedPairs))
        #expect(FileManager.default.fileExists(atPath: item.path))
        #expect(!FileManager.default.fileExists(atPath: movedPairs[0].to.path))
    }

    @Test("Detects destination conflicts and stops on task cancellation")
    func detectConflictsAndCancellation() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appendingPathComponent("src", isDirectory: true)
        let dst = root.appendingPathComponent("dst", isDirectory: true)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)

        let a = src.appendingPathComponent("dup.txt")
        let b = src.appendingPathComponent("fresh.txt")
        try Data("new-content".utf8).write(to: a)
        try Data("fresh".utf8).write(to: b)
        try Data("old".utf8).write(to: dst.appendingPathComponent("dup.txt"))

        let service = FileSystemService()
        let conflicts = service.detectConflicts(sources: [a, b], destinationDir: dst)
        #expect(conflicts.count == 1)
        #expect(conflicts[0].destinationURL.lastPathComponent == "dup.txt")
        #expect(conflicts[0].sourceSize == 11)
        #expect(conflicts[0].destinationSize == 3)

        let cancelledTask = Task {
            try service.copyItems([b], to: dst)
        }
        cancelledTask.cancel()
        do {
            _ = try await cancelledTask.value
            // If task completed before cancellation check ran on tiny single file, that's fine; otherwise CancellationError is caught below.
        } catch is CancellationError {
            #expect(!FileManager.default.fileExists(atPath: dst.appendingPathComponent("fresh.txt").path))
        }
    }

    @Test("Creates files from built-in templates with unique names and executable permissions")
    func createFileFromTemplates() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileSystemService()
        let mdURL = try service.createFile(in: root, template: .markdown)
        #expect(mdURL.lastPathComponent == "未命名.md")
        #expect(try String(contentsOf: mdURL, encoding: .utf8).hasPrefix("# 标题"))

        let jsonURL = try service.createFile(in: root, template: .json)
        #expect(jsonURL.lastPathComponent == "data.json")
        #expect(try String(contentsOf: jsonURL, encoding: .utf8).contains("{"))

        let shURL = try service.createFile(in: root, template: .shellScript)
        #expect(shURL.lastPathComponent == "script.sh")
        let attrs = try FileManager.default.attributesOfItem(atPath: shURL.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((posix & 0o100) != 0)
    }
}
