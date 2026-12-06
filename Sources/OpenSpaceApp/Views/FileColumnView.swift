import AppKit
import OpenSpaceCore
import SwiftUI

/// macOS Finder-style Miller Columns view with ancestor columns and a right-side preview inspector column.
struct FileColumnView: View {
    @Bindable var store: AppStore
    let pane: PaneState

    @LocalState private var columnCache: [URL: [FileItem]] = [:]

    private var currentURL: URL {
        pane.activeTab.location.localURL ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private var columnDirectories: [URL] {
        var dirs: [URL] = []
        var cursor = currentURL.standardizedFileURL
        for _ in 0..<4 {
            dirs.append(cursor)
            if cursor.path == "/" { break }
            cursor = cursor.deletingLastPathComponent()
        }
        return dirs.reversed()
    }

    private var selectedFileForPreview: FileItem? {
        store.selectedItems(for: pane.id).first
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 0) {
                    ForEach(Array(columnDirectories.enumerated()), id: \.element) { index, dirURL in
                        let isLast = index == columnDirectories.count - 1
                        let nextDir = isLast ? nil : columnDirectories[index + 1]
                        let columnItems = isLast ? store.filteredItems(for: pane.id) : (columnCache[dirURL] ?? [])

                        columnList(
                            directory: dirURL,
                            items: columnItems,
                            highlightedChildURL: nextDir,
                            isLeafColumn: isLast
                        )
                        .frame(width: 220)
                        .id(dirURL.path)
                        Divider()
                    }

                    // Preview column when a non-folder or single item is selected
                    if let previewItem = selectedFileForPreview {
                        columnPreviewCard(item: previewItem)
                            .frame(width: 240)
                            .id("__preview__")
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .onChange(of: currentURL.path) { _, newPath in
                withAnimation(.easeOut(duration: 0.16)) {
                    scrollProxy.scrollTo(selectedFileForPreview != nil ? "__preview__" : newPath, anchor: .trailing)
                }
            }
            .onChange(of: selectedFileForPreview?.id) { _, newID in
                let target = newID != nil ? "__preview__" : currentURL.path
                withAnimation(.easeOut(duration: 0.16)) {
                    scrollProxy.scrollTo(target, anchor: .trailing)
                }
            }
        }
        .task(id: currentURL.path) {
            await loadAncestorColumns()
        }
    }

    @ViewBuilder
    private func columnList(
        directory: URL,
        items: [FileItem],
        highlightedChildURL: URL?,
        isLeafColumn: Bool
    ) -> some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(items) { item in
                    let isSelectedInLeaf = isLeafColumn && (store.selectionByPane[pane.id] ?? []).contains(item.id)
                    let isAncestorHighlight = !isLeafColumn && highlightedChildURL?.standardizedFileURL == item.url.standardizedFileURL
                    let active = isSelectedInLeaf || isAncestorHighlight

                    HStack(spacing: 6) {
                        Image(nsImage: FileIconCache.shared.icon(for: item))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(item.name)
                            .font(.system(size: 12.5))
                            .foregroundStyle(active ? .white : .primary)
                            .lineLimit(1)
                        Spacer()
                        if item.isNavigableFolder || item.isArchive {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(active ? .white.opacity(0.85) : .secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        active
                            ? (isLeafColumn ? Color.accentColor : Color.secondary.opacity(0.45))
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        store.openItem(item, in: pane.id)
                    }
                    .onTapGesture(count: 1) {
                        if item.isNavigableFolder {
                            store.navigate(paneID: pane.id, to: .local(item.url))
                        } else {
                            store.selectItem(item, in: pane.id, extending: false, toggling: false)
                        }
                    }
                    .contextMenu {
                        FileItemContextMenu(store: store, pane: pane, item: item)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func columnPreviewCard(item: FileItem) -> some View {
        ColumnPreviewPanel(store: store, item: item)
    }

    private func loadAncestorColumns() async {
        let dirs = columnDirectories.dropLast()
        let showHidden = pane.activeTab.showHidden
        let sort = pane.activeTab.sortConfig
        let fileSvc = store.fileService

        var loaded: [URL: [FileItem]] = [:]
        for dir in dirs {
            if let existing = columnCache[dir] {
                loaded[dir] = existing
            } else if let entries = try? await Task.detached(priority: .userInitiated, operation: {
                try fileSvc.listDirectory(at: dir, showHidden: showHidden, sort: sort)
            }).value {
                loaded[dir] = entries
            }
        }
        columnCache = loaded
    }
}

private struct ColumnPreviewPanel: View {
    @Bindable var store: AppStore
    let item: FileItem
    @LocalState private var thumb: NSImage?

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: thumb ?? FileIconCache.shared.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 112, height: 112)
                .padding(.top, 18)

            Text(item.name)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 12)

            Divider().padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 6) {
                infoRow("种类", item.kindDescription)
                infoRow("大小", OpenSpaceFormatters.formatBytes(item.size))
                infoRow("修改", OpenSpaceFormatters.formatDate(item.modificationDate))
                infoRow("创建", OpenSpaceFormatters.formatDate(item.creationDate))
            }
            .font(.caption)
            .padding(.horizontal, 14)

            Button("Quick Look 预览") {
                store.toggleQuickLook()
            }
            .controlSize(.small)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
        .task(id: item.id) {
            thumb = await FileIconCache.shared.thumbnail(for: item, size: 160)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
            Text(value)
                .lineLimit(1)
            Spacer()
        }
    }
}
