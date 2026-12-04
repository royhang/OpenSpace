import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("PathCompletionService Tests")
struct PathCompletionServiceTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpacePathCompletionTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Completes directory prefixes with folders first and hidden files filtered")
    func prefixAndDirectoryOrdering() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Pictures"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("package.json"))
        try Data("h".utf8).write(to: root.appendingPathComponent(".private"))

        let service = PathCompletionService()
        let prefixP = service.completions(for: root.path + "/p")
        #expect(prefixP.count == 3)
        #expect(prefixP[0].hasSuffix("/"))
        #expect(prefixP[1].hasSuffix("/"))
        #expect(prefixP[2].hasSuffix("package.json"))
        #expect(!prefixP.contains(where: { $0.contains(".private") }))

        let hiddenMatches = service.completions(for: root.path + "/.pri")
        #expect(hiddenMatches.count == 1)
        #expect(hiddenMatches[0].hasSuffix(".private"))
    }

    @Test("Computes longest common prefix completion and expands tilde")
    func longestCommonAndTilde() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: root.appendingPathComponent("DesignDocs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DesignAssets"), withIntermediateDirectories: true)

        let service = PathCompletionService()
        let common = service.longestCommonCompletion(for: root.path + "/des")
        #expect(common?.lowercased().hasSuffix("/design") == true)

        let tildeResults = service.completions(for: "~/")
        #expect(!tildeResults.isEmpty)
        #expect(tildeResults.allSatisfy { $0.hasPrefix("~/") })
    }
}
