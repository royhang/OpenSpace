import OpenSpaceCore
import SwiftUI

/// Interactive breadcrumb bar that switches into an editable path field on click or ⌘L.
struct BreadcrumbPathBar: View {
    @Bindable var store: AppStore
    let pane: PaneState

    @LocalState private var isEditing = false
    @LocalState private var pathText = ""
    @FocusState private var isFieldFocused: Bool

    private struct BreadcrumbSegment: Identifiable {
        let id: String
        let title: String
        let location: PaneLocation
    }

    var body: some View {
        Group {
            if isEditing {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("输入路径（支持 ~ 展开）...", text: $pathText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($isFieldFocused)
                        .onSubmit {
                            commitPathEdit()
                        }
                        .onExitCommand {
                            isEditing = false
                        }
                    Button {
                        isEditing = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Array(segments.enumerated()), id: \.element.id) { index, seg in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            Button {
                                store.navigate(paneID: pane.id, to: seg.location)
                            } label: {
                                Text(seg.title)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(
                                        index == segments.count - 1
                                            ? Color.accentColor.opacity(0.12)
                                            : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 4)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
                .contentShape(Rectangle())
                .onTapGesture {
                    startPathEdit()
                }
            }
        }
        .onChange(of: store.editingPathPaneID) { _, requestedPaneID in
            if requestedPaneID == pane.id {
                store.editingPathPaneID = nil
                startPathEdit()
            }
        }
    }

    private func startPathEdit() {
        pathText = pane.activeTab.location.pathDescription
        isEditing = true
        Task { @MainActor in
            isFieldFocused = true
        }
    }

    private func commitPathEdit() {
        let entered = pathText
        isEditing = false
        store.navigateToPathString(entered, in: pane.id)
    }

    private var segments: [BreadcrumbSegment] {
        switch pane.activeTab.location {
        case .local(let url):
            let std = url.standardizedFileURL
            let parts = std.pathComponents
            var built: [BreadcrumbSegment] = []
            var running = ""
            for part in parts {
                if part == "/" {
                    running = "/"
                    built.append(BreadcrumbSegment(id: "/", title: "Macintosh HD", location: .local(URL(fileURLWithPath: "/"))))
                } else {
                    running = running == "/" ? "/\(part)" : "\(running)/\(part)"
                    built.append(BreadcrumbSegment(id: running, title: part, location: .local(URL(fileURLWithPath: running))))
                }
            }
            return built

        case .archive(let archiveURL, let innerPath):
            var built: [BreadcrumbSegment] = [
                BreadcrumbSegment(
                    id: archiveURL.deletingLastPathComponent().path,
                    title: archiveURL.deletingLastPathComponent().lastPathComponent,
                    location: .local(archiveURL.deletingLastPathComponent())
                ),
                BreadcrumbSegment(
                    id: archiveURL.path,
                    title: "📦 \(archiveURL.lastPathComponent)",
                    location: .archive(archiveURL: archiveURL, innerPath: "")
                )
            ]
            let clean = ArchiveEntry.normalizePath(innerPath)
            if !clean.isEmpty {
                var accum = ""
                for part in clean.split(separator: "/") {
                    accum = accum.isEmpty ? String(part) : "\(accum)/\(part)"
                    built.append(
                        BreadcrumbSegment(
                            id: "\(archiveURL.path)#/\(accum)",
                            title: String(part),
                            location: .archive(archiveURL: archiveURL, innerPath: accum)
                        )
                    )
                }
            }
            return built

        case .remote(let profileID, let path):
            let profileName = store.remoteProfiles.first(where: { $0.id == profileID })?.name ?? "远程"
            var built: [BreadcrumbSegment] = [
                BreadcrumbSegment(id: "remote-root", title: "🌐 \(profileName)", location: .remote(profileID: profileID, path: "/"))
            ]
            let parts = path.split(separator: "/").map(String.init)
            var running = ""
            for part in parts {
                running += "/\(part)"
                built.append(BreadcrumbSegment(id: "remote-\(running)", title: part, location: .remote(profileID: profileID, path: running)))
            }
            return built
        }
    }
}
