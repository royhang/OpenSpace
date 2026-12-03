import Foundation

/// Persisted session snapshot for restoring layout and pane tabs across launches.
public struct AppSessionSnapshot: Codable, Sendable {
    public var layoutMode: PaneLayoutMode
    public var panes: [PaneState]
    public var activePaneID: UUID
    public var showSidebar: Bool
    public var showStashShelf: Bool

    public init(
        layoutMode: PaneLayoutMode,
        panes: [PaneState],
        activePaneID: UUID,
        showSidebar: Bool,
        showStashShelf: Bool
    ) {
        self.layoutMode = layoutMode
        self.panes = panes
        self.activePaneID = activePaneID
        self.showSidebar = showSidebar
        self.showStashShelf = showStashShelf
    }
}

/// JSON file persistence for settings, favorites, workspaces, remotes, stash, and last session.
public struct PersistenceService: Sendable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.baseDirectory = appSupport.appendingPathComponent("OpenSpace", isDirectory: true)
        }
    }

    private var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }

    public func loadSettings() -> AppSettings {
        load("settings.json") ?? AppSettings()
    }

    public func saveSettings(_ settings: AppSettings) {
        save(settings, to: "settings.json")
    }

    public func loadFavorites() -> [FavoriteItem] {
        if let loaded: [FavoriteItem] = load("favorites.json"), !loaded.isEmpty {
            return loaded
        }
        return Self.defaultFavorites()
    }

    public func saveFavorites(_ items: [FavoriteItem]) {
        save(items, to: "favorites.json")
    }

    public func loadWorkspaces() -> [WorkspaceConfig] {
        load("workspaces.json") ?? []
    }

    public func saveWorkspaces(_ workspaces: [WorkspaceConfig]) {
        save(workspaces, to: "workspaces.json")
    }

    public func loadRemotes() -> [RemoteConnectionProfile] {
        load("remotes.json") ?? []
    }

    public func saveRemotes(_ profiles: [RemoteConnectionProfile]) {
        save(profiles, to: "remotes.json")
    }

    public func loadStash() -> [StashItem] {
        load("stash.json") ?? []
    }

    public func saveStash(_ items: [StashItem]) {
        save(items, to: "stash.json")
    }

    public func loadSession() -> AppSessionSnapshot? {
        load("session.json")
    }

    public func saveSession(_ session: AppSessionSnapshot) {
        save(session, to: "session.json")
    }

    public static func defaultFavorites() -> [FavoriteItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            FavoriteItem(name: "个人目录", path: home.path, symbolName: "house.fill"),
            FavoriteItem(name: "桌面", path: home.appendingPathComponent("Desktop").path, symbolName: "menubar.dock.rectangle"),
            FavoriteItem(name: "文稿", path: home.appendingPathComponent("Documents").path, symbolName: "doc.fill"),
            FavoriteItem(name: "下载", path: home.appendingPathComponent("Downloads").path, symbolName: "arrow.down.circle.fill"),
            FavoriteItem(name: "应用程序", path: "/Applications", symbolName: "square.grid.2x2.fill"),
            FavoriteItem(name: "根目录", path: "/", symbolName: "internaldrive.fill")
        ]
    }

    private func load<T: Decodable>(_ filename: String) -> T? {
        let url = baseDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, to filename: String) {
        do {
            try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            let url = baseDirectory.appendingPathComponent(filename)
            let data = try encoder.encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            // Best-effort persistence; ignore write errors if disk/sandbox prevents it.
        }
    }
}
