import OpenSpaceCore
import SwiftUI

/// Interactive breadcrumb bar that collapses Home prefixes, auto-scrolls to the active segment,
/// and switches into an editable path field on click or ⌘L.
struct BreadcrumbPathBar: View {
    @Bindable var store: AppStore
    let pane: PaneState

    @LocalState private var isEditing = false
    @LocalState private var pathText = ""
    @LocalState private var suggestions: [String] = []
    @FocusState private var isFieldFocused: Bool

    private struct BreadcrumbSegment: Identifiable {
        let id: String
        let title: String
        let symbolName: String?
        let location: PaneLocation
    }

    var body: some View {
        Group {
            if isEditing {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("输入路径（支持 ~ 展开与 Tab 补全）...", text: $pathText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($isFieldFocused)
                        .onChange(of: pathText) { _, newValue in
                            refreshSuggestions(for: newValue)
                        }
                        .onKeyPress(.tab) {
                            if let completed = store.pathCompletionService.longestCommonCompletion(
                                for: pathText,
                                includeHidden: pane.activeTab.showHidden
                            ) {
                                pathText = completed
                                refreshSuggestions(for: completed)
                            }
                            return .handled
                        }
                        .onSubmit {
                            commitPathEdit()
                        }
                        .onExitCommand {
                            isEditing = false
                            suggestions = []
                        }
                    Button {
                        isEditing = false
                        suggestions = []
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
                .popover(isPresented: Binding(
                    get: { isEditing && !suggestions.isEmpty },
                    set: { if !$0 { suggestions = [] } }
                ), arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                pathText = suggestion
                                commitPathEdit()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: suggestion.hasSuffix("/") ? "folder.fill" : "doc")
                                        .font(.caption)
                                        .foregroundStyle(suggestion.hasSuffix("/") ? Color.accentColor : .secondary)
                                    Text(suggestion)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.head)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                    .frame(minWidth: 320, maxWidth: 480)
                }
            } else {
                ScrollViewReader { proxy in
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
                                    HStack(spacing: 4) {
                                        if let symbol = seg.symbolName {
                                            Image(systemName: symbol)
                                                .font(.system(size: 11))
                                                .foregroundStyle(index == segments.count - 1 ? Color.accentColor : .secondary)
                                        }
                                        Text(seg.title)
                                            .font(.system(size: 12, weight: index == segments.count - 1 ? .medium : .regular))
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: false)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        index == segments.count - 1
                                            ? Color.accentColor.opacity(0.14)
                                            : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 4)
                                    )
                                }
                                .buttonStyle(.plain)
                                .id(seg.id)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    .onAppear {
                        if let lastID = segments.last?.id {
                            proxy.scrollTo(lastID, anchor: .trailing)
                        }
                    }
                    .onChange(of: pane.activeTab.location) { _, _ in
                        if let lastID = segments.last?.id {
                            proxy.scrollTo(lastID, anchor: .trailing)
                        }
                    }
                }
                .frame(minWidth: 100, maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .layoutPriority(1)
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
        refreshSuggestions(for: pathText)
        Task { @MainActor in
            isFieldFocused = true
        }
    }

    private func refreshSuggestions(for text: String) {
        suggestions = store.pathCompletionService.completions(
            for: text,
            includeHidden: pane.activeTab.showHidden,
            limit: 10
        )
    }

    private func commitPathEdit() {
        let entered = pathText
        isEditing = false
        suggestions = []
        store.navigateToPathString(entered, in: pane.id)
    }

    private var segments: [BreadcrumbSegment] {
        switch pane.activeTab.location {
        case .local(let url):
            let stdPath = url.standardizedFileURL.path
            let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
            let homePath = homeURL.path

            if stdPath == homePath || stdPath.hasPrefix(homePath + "/") {
                var built: [BreadcrumbSegment] = [
                    BreadcrumbSegment(
                        id: homePath,
                        title: homeURL.lastPathComponent,
                        symbolName: "house.fill",
                        location: .local(homeURL)
                    )
                ]
                if stdPath.count > homePath.count {
                    let suffix = String(stdPath.dropFirst(homePath.count + 1))
                    var running = homePath
                    for part in suffix.split(separator: "/") {
                        running += "/\(part)"
                        built.append(
                            BreadcrumbSegment(
                                id: running,
                                title: String(part),
                                symbolName: nil,
                                location: .local(URL(fileURLWithPath: running))
                            )
                        )
                    }
                }
                return built
            }

            let parts = url.standardizedFileURL.pathComponents
            var built: [BreadcrumbSegment] = []
            var running = ""
            for part in parts {
                if part == "/" {
                    running = "/"
                    built.append(BreadcrumbSegment(id: "/", title: "Macintosh HD", symbolName: "internaldrive.fill", location: .local(URL(fileURLWithPath: "/"))))
                } else {
                    running = running == "/" ? "/\(part)" : "\(running)/\(part)"
                    built.append(BreadcrumbSegment(id: running, title: part, symbolName: nil, location: .local(URL(fileURLWithPath: running))))
                }
            }
            return built

        case .archive(let archiveURL, let innerPath):
            var built: [BreadcrumbSegment] = [
                BreadcrumbSegment(
                    id: archiveURL.deletingLastPathComponent().path,
                    title: archiveURL.deletingLastPathComponent().lastPathComponent,
                    symbolName: "folder",
                    location: .local(archiveURL.deletingLastPathComponent())
                ),
                BreadcrumbSegment(
                    id: archiveURL.path,
                    title: archiveURL.lastPathComponent,
                    symbolName: "archivebox.fill",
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
                            symbolName: nil,
                            location: .archive(archiveURL: archiveURL, innerPath: accum)
                        )
                    )
                }
            }
            return built

        case .remote(let profileID, let path):
            let profileName = store.remoteProfiles.first(where: { $0.id == profileID })?.name ?? "远程"
            var built: [BreadcrumbSegment] = [
                BreadcrumbSegment(id: "remote-root", title: profileName, symbolName: "network", location: .remote(profileID: profileID, path: "/"))
            ]
            let parts = path.split(separator: "/").map(String.init)
            var running = ""
            for part in parts {
                running += "/\(part)"
                built.append(BreadcrumbSegment(id: "remote-\(running)", title: part, symbolName: nil, location: .remote(profileID: profileID, path: running)))
            }
            return built
        }
    }
}
