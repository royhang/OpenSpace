import AppKit
import OpenSpaceCore
import SwiftUI

/// Spotlight-like Quick Jump Palette (⌘P) aggregating subfolders, favorites,
/// recent directories, workspaces, volumes, and remotes.
struct QuickJumpSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @LocalState private var query: String = ""
    @LocalState private var highlightedIndex: Int = 0
    @FocusState private var isQueryFocused: Bool

    enum JumpCategory: String {
        case subfolder = "当前子目录"
        case favorite = "收藏"
        case recent = "最近"
        case workspace = "工作区"
        case volume = "卷宗"
        case remote = "远程"
    }

    enum JumpTarget {
        case location(PaneLocation)
        case workspace(WorkspaceConfig)
        case remote(RemoteConnectionProfile)
    }

    struct JumpEntry: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbolName: String
        let category: JumpCategory
        let target: JumpTarget
    }

    private var allEntries: [JumpEntry] {
        var entries: [JumpEntry] = []
        var seenLocalPaths = Set<String>()

        // 1. Subfolders of current pane
        for item in store.filteredItems(for: store.activePaneID) where item.isNavigableFolder {
            let stdPath = item.url.standardizedFileURL.path
            if seenLocalPaths.insert(stdPath).inserted {
                entries.append(
                    JumpEntry(
                        id: "sub:\(stdPath)",
                        title: item.name,
                        subtitle: stdPath,
                        symbolName: "folder.fill",
                        category: .subfolder,
                        target: .location(.local(item.url))
                    )
                )
            }
        }

        // 2. Favorites
        for fav in store.favorites {
            let stdPath = fav.url.standardizedFileURL.path
            seenLocalPaths.insert(stdPath)
            entries.append(
                JumpEntry(
                    id: "fav:\(fav.id.uuidString)",
                    title: fav.name,
                    subtitle: stdPath,
                    symbolName: fav.symbolName,
                    category: .favorite,
                    target: .location(.local(fav.url))
                )
            )
        }

        // 3. Recent directories
        for url in store.recentDirectories {
            let stdPath = url.standardizedFileURL.path
            if seenLocalPaths.insert(stdPath).inserted {
                entries.append(
                    JumpEntry(
                        id: "recent:\(stdPath)",
                        title: url.lastPathComponent.isEmpty ? stdPath : url.lastPathComponent,
                        subtitle: stdPath,
                        symbolName: "clock",
                        category: .recent,
                        target: .location(.local(url))
                    )
                )
            }
        }

        // 4. Mounted volumes
        for vol in store.mountedVolumes {
            let stdPath = vol.url.standardizedFileURL.path
            if seenLocalPaths.insert(stdPath).inserted {
                entries.append(
                    JumpEntry(
                        id: "vol:\(stdPath)",
                        title: vol.name,
                        subtitle: stdPath,
                        symbolName: vol.isNetwork ? "externaldrive.connected.to.line.below" : "internaldrive.fill",
                        category: .volume,
                        target: .location(.local(vol.url))
                    )
                )
            }
        }

        // 5. Workspaces
        for ws in store.workspaces {
            entries.append(
                JumpEntry(
                    id: "ws:\(ws.id.uuidString)",
                    title: ws.name,
                    subtitle: ws.layoutMode.displayName,
                    symbolName: ws.layoutMode.symbolName,
                    category: .workspace,
                    target: .workspace(ws)
                )
            )
        }

        // 6. Remotes
        for remote in store.remoteProfiles {
            entries.append(
                JumpEntry(
                    id: "rem:\(remote.id.uuidString)",
                    title: remote.name,
                    subtitle: "\(remote.protocolType.rawValue.uppercased()) · \(remote.host)",
                    symbolName: remote.protocolType.symbolName,
                    category: .remote,
                    target: .remote(remote)
                )
            )
        }

        return entries
    }

    private var filteredEntries: [JumpEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(allEntries.prefix(30)) }
        let lowered = trimmed.lowercased()
        return allEntries.filter { entry in
            entry.title.lowercased().contains(lowered)
                || entry.subtitle.lowercased().contains(lowered)
                || entry.category.rawValue.contains(lowered)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "bolt.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                TextField("快速跳转到目录、收藏、最近访问、工作区或远程连接...", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($isQueryFocused)
                    .onChange(of: query) { _, _ in
                        highlightedIndex = 0
                    }
                    .onKeyPress(.upArrow) {
                        if !filteredEntries.isEmpty {
                            highlightedIndex = max(0, highlightedIndex - 1)
                        }
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        if !filteredEntries.isEmpty {
                            highlightedIndex = min(filteredEntries.count - 1, highlightedIndex + 1)
                        }
                        return .handled
                    }
                    .onSubmit {
                        activateHighlighted(openInNewTab: NSEvent.modifierFlags.contains(.command))
                    }
                Button {
                    dismiss()
                } label: {
                    Text("ESC")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            if filteredEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("没有匹配“\(query)”的目标")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { index, entry in
                                let isSelected = index == highlightedIndex
                                HStack(spacing: 10) {
                                    Image(systemName: entry.symbolName)
                                        .foregroundStyle(isSelected ? .white : Color.accentColor)
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(isSelected ? .white : .primary)
                                            .lineLimit(1)
                                        Text(entry.subtitle)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                                            .lineLimit(1)
                                            .truncationMode(.head)
                                    }

                                    Spacer()

                                    Text(entry.category.rawValue)
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(isSelected ? .white : .secondary)
                                        .background(
                                            isSelected ? Color.white.opacity(0.2) : Color(nsColor: .controlBackgroundColor),
                                            in: Capsule()
                                        )
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? Color.accentColor : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .padding(.horizontal, 8)
                                .contentShape(Rectangle())
                                .id(entry.id)
                                .onTapGesture {
                                    activate(entry, openInNewTab: NSEvent.modifierFlags.contains(.command))
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .onChange(of: highlightedIndex) { _, idx in
                        if filteredEntries.indices.contains(idx) {
                            proxy.scrollTo(filteredEntries[idx].id, anchor: .center)
                        }
                    }
                }
            }

            Divider()

            HStack {
                Text("↑↓ 选择 · Return 在当前标签打开 · ⌘Return 在新标签打开")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 580, height: 410)
        .onAppear {
            isQueryFocused = true
        }
    }

    private func activateHighlighted(openInNewTab: Bool) {
        guard filteredEntries.indices.contains(highlightedIndex) else { return }
        activate(filteredEntries[highlightedIndex], openInNewTab: openInNewTab)
    }

    private func activate(_ entry: JumpEntry, openInNewTab: Bool) {
        switch entry.target {
        case .location(let location):
            if openInNewTab {
                store.addTab(in: store.activePaneID, location: location)
            } else {
                store.navigate(paneID: store.activePaneID, to: location)
            }
        case .workspace(let ws):
            store.loadWorkspace(ws)
        case .remote(let profile):
            store.connectRemoteProfile(profile, in: store.activePaneID)
        }
        dismiss()
    }
}
