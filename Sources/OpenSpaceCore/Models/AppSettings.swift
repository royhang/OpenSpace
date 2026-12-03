import Foundation

/// Persisted application preferences.
public struct AppSettings: Codable, Equatable, Sendable {
    public var defaultLayout: PaneLayoutMode
    public var foldersFirst: Bool
    public var showHiddenFiles: Bool
    public var showFileExtensions: Bool
    public var confirmPermanentDelete: Bool
    public var preferredTerminal: String
    public var preferredEditor: String
    public var gridIconSize: Double
    public var defaultConflictPolicy: FileConflictPolicy
    public var returnKeyRenames: Bool

    public init(
        defaultLayout: PaneLayoutMode = .dualHorizontal,
        foldersFirst: Bool = true,
        showHiddenFiles: Bool = false,
        showFileExtensions: Bool = true,
        confirmPermanentDelete: Bool = true,
        preferredTerminal: String = "Terminal",
        preferredEditor: String = "Visual Studio Code",
        gridIconSize: Double = 72,
        defaultConflictPolicy: FileConflictPolicy = .rename,
        returnKeyRenames: Bool = true
    ) {
        self.defaultLayout = defaultLayout
        self.foldersFirst = foldersFirst
        self.showHiddenFiles = showHiddenFiles
        self.showFileExtensions = showFileExtensions
        self.confirmPermanentDelete = confirmPermanentDelete
        self.preferredTerminal = preferredTerminal
        self.preferredEditor = preferredEditor
        self.gridIconSize = gridIconSize
        self.defaultConflictPolicy = defaultConflictPolicy
        self.returnKeyRenames = returnKeyRenames
    }
}
