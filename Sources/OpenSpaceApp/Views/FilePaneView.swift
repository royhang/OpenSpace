import AppKit
import OpenSpaceCore
import SwiftUI

/// Single file pane with tab bar, navigation/path bar, optional archive/remote banner,
/// file content area (List/Grid/Column), and status footer.
struct FilePaneView: View {
    @Bindable var store: AppStore
    let pane: PaneState

    @FocusState private var isFilterFocused: Bool
    @LocalState private var isPaneDropTargeted = false

    private var isActive: Bool {
        store.activePaneID == pane.id
    }

    private var items: [FileItem] {
        store.filteredItems(for: pane.id)
    }

    private var selectedItems: [FileItem] {
        store.selectedItems(for: pane.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Active indicator top line
            Rectangle()
                .fill(isActive ? Color.accentColor : Color.clear)
                .frame(height: 2)

            tabBar
            Divider()
            navigationBar
            Divider()
            contextBanner

            // Content area
            ZStack {
                if let errorText = store.errorByPane[pane.id] {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text("无法读取目录")
                            .font(.headline)
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        Button("重试") {
                            store.loadPane(pane.id)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    paneContentView
                }

                if store.loadingByPane[pane.id] == true && items.isEmpty {
                    ProgressView("正在加载...")
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.accentColor, lineWidth: isPaneDropTargeted ? 2 : 0)
            )
            .onDrop(of: [.fileURL], isTargeted: $isPaneDropTargeted) { providers in
                let isCopy = NSEvent.modifierFlags.contains(.option)
                let fallback = store.draggingURLs
                loadDroppedFileURLs(from: providers) { urls in
                    let finalURLs = urls.isEmpty ? fallback : urls
                    if let localDir = pane.activeTab.location.localURL {
                        store.handleDrop(urls: finalURLs, ontoDestination: localDir, inPaneID: pane.id, isCopy: isCopy)
                    } else if case .remote(let profileID, let remotePath) = pane.activeTab.location {
                        store.uploadLocalFiles(finalURLs, toProfileID: profileID, remoteDir: remotePath)
                    }
                    store.draggingURLs = []
                }
                return true
            }

            Divider()
            footerBar
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(
            Rectangle()
                .strokeBorder(isActive ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.15), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.focusPane(pane.id)
        }
        .onChange(of: store.focusFilterPaneID) { _, requestedID in
            if requestedID == pane.id {
                store.focusFilterPaneID = nil
                isFilterFocused = true
            }
        }
    }

    // MARK: - Tab Bar

    private var tabBar: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(pane.tabs) { tab in
                        let isTabSelected = tab.id == pane.activeTabID
                        HStack(spacing: 5) {
                            Image(systemName: tabIcon(for: tab.location))
                                .font(.system(size: 11))
                                .foregroundStyle(isTabSelected ? Color.accentColor : .secondary)

                            if tab.isLocked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.orange)
                            }

                            Text(tab.title)
                                .font(.system(size: 12, weight: isTabSelected ? .semibold : .regular))
                                .lineLimit(1)

                            if pane.tabs.count > 1 && !tab.isLocked {
                                Button {
                                    store.closeTab(tab.id, in: pane.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            isTabSelected
                                ? Color(nsColor: .controlBackgroundColor)
                                : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(isTabSelected ? Color.secondary.opacity(0.25) : Color.clear, lineWidth: 0.5)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.selectTab(tab.id, in: pane.id)
                        }
                        .contextMenu {
                            Button(tab.isLocked ? "解锁标签页" : "锁定标签页") {
                                store.toggleTabLock(tab.id, in: pane.id)
                            }
                            Button("复制标签页") {
                                store.duplicateTab(tab.id, in: pane.id)
                            }
                            Divider()
                            Button("关闭其他未锁定标签页") {
                                store.closeOtherTabs(keeping: tab.id, in: pane.id)
                            }
                            if pane.tabs.count > 1 && !tab.isLocked {
                                Button("关闭标签页", role: .destructive) {
                                    store.closeTab(tab.id, in: pane.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }

            Button {
                store.addTab(in: pane.id)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(5)
            }
            .buttonStyle(.plain)
            .help("新建标签页 (⌘T)")
            .padding(.trailing, 4)
        }
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.75))
    }

    private func tabIcon(for location: PaneLocation) -> String {
        switch location {
        case .local: return "folder.fill"
        case .archive: return "archivebox.fill"
        case .remote: return "network"
        }
    }

    // MARK: - Navigation Bar

    private var navigationBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                Button {
                    store.goBack(in: pane.id)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!pane.activeTab.canGoBack)
                .help("后退 (⌘[)")

                Button {
                    store.goForward(in: pane.id)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!pane.activeTab.canGoForward)
                .help("前进 (⌘])")

                Button {
                    store.goUp(in: pane.id)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(pane.activeTab.parentLocation() == nil)
                .help("上级目录 (⌘↑)")
            }
            .buttonStyle(.borderless)

            BreadcrumbPathBar(store: store, pane: pane)

            // Instant filter box
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("过滤", text: Binding(
                    get: { pane.activeTab.filterText },
                    set: { store.setFilterText($0, in: pane.id) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .frame(width: 80)
                .focused($isFilterFocused)
                if !pane.activeTab.filterText.isEmpty {
                    Button {
                        store.setFilterText("", in: pane.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))

            // View mode picker
            Picker("视图", selection: Binding(
                get: { pane.activeTab.viewMode },
                set: { store.setViewMode($0, in: pane.id) }
            )) {
                ForEach(FileViewMode.allCases, id: \.self) { mode in
                    Image(systemName: mode.symbolName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 96)
            .help("切换列表 / 图标 / 分栏视图")

            // Sort menu
            Menu {
                ForEach(FileSortField.allCases, id: \.self) { field in
                    Button {
                        store.setSort(field: field, in: pane.id)
                    } label: {
                        HStack {
                            Text(field.displayName)
                            if pane.activeTab.sortConfig.field == field {
                                Image(systemName: pane.activeTab.sortConfig.direction == .ascending ? "chevron.up" : "chevron.down")
                            }
                        }
                    }
                }
                Divider()
                Toggle("文件夹优先显示", isOn: Binding(
                    get: { pane.activeTab.sortConfig.foldersFirst },
                    set: { _ in store.toggleFoldersFirst(in: pane.id) }
                ))
                Toggle("显示隐藏文件", isOn: Binding(
                    get: { pane.activeTab.showHidden },
                    set: { _ in store.toggleShowHidden(in: pane.id) }
                ))
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
            .help("排序与显示选项")

            // Actions menu
            Menu {
                Button("新建文件夹") { store.createNewFolder(in: pane.id) }
                Button("新建空白文件") { store.createNewFile(in: pane.id) }
                Divider()
                Button("计算文件夹体积") { store.calculateFolderSizes(for: pane.id) }
                Button("在终端中打开") {
                    store.focusPane(pane.id)
                    store.openActiveInTerminal()
                }
                if let localDir = pane.activeTab.location.localURL {
                    Button("添加到侧边栏收藏") {
                        store.addFavorite(url: localDir)
                    }
                }
                Divider()
                Button("刷新") { store.loadPane(pane.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
            .help("窗格更多操作")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.45))
    }

    // MARK: - Context Banners (Archive / Remote)

    @ViewBuilder
    private var contextBanner: some View {
        switch pane.activeTab.location {
        case .archive(let archiveURL, _):
            HStack(spacing: 8) {
                Image(systemName: "archivebox.fill")
                    .foregroundStyle(.orange)
                Text("正在预览压缩包：\(archiveURL.lastPathComponent)")
                    .font(.caption.weight(.medium))
                Spacer()
                if !selectedItems.isEmpty {
                    Button("提取所选") {
                        store.extractSelectedArchiveEntries(archiveURL: archiveURL, in: pane.id)
                    }
                    .controlSize(.small)
                }
                Button("全部解压到当前目录") {
                    store.extractArchiveToCurrentFolder(archiveURL)
                }
                .controlSize(.small)
                Button("退出压缩包") {
                    store.navigate(paneID: pane.id, to: .local(archiveURL.deletingLastPathComponent()))
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.1))
            Divider()

        case .remote(let profileID, _):
            let profile = store.remoteProfiles.first(where: { $0.id == profileID })
            HStack(spacing: 8) {
                Image(systemName: profile?.protocolType.symbolName ?? "network")
                    .foregroundStyle(.teal)
                Text("远程连接：\(profile?.name ?? "服务器") (\(profile?.host ?? ""))")
                    .font(.caption.weight(.medium))
                Spacer()
                Button("上传文件...") {
                    uploadViaOpenPanel(profileID: profileID)
                }
                .controlSize(.small)
                Button("断开并返回本地") {
                    store.navigate(paneID: pane.id, to: .local(FileManager.default.homeDirectoryForCurrentUser))
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.teal.opacity(0.1))
            Divider()

        case .local:
            EmptyView()
        }
    }

    private func uploadViaOpenPanel(profileID: UUID) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK,
           case .remote(_, let remotePath) = pane.activeTab.location {
            store.uploadLocalFiles(panel.urls, toProfileID: profileID, remoteDir: remotePath)
        }
    }

    // MARK: - Content Switcher

    @ViewBuilder
    private var paneContentView: some View {
        switch pane.activeTab.viewMode {
        case .list:
            FileListView(store: store, pane: pane, items: items)
        case .grid:
            FileGridView(store: store, pane: pane, items: items)
        case .column:
            if case .local = pane.activeTab.location {
                FileColumnView(store: store, pane: pane)
            } else {
                FileListView(store: store, pane: pane, items: items)
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 12) {
            Text("\(items.count) 项")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !selectedItems.isEmpty {
                let totalBytes = selectedItems.compactMap(\.size).reduce(0, +)
                Text("已选 \(selectedItems.count) 项\(totalBytes > 0 ? "（\(OpenSpaceFormatters.formatBytes(totalBytes))）" : "")")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            if let localDir = pane.activeTab.location.localURL,
               let space = store.fileService.diskSpace(for: localDir) {
                Text("可用 \(OpenSpaceFormatters.formatBytes(space.available))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
    }
}
