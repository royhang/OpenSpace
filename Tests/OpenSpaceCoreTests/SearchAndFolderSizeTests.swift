import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("Search and FolderSize Tests")
struct SearchAndFolderSizeTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpaceSearchTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Recursive search supports substring, regex, extension, minSize, and hidden toggle")
    func recursiveSearchFilters() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        try Data(repeating: 65, count: 2048).write(to: sub.appendingPathComponent("AppMain.swift"))
        try Data(repeating: 66, count: 64).write(to: sub.appendingPathComponent("SmallHelper.swift"))
        try Data("notes".utf8).write(to: root.appendingPathComponent("README.md"))
        try Data("secret".utf8).write(to: root.appendingPathComponent(".hidden.swift"))

        let search = SearchService()

        // Extension + minSize
        let largeSwift = try await search.recursiveSearch(
            in: root,
            query: SearchQuery(extensions: ["swift"], minSizeBytes: 1024, includeHidden: false)
        )
        #expect(largeSwift.map(\.name) == ["AppMain.swift"])

        // Regex match
        let regexFound = try await search.recursiveSearch(
            in: root,
            query: SearchQuery(text: #"^App.*\.swift$"#, isRegex: true, includeHidden: false)
        )
        #expect(regexFound.map(\.name) == ["AppMain.swift"])

        // Hidden included
        let withHidden = try await search.recursiveSearch(
            in: root,
            query: SearchQuery(text: "hidden", includeHidden: true)
        )
        #expect(withHidden.map(\.name) == [".hidden.swift"])
    }

    @Test("FolderSizeService sums nested bytes and supports cache invalidation")
    func folderSizeCalculation() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sub = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let f1 = root.appendingPathComponent("one.bin")
        let f2 = sub.appendingPathComponent("two.bin")
        try Data(repeating: 1, count: 4096).write(to: f1)
        try Data(repeating: 2, count: 8192).write(to: f2)

        let service = FolderSizeService()
        let firstSize = await service.calculateSize(of: root)
        #expect(firstSize >= 12288)
        #expect(await service.cachedSize(for: root) == firstSize)

        try Data(repeating: 3, count: 16384).write(to: root.appendingPathComponent("three.bin"))
        await service.invalidate(url: root)
        #expect(await service.cachedSize(for: root) == nil)

        let updatedSize = await service.calculateSize(of: root)
        #expect(updatedSize > firstSize)
    }

    @Test("Streaming recursive search yields matches across incremental batches")
    func streamingSearchBatches() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        for i in 1...7 {
            try Data("item \(i)".utf8).write(to: root.appendingPathComponent("note_\(i).md"))
        }

        let search = SearchService()
        var batchCount = 0
        var allNames: [String] = []
        for try await batch in search.recursiveSearchStream(
            in: root,
            query: SearchQuery(extensions: ["md"]),
            batchSize: 3
        ) {
            batchCount += 1
            allNames.append(contentsOf: batch.map(\.name))
        }

        #expect(batchCount >= 2)
        #expect(allNames.count == 7)
    }
}
