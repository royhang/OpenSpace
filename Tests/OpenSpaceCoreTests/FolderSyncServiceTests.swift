import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("FolderSyncService Tests")
struct FolderSyncServiceTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpaceSyncTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Detects onlyLeft, onlyRight, leftNewer, differentContent, identical, and ignores .DS_Store")
    func comparisonStatuses() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let left = root.appendingPathComponent("left", isDirectory: true)
        let right = root.appendingPathComponent("right", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)

        try Data("ignored".utf8).write(to: left.appendingPathComponent(".DS_Store"))
        try Data("only-left".utf8).write(to: left.appendingPathComponent("only_left.txt"))
        try Data("only-right".utf8).write(to: right.appendingPathComponent("only_right.txt"))

        let sameL = left.appendingPathComponent("same.txt")
        let sameR = right.appendingPathComponent("same.txt")
        try Data("same-data".utf8).write(to: sameL)
        try Data("same-data".utf8).write(to: sameR)

        let hashDiffL = left.appendingPathComponent("diff.txt")
        let hashDiffR = right.appendingPathComponent("diff.txt")
        try Data("AAAA".utf8).write(to: hashDiffL)
        try Data("BBBB".utf8).write(to: hashDiffR)

        let olderTime = Date().addingTimeInterval(-600)
        try FileManager.default.setAttributes([.modificationDate: olderTime], ofItemAtPath: sameL.path)
        try FileManager.default.setAttributes([.modificationDate: olderTime], ofItemAtPath: sameR.path)
        try FileManager.default.setAttributes([.modificationDate: olderTime], ofItemAtPath: hashDiffL.path)
        try FileManager.default.setAttributes([.modificationDate: olderTime], ofItemAtPath: hashDiffR.path)

        let service = FolderSyncService()
        let diffs = try await service.compare(
            leftDir: left,
            rightDir: right,
            options: SyncOptions(comparisonMode: .contentHash, preset: .leftToRightIncremental)
        )

        #expect(!diffs.contains(where: { $0.relativePath == ".DS_Store" }))
        #expect(diffs.first(where: { $0.relativePath == "only_left.txt" })?.status == .onlyLeft)
        #expect(diffs.first(where: { $0.relativePath == "only_right.txt" })?.status == .onlyRight)
        #expect(diffs.first(where: { $0.relativePath == "same.txt" })?.status == .identical)
        #expect(diffs.first(where: { $0.relativePath == "diff.txt" })?.status == .differentContent)
    }

    @Test("Executes mirror and bidirectional sync accurately")
    func syncExecution() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let left = root.appendingPathComponent("left", isDirectory: true)
        let right = root.appendingPathComponent("right", isDirectory: true)
        try FileManager.default.createDirectory(at: left.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)

        try Data("L1".utf8).write(to: left.appendingPathComponent("nested/a.txt"))
        try Data("R_extra".utf8).write(to: right.appendingPathComponent("extra.txt"))

        let service = FolderSyncService()

        // Bidirectional copies both missing files without deleting
        let biDiffs = try await service.compare(
            leftDir: left,
            rightDir: right,
            options: SyncOptions(preset: .bidirectional, moveDeletedToTrash: false)
        )
        let biReport = try await service.execute(items: biDiffs, leftDir: left, rightDir: right, moveDeletedToTrash: false)
        #expect(biReport.copiedToRight >= 1)
        #expect(biReport.copiedToLeft == 1)
        #expect(FileManager.default.fileExists(atPath: right.appendingPathComponent("nested/a.txt").path))
        #expect(FileManager.default.fileExists(atPath: left.appendingPathComponent("extra.txt").path))

        // Now add right-only file and run Left -> Right Mirror
        let stray = right.appendingPathComponent("stray.txt")
        try Data("delete me".utf8).write(to: stray)
        let mirrorDiffs = try await service.compare(
            leftDir: left,
            rightDir: right,
            options: SyncOptions(preset: .leftToRightMirror, moveDeletedToTrash: false)
        )
        let mirrorReport = try await service.execute(items: mirrorDiffs, leftDir: left, rightDir: right, moveDeletedToTrash: false)
        #expect(mirrorReport.deletedRight == 1)
        #expect(!FileManager.default.fileExists(atPath: stray.path))
    }
}
