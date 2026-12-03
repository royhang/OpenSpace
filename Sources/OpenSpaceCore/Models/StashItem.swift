import Foundation

/// Item held temporarily in the cross-directory Stash Shelf.
public struct StashItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let addedAt: Date

    public init(id: UUID = UUID(), url: URL, addedAt: Date = Date()) {
        self.id = id
        self.url = url
        self.addedAt = addedAt
    }

    public var name: String {
        url.lastPathComponent
    }
}
