import AppKit
import OpenSpaceCore
import SwiftUI
import UniformTypeIdentifiers

/// Left navigation sidebar with Favorites, Workspaces, Volumes, Remotes, and Finder Tags.
struct SidebarView: View {
    @Bindable var store: AppStore
    @LocalState private var isDropTargetForFavorite = false

    var body: some View {
        List {
            Section("收藏") {
                ForEach(store.favorites) { fav in
                    Button {
                        store.navigate(to: .local(fav.url))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: fav.symbolName)
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 16)
                            Text(fav.name)
                                .lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                    .background(isActiveLocalURL(fav.url) ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contextMenu {
                        Button("在新标签页打开") {
                            store.addTab(location: .local(fav.url))
                        }
                        Button("从收藏移除", role: .destructive) {
                            store.removeFavorite(fav.id)
                        }
                    }
                }
                if isDropTargetForFavorite {
                    Label("松开以添加到收藏", systemImage: "star.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargetForFavorite) { providers in
                loadDroppedFileURLs(from: providers) { urls in
                    for url in urls {
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                            store.addFavorite(url: url)
                        }
                    }
                }
                return true
            }

            Section {
                if store.workspaces.isEmpty {
                    Button {
                        store.showWorkspaceSheet = true
                    } label: {
                        Label("保存当前布局...", systemImage: "plus.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(store.workspaces) { ws in
                        Button {
                            store.loadWorkspace(ws)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: ws.layoutMode.symbolName)
                                    .foregroundStyle(.purple)
                                    .frame(width: 16)
                                Text(ws.name)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(ws.layoutMode.visiblePaneCount)P")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("载入工作区") { store.loadWorkspace(ws) }
                            Button("删除", role: .destructive) { store.deleteWorkspace(ws.id) }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("工作区")
                    Spacer()
                    Button {
                        store.showWorkspaceSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            Section("磁盘与卷宗") {
                ForEach(store.mountedVolumes) { vol in
                    Button {
                        store.navigate(to: .local(vol.url))
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Image(systemName: vol.isNetwork ? "externaldrive.connected.to.line.below" : (vol.isRemovable ? "externaldrive.fill" : "internaldrive.fill"))
                                    .foregroundStyle(vol.isNetwork ? .blue : .secondary)
                                    .frame(width: 16)
                                Text(vol.name)
                                    .lineLimit(1)
                                Spacer()
                                if vol.isEjectable || vol.isNetwork {
                                    Button {
                                        store.ejectVolume(vol)
                                    } label: {
                                        Image(systemName: "eject.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("推出卷宗")
                                }
                            }
                            if let fraction = vol.usedFraction,
                               let avail = vol.availableCapacity,
                               let total = vol.totalCapacity {
                                if avail == 0 && total > 0 {
                                    Text("只读卷宗 · \(OpenSpaceFormatters.formatBytes(total))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                } else {
                                    ProgressView(value: fraction)
                                        .tint(fraction > 0.88 ? .orange : .accentColor)
                                        .controlSize(.mini)
                                    Text("可用 \(OpenSpaceFormatters.formatBytes(avail))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                }
            }

            Section {
                if store.remoteProfiles.isEmpty {
                    Button {
                        store.showRemoteManagerSheet = true
                    } label: {
                        Label("添加 SFTP / SMB / WebDAV...", systemImage: "plus.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(store.remoteProfiles) { profile in
                        Button {
                            store.connectRemoteProfile(profile)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: profile.protocolType.symbolName)
                                    .foregroundStyle(.teal)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(profile.name)
                                        .lineLimit(1)
                                    Text(profile.host)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("远程连接")
                    Spacer()
                    Button {
                        store.showRemoteManagerSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            Section("Finder 标签") {
                ForEach(OpenSpaceFormatters.standardFinderTags, id: \.name) { tag in
                    Button {
                        store.setFilterText(tag.name, in: store.activePaneID)
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(tag.color)
                                .frame(width: 10, height: 10)
                            Text(tag.name)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func isActiveLocalURL(_ url: URL) -> Bool {
        store.activeLocalDirectory?.standardizedFileURL == url.standardizedFileURL
    }
}

private final class URLDropCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

/// Shared helper to decode NSURL drops from NSItemProvider arrays on MainActor.
func loadDroppedFileURLs(
    from providers: [NSItemProvider],
    completion: @escaping @MainActor ([URL]) -> Void
) {
    let collector = URLDropCollector()
    let group = DispatchGroup()

    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            defer { group.leave() }
            if let data = item as? Data,
               let url = URL(dataRepresentation: data, relativeTo: nil) {
                collector.append(url)
            } else if let url = item as? URL {
                collector.append(url)
            }
        }
    }

    group.notify(queue: .main) {
        MainActor.assumeIsolated {
            completion(collector.snapshot())
        }
    }
}
