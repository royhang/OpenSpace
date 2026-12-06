import AppKit
import OpenSpaceCore
import SwiftUI

@MainActor
private final class KeyboardMonitorBox {
    var monitor: Any?
}

/// Root window shell: Sidebar + Multi-Pane Workspace + Collapsible Stash Shelf + Toolbar + Modals.
struct MainWindowView: View {
    @Bindable var store: AppStore
    @LocalState private var keyboardMonitorBox = KeyboardMonitorBox()

    var body: some View {
        ZStack(alignment: .bottom) {
            QuickLookResponderHost(controller: store.quickLookController)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

            HSplitView {
                if store.showSidebar {
                    SidebarView(store: store)
                        .frame(minWidth: 185, idealWidth: 210, maxWidth: 260)
                }

                VStack(spacing: 0) {
                    MultiPaneContainerView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if store.showStashShelf {
                        Divider()
                        StashShelfView(store: store)
                    }
                }
                .frame(minWidth: 540, maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = store.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? .red : .green)
                    Text(toast.text)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .padding(.bottom, store.showStashShelf ? 78 : 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(store.activePane.activeTab.title)
        .navigationSubtitle("\(store.activeItems.count) 项")
        .animation(.easeInOut(duration: 0.18), value: store.toastMessage)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    store.showSidebar.toggle()
                    store.saveSession()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help("显示/隐藏侧边栏 (⌘⌥S)")

                Picker("布局", selection: Binding(
                    get: { store.layoutMode },
                    set: { store.setLayout($0) }
                )) {
                    ForEach([PaneLayoutMode.single, .dualHorizontal, .tripleLeft, .quadGrid], id: \.self) { mode in
                        Image(systemName: mode.symbolName)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .help("快速切换单/双/三/四窗格")

                Menu {
                    ForEach(PaneLayoutMode.allCases, id: \.self) { mode in
                        Button {
                            store.setLayout(mode)
                        } label: {
                            HStack {
                                Label(mode.displayName, systemImage: mode.symbolName)
                                if store.layoutMode == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "rectangle.3.group")
                }
                .menuStyle(.borderlessButton)
                .help("全部多窗格布局（含上下分栏与右/上主窗格）")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.createNewFolder()
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                .help("新建文件夹 (⌘⇧N)")

                Button {
                    store.showStashShelf.toggle()
                    store.saveSession()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: store.stashItems.isEmpty ? "tray" : "tray.full.fill")
                        if !store.stashItems.isEmpty {
                            Text("\(store.stashItems.count)")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3.5)
                                .padding(.vertical, 0.5)
                                .background(Color.accentColor, in: Capsule())
                                .offset(x: 6, y: -5)
                        }
                    }
                }
                .help("显示/隐藏跨目录暂存架 (⌘⇧B)")

                Button {
                    store.showSearchSheet = true
                } label: {
                    Label("高级搜索", systemImage: "magnifyingglass")
                }
                .help("递归搜索与条件过滤 (⌘⇧F)")

                Menu {
                    Button {
                        store.showQuickJumpSheet = true
                    } label: {
                        Label("快速跳转... (⌘P)", systemImage: "bolt.circle")
                    }

                    Divider()

                    Button {
                        store.showBatchRenameSheet = true
                    } label: {
                        Label("批量重命名...", systemImage: "character.cursor.ibeam")
                    }
                    .disabled(store.selectedLocalURLs(for: store.activePaneID).isEmpty)

                    Button {
                        store.showFolderSyncSheet = true
                    } label: {
                        Label("双窗格目录对比与同步...", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Button {
                        store.showRemoteManagerSheet = true
                    } label: {
                        Label("远程连接 (SFTP / SMB / WebDAV)...", systemImage: "network")
                    }

                    Button {
                        store.showWorkspaceSheet = true
                    } label: {
                        Label("工作区管理...", systemImage: "square.stack.3d.up")
                    }

                    Divider()

                    Button {
                        store.calculateFolderSizes()
                    } label: {
                        Label("计算文件夹体积", systemImage: "chart.pie")
                    }

                    Button {
                        store.openActiveInTerminal()
                    } label: {
                        Label("在终端中打开", systemImage: "terminal")
                    }
                } label: {
                    Label("效率工具", systemImage: "wrench.and.screwdriver")
                }
                .help("批量重命名、目录同步、远程连接与工作区")

                Button {
                    store.showTransferPopover.toggle()
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: store.activeTransferCount > 0 ? "arrow.down.circle.fill" : "arrow.down.circle")
                        if store.activeTransferCount > 0 {
                            Circle()
                                .fill(.tint)
                                .frame(width: 7, height: 7)
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .popover(isPresented: $store.showTransferPopover) {
                    TransferQueueView(store: store)
                }
                .help("传输与操作队列")
            }
        }
        .sheet(isPresented: $store.showBatchRenameSheet) {
            BatchRenameSheet(store: store)
        }
        .sheet(isPresented: $store.showFolderSyncSheet) {
            FolderSyncSheet(store: store)
        }
        .sheet(isPresented: $store.showRemoteManagerSheet) {
            RemoteManagerSheet(store: store)
        }
        .sheet(isPresented: $store.showSearchSheet) {
            SearchOverlayView(store: store)
        }
        .sheet(isPresented: $store.showQuickJumpSheet) {
            QuickJumpSheet(store: store)
        }
        .sheet(isPresented: $store.showWorkspaceSheet) {
            WorkspaceManagerSheet(store: store)
        }
        .sheet(item: $store.inspectorItem) { item in
            FileInspectorPopover(store: store, item: item)
        }
        .sheet(item: $store.pendingConflictSession) { session in
            FileConflictSheet(store: store, session: session)
        }
        .confirmationDialog(
            "确定永久删除这些项目？",
            isPresented: Binding(
                get: { store.permanentDeleteConfirmationURLs != nil },
                set: { if !$0 { store.permanentDeleteConfirmationURLs = nil } }
            ),
            presenting: store.permanentDeleteConfirmationURLs
        ) { urls in
            Button("永久删除（\(urls.count) 项）", role: .destructive) {
                store.confirmPermanentDelete(urls: urls)
            }
            Button("取消", role: .cancel) {
                store.permanentDeleteConfirmationURLs = nil
            }
        } message: { urls in
            Text("此操作无法撤销，将立即从磁盘抹除 \(urls.count) 个项目。")
        }
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            if let monitor = keyboardMonitorBox.monitor {
                NSEvent.removeMonitor(monitor)
                keyboardMonitorBox.monitor = nil
            }
        }
    }

    private func installKeyboardMonitor() {
        guard keyboardMonitorBox.monitor == nil else { return }
        keyboardMonitorBox.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Let modal sheets and active text editors handle their own keys.
            if let window = NSApp.keyWindow, window.attachedSheet != nil {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSTextView {
                if event.keyCode == 53 { // Escape exits inline editing cleanly
                    store.cancelInlineRename()
                }
                return event
            }
            if NSApp.keyWindow?.firstResponder is OpenSpaceTableView {
                return event
            }
            if store.renamingItemID != nil {
                return event
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Spacebar -> Quick Look
            if event.keyCode == 49 && flags.isEmpty {
                store.toggleQuickLook()
                return nil
            }

            // Return -> Inline rename (if enabled in settings)
            if event.keyCode == 36 && flags.isEmpty {
                if store.settings.returnKeyRenames && !store.selectedItems(for: store.activePaneID).isEmpty {
                    store.beginInlineRename()
                    return nil
                }
                return event
            }

            // Up / Down arrows -> Move selection
            if event.keyCode == 126 && flags.isEmpty {
                store.moveSelection(delta: -1)
                return nil
            }
            if event.keyCode == 125 && flags.isEmpty {
                store.moveSelection(delta: 1)
                return nil
            }

            // Left / Right arrows -> Navigate columns in Column view
            if store.activePane.activeTab.viewMode == .column && flags.isEmpty {
                if event.keyCode == 123 { // Left -> parent
                    store.goUp()
                    return nil
                }
                if event.keyCode == 124 { // Right -> enter selected folder
                    if let first = store.selectedItems(for: store.activePaneID).first,
                       first.isNavigableFolder || first.isArchive {
                        store.openItem(first, in: store.activePaneID)
                        return nil
                    }
                }
            }

            // Tab -> Switch active pane when no modifiers are held
            if event.keyCode == 48 && flags.isEmpty {
                store.focusNextPane()
                return nil
            }

            // Backspace -> Go up directory when no modifiers
            if event.keyCode == 51 && flags.isEmpty {
                store.goUp()
                return nil
            }

            return event
        }
    }
}
