import Foundation
import Testing
@testable import OpenSpaceCore

@Suite("Workspace, Tabs, Layout, and Persistence Tests")
struct WorkspaceAndPersistenceTests {
    @Test("PaneLayoutMode exposes accurate visible pane counts")
    func layoutCounts() {
        #expect(PaneLayoutMode.single.visiblePaneCount == 1)
        #expect(PaneLayoutMode.dualHorizontal.visiblePaneCount == 2)
        #expect(PaneLayoutMode.dualVertical.visiblePaneCount == 2)
        #expect(PaneLayoutMode.tripleLeft.visiblePaneCount == 3)
        #expect(PaneLayoutMode.tripleRight.visiblePaneCount == 3)
        #expect(PaneLayoutMode.tripleTop.visiblePaneCount == 3)
        #expect(PaneLayoutMode.quadGrid.visiblePaneCount == 4)
    }

    @Test("TabState history navigation and parent location calculation")
    func tabNavigation() {
        var tab = TabState(location: .local(URL(fileURLWithPath: "/Users")))
        #expect(!tab.canGoBack)
        #expect(!tab.canGoForward)

        tab.navigate(to: .local(URL(fileURLWithPath: "/Users/test")))
        tab.navigate(to: .local(URL(fileURLWithPath: "/Users/test/Docs")))
        #expect(tab.canGoBack)
        #expect(!tab.canGoForward)

        #expect(tab.goBack() == true)
        #expect(tab.location == .local(URL(fileURLWithPath: "/Users/test")))
        #expect(tab.canGoForward)

        // Navigating to a new branch drops forward stack
        tab.navigate(to: .local(URL(fileURLWithPath: "/tmp")))
        #expect(!tab.canGoForward)

        // Archive parent location
        let archiveTab = TabState(location: .archive(archiveURL: URL(fileURLWithPath: "/tmp/a.zip"), innerPath: "x/y"))
        #expect(archiveTab.parentLocation() == .archive(archiveURL: URL(fileURLWithPath: "/tmp/a.zip"), innerPath: "x"))
        let archiveRootTab = TabState(location: .archive(archiveURL: URL(fileURLWithPath: "/tmp/a.zip"), innerPath: ""))
        #expect(archiveRootTab.parentLocation() == .local(URL(fileURLWithPath: "/tmp")))
    }

    @Test("PaneState prevents closing locked or final tab and supports duplication")
    func paneTabLockingAndClosing() {
        var pane = PaneState(defaultLocation: .local(URL(fileURLWithPath: "/tmp")))
        let firstID = pane.tabs[0].id
        #expect(pane.closeTab(id: firstID) == false)

        let second = pane.addTab(location: .local(URL(fileURLWithPath: "/Users")))
        pane.toggleLock(id: second.id)
        #expect(pane.closeTab(id: second.id) == false)

        pane.toggleLock(id: second.id)
        #expect(pane.closeTab(id: second.id) == true)

        let dup = pane.duplicateTab(id: firstID)
        #expect(dup != nil)
        #expect(pane.tabs.count == 2)
    }

    @Test("PersistenceService round-trips settings, workspaces, remotes, stash, and session")
    func persistenceRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSpacePersistenceTests_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = PersistenceService(baseDirectory: dir)

        var settings = AppSettings()
        settings.defaultLayout = .quadGrid
        settings.preferredTerminal = "iTerm"
        service.saveSettings(settings)
        #expect(service.loadSettings() == settings)

        let profile = RemoteConnectionProfile(name: "NAS", protocolType: .sftp, host: "nas.local", username: "admin")
        service.saveRemotes([profile])
        #expect(service.loadRemotes() == [profile])

        let pane = PaneState(defaultLocation: .local(URL(fileURLWithPath: "/tmp")))
        let ws = WorkspaceConfig(name: "Dev", layoutMode: .dualHorizontal, panes: [pane])
        service.saveWorkspaces([ws])
        #expect(service.loadWorkspaces().first?.name == "Dev")

        let stash = [StashItem(url: URL(fileURLWithPath: "/tmp/demo.txt"))]
        service.saveStash(stash)
        #expect(service.loadStash().first?.url == URL(fileURLWithPath: "/tmp/demo.txt"))

        let session = AppSessionSnapshot(
            layoutMode: .tripleLeft,
            panes: [pane],
            activePaneID: pane.id,
            showSidebar: false,
            showStashShelf: true
        )
        service.saveSession(session)
        let loadedSession = service.loadSession()
        #expect(loadedSession?.layoutMode == .tripleLeft)
        #expect(loadedSession?.showSidebar == false)

        // Legacy v1 session without version field is ignored so new defaults apply
        let legacyJSON = """
        {
          "activePaneID": "\(pane.id.uuidString)",
          "layoutMode": "dualHorizontal",
          "panes": [],
          "showSidebar": true,
          "showStashShelf": true
        }
        """
        try Data(legacyJSON.utf8).write(to: dir.appendingPathComponent("session.json"))
        #expect(service.loadSession() == nil)

        let recents = ["/Users/demo/Projects", "/Users/demo/Downloads"]
        service.saveRecentPaths(recents)
        #expect(service.loadRecentPaths() == recents)
    }
}
