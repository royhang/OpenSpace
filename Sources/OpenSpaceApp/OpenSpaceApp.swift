import AppKit
import OpenSpaceCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct OpenSpaceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let store = AppStore()

    var body: some Scene {
        WindowGroup("OpenSpace") {
            MainWindowView(store: store)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1220, height: 780)
        .windowStyle(.titleBar)
        .commands {
            openSpaceCommands
        }

        Settings {
            SettingsView(store: store)
        }
    }

    @CommandsBuilder
    private var openSpaceCommands: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建标签页") {
                store.addTab()
            }
            .keyboardShortcut("t", modifiers: .command)

            Button("关闭标签页") {
                store.closeTab(store.activePane.activeTabID)
            }
            .keyboardShortcut("w", modifiers: .command)

            Divider()

            Button("新建文件夹") {
                store.createNewFolder()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("新建空白文件") {
                store.createNewFile()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Menu("从模板新建文件") {
                ForEach(NewFileTemplate.allCases) { template in
                    Button {
                        store.createNewFile(template: template)
                    } label: {
                        Label(template.displayName, systemImage: template.symbolName)
                    }
                }
            }

            Divider()

            Button("打开所选项目") {
                store.openSelected()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Quick Look 预览") {
                store.toggleQuickLook()
            }
            .keyboardShortcut(" ", modifiers: [])

            Button("显示简介") {
                store.inspectorItem = store.selectedItems(for: store.activePaneID).first
            }
            .keyboardShortcut("i", modifiers: .command)

            Divider()

            Button("在终端中打开") {
                store.openActiveInTerminal()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])

            Button("在外部编辑器中打开") {
                store.openSelectedInEditor()
            }

            Divider()

            Button("移到废纸篓") {
                store.trashSelected()
            }
            .keyboardShortcut(.delete, modifiers: .command)

            Button("永久删除...") {
                store.requestPermanentDeleteSelected()
            }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
        }

        CommandGroup(replacing: .undoRedo) {
            Button("撤销文件操作") {
                store.undoLastAction()
            }
            .keyboardShortcut("z", modifiers: .command)
        }

        CommandGroup(replacing: .pasteboard) {
            Button("剪切") {
                store.cutSelected()
            }
            .keyboardShortcut("x", modifiers: .command)

            Button("复制") {
                store.copySelected()
            }
            .keyboardShortcut("c", modifiers: .command)

            Button("粘贴") {
                store.pasteIntoActivePane(forceMove: false)
            }
            .keyboardShortcut("v", modifiers: .command)

            Button("移动项目到这里") {
                store.pasteIntoActivePane(forceMove: true)
            }
            .keyboardShortcut("v", modifiers: [.command, .option])

            Divider()

            Button("全选") {
                store.selectAll()
            }
            .keyboardShortcut("a", modifiers: .command)

            Button("重命名") {
                store.beginInlineRename()
            }

            Button("批量重命名...") {
                if !store.selectedLocalURLs(for: store.activePaneID).isEmpty {
                    store.showBatchRenameSheet = true
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("复制路径") {
                store.copySelectedPaths()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
        }

        CommandMenu("显示") {
            Button("列表视图") { store.setViewMode(.list) }
                .keyboardShortcut("1", modifiers: [.command, .control])
            Button("图标视图") { store.setViewMode(.grid) }
                .keyboardShortcut("2", modifiers: [.command, .control])
            Button("分栏视图") { store.setViewMode(.column) }
                .keyboardShortcut("3", modifiers: [.command, .control])

            Divider()

            Button("显示/隐藏隐藏文件") {
                store.toggleShowHidden()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])

            Button("切换侧边栏") {
                store.showSidebar.toggle()
                store.saveSession()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("切换暂存架") {
                store.showStashShelf.toggle()
                store.saveSession()
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])

            Divider()

            Button("计算文件夹体积") {
                store.calculateFolderSizes()
            }
            .keyboardShortcut("j", modifiers: [.command, .option])

            Button("刷新当前窗格") {
                store.loadPane(store.activePaneID)
            }
            .keyboardShortcut("r", modifiers: .command)
        }

        CommandMenu("布局") {
            Button("单窗格") { store.setLayout(.single) }
                .keyboardShortcut("1", modifiers: .command)
            Button("左右双窗格") { store.setLayout(.dualHorizontal) }
                .keyboardShortcut("2", modifiers: .command)
            Button("上下双窗格") { store.setLayout(.dualVertical) }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button("三窗格（左主）") { store.setLayout(.tripleLeft) }
                .keyboardShortcut("3", modifiers: .command)
            Button("三窗格（右主）") { store.setLayout(.tripleRight) }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Button("三窗格（上主）") { store.setLayout(.tripleTop) }
            Button("四窗格") { store.setLayout(.quadGrid) }
                .keyboardShortcut("4", modifiers: .command)

            Divider()

            Button("切换到下一窗格") {
                store.focusNextPane()
            }
            .keyboardShortcut(.tab, modifiers: .control)
        }

        CommandMenu("前往") {
            Button("快速跳转...") {
                store.showQuickJumpSheet = true
            }
            .keyboardShortcut("p", modifiers: .command)

            Divider()

            Button("后退") { store.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button("前进") { store.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            Button("上级目录") { store.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("编辑路径栏") {
                store.editingPathPaneID = store.activePaneID
            }
            .keyboardShortcut("l", modifiers: .command)
            Button("过滤当前目录") {
                store.focusFilterPaneID = store.activePaneID
            }
            .keyboardShortcut("f", modifiers: .command)

            Divider()

            Button("个人目录") {
                store.navigate(to: .local(FileManager.default.homeDirectoryForCurrentUser))
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])

            Button("桌面") {
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
                store.navigate(to: .local(url))
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Button("下载") {
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                store.navigate(to: .local(url))
            }
            .keyboardShortcut("l", modifiers: [.command, .option])

            Button("应用程序") {
                store.navigate(to: .local(URL(fileURLWithPath: "/Applications")))
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])

            if !store.recentDirectories.isEmpty {
                Divider()
                Menu("最近访问") {
                    ForEach(store.recentDirectories.prefix(12), id: \.path) { url in
                        Button(url.path) {
                            store.navigate(to: .local(url))
                        }
                    }
                }
            }
        }

        CommandMenu("工具") {
            Button("复制到另一窗格") {
                store.copyToOtherPane()
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button("移动到另一窗格") {
                store.moveToOtherPane()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Divider()

            Button("高级递归搜索...") {
                store.showSearchSheet = true
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])

            Button("双窗格目录对比与同步...") {
                store.showFolderSyncSheet = true
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("远程连接管理...") {
                store.showRemoteManagerSheet = true
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])

            Button("工作区管理...") {
                store.showWorkspaceSheet = true
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])

            Divider()

            Button("打包为 ZIP") {
                store.compressSelected(format: .zip)
            }
            Button("打包为 TAR.GZ") {
                store.compressSelected(format: .tarGz)
            }
        }
    }
}
