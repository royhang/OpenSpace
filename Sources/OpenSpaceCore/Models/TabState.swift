import Foundation

/// Location navigated within a pane tab.
public enum PaneLocation: Hashable, Codable, Sendable {
    case local(URL)
    case archive(archiveURL: URL, innerPath: String)
    case remote(profileID: UUID, path: String)

    public static func == (lhs: PaneLocation, rhs: PaneLocation) -> Bool {
        switch (lhs, rhs) {
        case (.local(let l), .local(let r)):
            return l.standardizedFileURL.path == r.standardizedFileURL.path
        case (.archive(let lURL, let lInner), .archive(let rURL, let rInner)):
            return lURL.standardizedFileURL.path == rURL.standardizedFileURL.path && lInner == rInner
        case (.remote(let lID, let lPath), .remote(let rID, let rPath)):
            return lID == rID && lPath == rPath
        default:
            return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .local(let url):
            hasher.combine(0)
            hasher.combine(url.standardizedFileURL.path)
        case .archive(let archiveURL, let innerPath):
            hasher.combine(1)
            hasher.combine(archiveURL.standardizedFileURL.path)
            hasher.combine(innerPath)
        case .remote(let profileID, let path):
            hasher.combine(2)
            hasher.combine(profileID)
            hasher.combine(path)
        }
    }

    public var localURL: URL? {
        if case .local(let url) = self { return url }
        return nil
    }

    public var displayTitle: String {
        switch self {
        case .local(let url):
            if url.path == "/" { return "Macintosh HD" }
            return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        case .archive(let archiveURL, let innerPath):
            if innerPath.isEmpty {
                return archiveURL.lastPathComponent
            }
            return URL(fileURLWithPath: innerPath).lastPathComponent
        case .remote(_, let path):
            let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed.isEmpty { return "/" }
            return URL(fileURLWithPath: trimmed).lastPathComponent
        }
    }

    public var pathDescription: String {
        switch self {
        case .local(let url):
            return url.path
        case .archive(let archiveURL, let innerPath):
            if innerPath.isEmpty { return archiveURL.path }
            return "\(archiveURL.path) :: /\(innerPath)"
        case .remote(_, let path):
            return path
        }
    }
}

/// State of a single tab inside a file pane, including back/forward history.
public struct TabState: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var location: PaneLocation
    public var history: [PaneLocation]
    public var historyIndex: Int
    public var viewMode: FileViewMode
    public var sortConfig: SortDescriptorConfig
    public var showHidden: Bool
    public var isLocked: Bool
    public var filterText: String

    public init(
        id: UUID = UUID(),
        location: PaneLocation,
        viewMode: FileViewMode = .list,
        sortConfig: SortDescriptorConfig = SortDescriptorConfig(),
        showHidden: Bool = false,
        isLocked: Bool = false,
        filterText: String = ""
    ) {
        self.id = id
        self.location = location
        self.history = [location]
        self.historyIndex = 0
        self.viewMode = viewMode
        self.sortConfig = sortConfig
        self.showHidden = showHidden
        self.isLocked = isLocked
        self.filterText = filterText
    }

    public var title: String {
        location.displayTitle
    }

    public var canGoBack: Bool {
        historyIndex > 0
    }

    public var canGoForward: Bool {
        historyIndex >= 0 && historyIndex < history.count - 1
    }

    public mutating func navigate(to newLocation: PaneLocation) {
        guard newLocation != location else { return }
        if historyIndex < history.count - 1 {
            history = Array(history.prefix(historyIndex + 1))
        }
        history.append(newLocation)
        historyIndex = history.count - 1
        location = newLocation
        filterText = ""
    }

    @discardableResult
    public mutating func goBack() -> Bool {
        guard canGoBack else { return false }
        historyIndex -= 1
        location = history[historyIndex]
        filterText = ""
        return true
    }

    @discardableResult
    public mutating func goForward() -> Bool {
        guard canGoForward else { return false }
        historyIndex += 1
        location = history[historyIndex]
        filterText = ""
        return true
    }

    /// Computes parent location if applicable; returns nil when already at root.
    public func parentLocation() -> PaneLocation? {
        switch location {
        case .local(let url):
            let standardized = url.standardizedFileURL
            if standardized.path == "/" { return nil }
            return .local(standardized.deletingLastPathComponent().standardizedFileURL)
        case .archive(let archiveURL, let innerPath):
            let normalized = innerPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if normalized.isEmpty {
                return .local(archiveURL.deletingLastPathComponent().standardizedFileURL)
            }
            let components = normalized.split(separator: "/").dropLast()
            return .archive(archiveURL: archiveURL, innerPath: components.joined(separator: "/"))
        case .remote(let profileID, let path):
            let normalized = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if normalized.isEmpty { return nil }
            let components = normalized.split(separator: "/").dropLast()
            let parent = "/" + components.joined(separator: "/")
            return .remote(profileID: profileID, path: parent)
        }
    }
}
