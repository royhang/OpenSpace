import AppKit
import OpenSpaceCore
import SwiftUI

/// Detailed sortable file list view with responsive columns, hover states, inline rename,
/// drag-and-drop, and rich context menu.
struct FileListView: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let items: [FileItem]

    @LocalState private var dropTargetedFolderID: String?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let showSize = width >= 300
            let showDate = width >= 430
            let showKind = width >= 580

            VStack(spacing: 0) {
                // Header Row
                HStack(spacing: 10) {
                    headerButton("名称", field: .name)
                        .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(1)

                    if showSize {
                        headerButton("大小", field: .size)
                            .frame(width: 76, alignment: .trailing)
                    }
                    if showDate {
                        headerButton("修改日期", field: .dateModified)
                            .frame(width: 134, alignment: .leading)
                    }
                    if showKind {
                        headerButton("种类", field: .kind)
                            .frame(width: 96, alignment: .leading)
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))

                Divider()

                if items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 32))
                            .foregroundStyle(.tertiary)
                        Text(pane.activeTab.filterText.isEmpty ? "此文件夹为空" : "没有匹配“\(pane.activeTab.filterText)”的项目")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.clearSelection(in: pane.id)
                    }
                    .contextMenu {
                        emptySpaceContextMenu
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                FileListRow(
                                    store: store,
                                    pane: pane,
                                    item: item,
                                    isSelected: (store.selectionByPane[pane.id] ?? []).contains(item.id),
                                    isEven: index % 2 == 0,
                                    isDropTargeted: dropTargetedFolderID == item.id,
                                    showSize: showSize,
                                    showDate: showDate,
                                    showKind: showKind
                                )
                                .onDrop(of: [.fileURL], isTargeted: Binding(
                                    get: { dropTargetedFolderID == item.id && item.isNavigableFolder },
                                    set: { targeted in
                                        if item.isNavigableFolder {
                                            dropTargetedFolderID = targeted ? item.id : (dropTargetedFolderID == item.id ? nil : dropTargetedFolderID)
                                        }
                                    }
                                )) { providers in
                                    guard item.isNavigableFolder, case .local = item.source else { return false }
                                    let isCopy = NSEvent.modifierFlags.contains(.option)
                                    let fallback = store.draggingURLs
                                    loadDroppedFileURLs(from: providers) { urls in
                                        let finalURLs = urls.isEmpty ? fallback : urls
                                        store.handleDrop(urls: finalURLs, ontoDestination: item.url, inPaneID: pane.id, isCopy: isCopy)
                                        store.draggingURLs = []
                                    }
                                    return true
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .contextMenu {
                        emptySpaceContextMenu
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    @ViewBuilder
    private func headerButton(_ title: String, field: FileSortField) -> some View {
        Button {
            store.setSort(field: field, in: pane.id)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if pane.activeTab.sortConfig.field == field {
                    Image(systemName: pane.activeTab.sortConfig.direction == .ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var emptySpaceContextMenu: some View {
        Button("新建文件夹") { store.createNewFolder(in: pane.id) }
        Button("新建空白文件") { store.createNewFile(in: pane.id) }
        Divider()
        Button("粘贴") {
            store.focusPane(pane.id)
            store.pasteIntoActivePane(forceMove: false)
        }
        Button("移动项目到这里") {
            store.focusPane(pane.id)
            store.pasteIntoActivePane(forceMove: true)
        }
        Divider()
        Button("在终端中打开") {
            store.focusPane(pane.id)
            store.openActiveInTerminal()
        }
        Button("刷新") { store.loadPane(pane.id) }
    }
}

private struct FileListRow: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let item: FileItem
    let isSelected: Bool
    let isEven: Bool
    let isDropTargeted: Bool
    let showSize: Bool
    let showDate: Bool
    let showKind: Bool

    @LocalState private var renameDraft: String = ""
    @LocalState private var isHovered: Bool = false
    @FocusState private var isRenameFocused: Bool

    private var isRenaming: Bool {
        store.renamingItemID == item.id
    }

    var body: some View {
        HStack(spacing: 10) {
            // Icon + Name + Tags
            HStack(spacing: 8) {
                Image(nsImage: FileIconCache.shared.icon(for: item))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)

                if isRenaming {
                    TextField("", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .focused($isRenameFocused)
                        .onSubmit {
                            store.commitInlineRename(item: item, newName: renameDraft)
                        }
                        .onExitCommand {
                            store.cancelInlineRename()
                        }
                        .onAppear {
                            renameDraft = item.name
                            isRenameFocused = true
                        }
                } else {
                    Text(item.name)
                        .font(.system(size: 13))
                        .foregroundStyle(isSelected ? .white : (item.isHidden ? .secondary : .primary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                }

                if item.isSymlink {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                }

                if !item.tagNames.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(item.tagNames.prefix(3), id: \.self) { tag in
                            Circle()
                                .fill(OpenSpaceFormatters.finderTagColor(for: tag))
                                .frame(width: 7, height: 7)
                        }
                    }
                }
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            if showSize {
                Text(displaySizeText)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                    .lineLimit(1)
                    .frame(width: 76, alignment: .trailing)
            }

            if showDate {
                Text(OpenSpaceFormatters.formatDate(item.modificationDate))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                    .lineLimit(1)
                    .frame(width: 134, alignment: .leading)
            }

            if showKind {
                Text(item.kindDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.accentColor, lineWidth: isDropTargeted ? 1.5 : 0)
        )
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .gesture(
            TapGesture(count: 2).onEnded {
                store.openItem(item, in: pane.id)
            }
        )
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                let flags = NSEvent.modifierFlags
                store.selectItem(
                    item,
                    in: pane.id,
                    extending: flags.contains(.shift),
                    toggling: flags.contains(.command)
                )
            }
        )
        .onDrag {
            let selected = store.selectedItems(for: pane.id)
            let urls: [URL]
            if selected.contains(where: { $0.id == item.id }) {
                urls = store.selectedLocalURLs(for: pane.id)
            } else {
                urls = [item.url]
            }
            store.draggingURLs = urls
            return NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            FileItemContextMenu(store: store, pane: pane, item: item)
        }
    }

    private var displaySizeText: String {
        if item.isNavigableFolder {
            if let cached = store.folderSizes[item.url.standardizedFileURL] {
                return OpenSpaceFormatters.formatBytes(cached)
            }
            return "--"
        }
        return OpenSpaceFormatters.formatBytes(item.size)
    }

    private var rowBackground: Color {
        if isSelected {
            return store.activePaneID == pane.id
                ? Color.accentColor
                : Color.secondary.opacity(0.35)
        }
        if isHovered {
            return Color.primary.opacity(0.05)
        }
        return isEven ? Color.clear : Color.primary.opacity(0.02)
    }
}

/// Reusable context menu shared across List, Grid, and Column views.
struct FileItemContextMenu: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let item: FileItem

    private func ensureSelected() {
        let current = store.selectionByPane[pane.id] ?? []
        if !current.contains(item.id) {
            store.selectItem(item, in: pane.id, extending: false, toggling: false)
        } else {
            store.focusPane(pane.id)
        }
    }

    var body: some View {
        Button("打开") {
            store.openItem(item, in: pane.id)
        }
        Button("Quick Look 预览") {
            ensureSelected()
            store.toggleQuickLook()
        }
        if item.isNavigableFolder, case .local = item.source {
            Button("在新标签页中打开") {
                store.addTab(in: pane.id, location: .local(item.url))
            }
        }
        Divider()

        if store.visiblePanes.count > 1, case .local = item.source {
            Button("复制到另一窗格") {
                ensureSelected()
                store.copyToOtherPane()
            }
            Button("移动到另一窗格") {
                ensureSelected()
                store.moveToOtherPane()
            }
            Divider()
        }

        if case .local = item.source {
            Button("加入暂存架") {
                ensureSelected()
                store.addToStash(urls: store.selectedLocalURLs(for: pane.id))
            }
            Divider()
            Button("剪切") {
                ensureSelected()
                store.cutSelected(from: pane.id)
            }
            Button("复制") {
                ensureSelected()
                store.copySelected(from: pane.id)
            }
            Button("创建副本") {
                ensureSelected()
                store.duplicateSelected()
            }
            Divider()
            Button("重命名") {
                ensureSelected()
                store.beginInlineRename()
            }
            Button("批量重命名...") {
                ensureSelected()
                store.showBatchRenameSheet = true
            }
            Divider()
            Menu("压缩") {
                Button("打包为 ZIP") {
                    ensureSelected()
                    store.compressSelected(format: .zip)
                }
                Button("打包为 TAR.GZ") {
                    ensureSelected()
                    store.compressSelected(format: .tarGz)
                }
            }
            if item.isArchive {
                Button("解压到此处") {
                    store.extractArchiveToCurrentFolder(item.url)
                }
                Button("在窗格中浏览压缩包") {
                    store.navigate(paneID: pane.id, to: .archive(archiveURL: item.url, innerPath: ""))
                }
            }
            Divider()
            Button("在 Finder 中显示") {
                ensureSelected()
                store.revealSelectedInFinder()
            }
            Button("在终端中打开") {
                if item.isNavigableFolder {
                    Task { try? await store.fileService.openInTerminal(directory: item.url, appName: store.settings.preferredTerminal) }
                } else {
                    store.openActiveInTerminal()
                }
            }
            Button("复制路径") {
                ensureSelected()
                store.copySelectedPaths()
            }
            Button("显示简介") {
                store.inspectorItem = item
            }
            Divider()
            Button("移到废纸篓", role: .destructive) {
                ensureSelected()
                store.trashSelected(in: pane.id)
            }
        } else if case .archive(let archiveURL, _) = item.source {
            Button("提取所选到当前目录") {
                ensureSelected()
                store.extractSelectedArchiveEntries(archiveURL: archiveURL, in: pane.id)
            }
        } else if case .remote = item.source {
            Button("删除远程项目", role: .destructive) {
                ensureSelected()
                store.trashSelected(in: pane.id)
            }
        }
    }
}
