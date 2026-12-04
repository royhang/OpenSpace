import AppKit
import OpenSpaceCore
import SwiftUI

/// Adaptive icon grid view with async Quick Look thumbnails and adjustable icon size.
struct FileGridView: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let items: [FileItem]

    @LocalState private var dropTargetedFolderID: String?

    private var iconSize: CGFloat {
        CGFloat(store.settings.gridIconSize)
    }

    var body: some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 32))
                        .foregroundStyle(.tertiary)
                    Text("此文件夹为空")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    let columns = [GridItem(.adaptive(minimum: iconSize + 38, maximum: iconSize + 56), spacing: 12)]
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(items) { item in
                            FileGridCell(
                                store: store,
                                pane: pane,
                                item: item,
                                iconSize: iconSize,
                                isSelected: (store.selectionByPane[pane.id] ?? []).contains(item.id),
                                isDropTargeted: dropTargetedFolderID == item.id
                            )
                            .onDrop(of: [.fileURL], isTargeted: Binding(
                                get: { dropTargetedFolderID == item.id && item.isNavigableFolder },
                                set: { targeted in
                                    if item.isNavigableFolder {
                                        dropTargetedFolderID = targeted ? item.id : nil
                                    }
                                }
                            )) { providers in
                                guard item.isNavigableFolder, case .local = item.source else { return false }
                                let isCopy = NSEvent.modifierFlags.contains(.option)
                                let fallback = store.draggingURLs
                                loadDroppedFileURLs(from: providers) { urls in
                                    store.handleDrop(urls: urls.isEmpty ? fallback : urls, ontoDestination: item.url, inPaneID: pane.id, isCopy: isCopy)
                                    store.draggingURLs = []
                                }
                                return true
                            }
                        }
                    }
                    .padding(14)
                }
                .onTapGesture {
                    store.clearSelection(in: pane.id)
                }
            }

            Divider()
            HStack {
                Spacer()
                Image(systemName: "photo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { store.settings.gridIconSize },
                        set: { newValue in
                            var updated = store.settings
                            updated.gridIconSize = newValue
                            store.updateSettings(updated)
                        }
                    ),
                    in: 48...128,
                    step: 8
                )
                .frame(width: 110)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
        }
    }
}

private struct FileGridCell: View {
    @Bindable var store: AppStore
    let pane: PaneState
    let item: FileItem
    let iconSize: CGFloat
    let isSelected: Bool
    let isDropTargeted: Bool

    @LocalState private var thumbnail: NSImage?
    @LocalState private var isHovered = false
    @LocalState private var renameDraft = ""
    @FocusState private var isRenameFocused: Bool

    private var isRenaming: Bool {
        store.renamingItemID == item.id
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: thumbnail ?? FileIconCache.shared.icon(for: item))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: iconSize, height: iconSize)
                .padding(6)
                .background(
                    isSelected
                        ? Color.accentColor.opacity(0.22)
                        : (isHovered ? Color.primary.opacity(0.06) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2)
                )

            if isRenaming {
                TextField("", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .multilineTextAlignment(.center)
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
                    .font(.system(size: 11.5))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .foregroundStyle(isSelected ? .white : .primary)
                    .background(
                        isSelected
                            ? (store.activePaneID == pane.id ? Color.accentColor : Color.secondary)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4)
                    )
            }
        }
        .frame(width: iconSize + 36)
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
                store.selectItem(item, in: pane.id, extending: flags.contains(.shift), toggling: flags.contains(.command))
            }
        )
        .onDrag {
            let selected = store.selectedItems(for: pane.id)
            store.draggingURLs = selected.contains(where: { $0.id == item.id })
                ? store.selectedLocalURLs(for: pane.id)
                : [item.url]
            return NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            FileItemContextMenu(store: store, pane: pane, item: item)
        }
        .task(id: "\(item.id)_\(Int(iconSize))") {
            thumbnail = await FileIconCache.shared.thumbnail(for: item, size: iconSize * 1.5)
        }
    }
}
