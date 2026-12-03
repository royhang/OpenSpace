import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("ArchiveService Tests")
struct ArchiveServiceTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpaceArchiveTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Create, inspect, browse virtual folders, and extract ZIP and TAR.GZ archives")
    func archiveLifecycle() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let payload = root.appendingPathComponent("bundle", isDirectory: true)
        let sub = payload.appendingPathComponent("sub folder", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data("hello zip".utf8).write(to: payload.appendingPathComponent("root.txt"))
        try Data("nested 中文".utf8).write(to: sub.appendingPathComponent("notes 1.md"))

        let service = ArchiveService()
        let zipURL = root.appendingPathComponent("test.zip")
        let tarGzURL = root.appendingPathComponent("test.tar.gz")

        try await service.createArchive(from: [payload], format: .zip, destinationURL: zipURL)
        try await service.createArchive(from: [payload], format: .tarGz, destinationURL: tarGzURL)

        let zipEntries = try await service.listEntries(of: zipURL)
        #expect(zipEntries.contains(where: { $0.path == "bundle/sub folder/notes 1.md" }))

        let tarEntries = try await service.listEntries(of: tarGzURL)
        #expect(tarEntries.contains(where: { $0.path == "bundle/root.txt" }))

        let topItems = service.children(of: zipEntries, atVirtualPath: "bundle", archiveURL: zipURL)
        #expect(topItems.contains(where: { $0.name == "sub folder" && $0.isDirectory }))
        #expect(topItems.contains(where: { $0.name == "root.txt" && !$0.isDirectory }))

        let extractSingleDir = root.appendingPathComponent("single_out", isDirectory: true)
        let extractedFile = try await service.extractEntry(
            archiveURL: zipURL,
            entryPath: "bundle/sub folder/notes 1.md",
            to: extractSingleDir
        )
        #expect(try String(contentsOf: extractedFile, encoding: .utf8) == "nested 中文")

        let extractAllDir = root.appendingPathComponent("all_out", isDirectory: true)
        _ = try await service.extractAll(archiveURL: tarGzURL, to: extractAllDir)
        let restoredRoot = extractAllDir.appendingPathComponent("bundle/root.txt")
        #expect(try String(contentsOf: restoredRoot, encoding: .utf8) == "hello zip")
    }

    @Test("Synthesizes implicit parent directories and blocks path traversal entries")
    func implicitDirsAndZipSlipSafety() async throws {
        let entries = [
            ArchiveEntry(path: "a/b/c.txt", isDirectory: false, uncompressedSize: 42),
            ArchiveEntry(path: "../evil.txt", isDirectory: false, uncompressedSize: 10)
        ]
        let archiveURL = URL(fileURLWithPath: "/tmp/fake.zip")
        let service = ArchiveService()

        let rootChildren = service.children(of: entries, atVirtualPath: "", archiveURL: archiveURL)
        #expect(rootChildren.map(\.name) == ["a"])
        #expect(rootChildren[0].isDirectory == true)

        let nestedChildren = service.children(of: entries, atVirtualPath: "a/b", archiveURL: archiveURL)
        #expect(nestedChildren.map(\.name) == ["c.txt"])

        await #expect(throws: ArchiveServiceError.self) {
            _ = try await service.extractEntry(
                archiveURL: archiveURL,
                entryPath: "../../etc/passwd",
                to: URL(fileURLWithPath: "/tmp/out")
            )
        }
    }
}
