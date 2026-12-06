import AppKit
import OpenSpaceCore
import SwiftUI

/// Advanced recursive & Spotlight search modal.
struct SearchOverlayView: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum ModifiedWindow: String, CaseIterable {
        case any = "不限时间"
        case day = "24 小时内"
        case week = "7 天内"
        case month = "30 天内"

        var cutoffDate: Date? {
            let now = Date()
            switch self {
            case .any: return nil
            case .day: return now.addingTimeInterval(-86400)
            case .week: return now.addingTimeInterval(-86400 * 7)
            case .month: return now.addingTimeInterval(-86400 * 30)
            }
        }
    }

    @LocalState private var searchRoot: URL = FileManager.default.homeDirectoryForCurrentUser
    @LocalState private var keyword: String = ""
    @LocalState private var extensionsText: String = ""
    @LocalState private var minSizeKB: String = ""
    @LocalState private var maxSizeKB: String = ""
    @LocalState private var modifiedWindow: ModifiedWindow = .any
    @LocalState private var isRegex: Bool = false
    @LocalState private var caseSensitive: Bool = false
    @LocalState private var includeHidden: Bool = false
    @LocalState private var useSpotlight: Bool = false

    @LocalState private var results: [FileItem] = []
    @LocalState private var isSearching = false
    @LocalState private var searchTask: Task<Void, Never>?
    @LocalState private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Text("高级递归搜索")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Text("目录：\(searchRoot.path)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Button("更改目录...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.directoryURL = searchRoot
                        if panel.runModal() == .OK, let url = panel.url {
                            searchRoot = url
                        }
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    TextField("输入文件名关键词或正则表达式...", text: $keyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { runSearch() }

                    Button(isSearching ? "停止" : "搜索") {
                        if isSearching {
                            searchTask?.cancel()
                            isSearching = false
                        } else {
                            runSearch()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }

                HStack(spacing: 10) {
                    TextField("扩展名 (如 swift, pdf)", text: $extensionsText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                    TextField("最小 KB", text: $minSizeKB)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    TextField("最大 KB", text: $maxSizeKB)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    Picker("修改时间", selection: $modifiedWindow) {
                        ForEach(ModifiedWindow.allCases, id: \.self) { w in
                            Text(w.rawValue).tag(w)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 115)
                }

                HStack(spacing: 14) {
                    Toggle("正则表达式", isOn: $isRegex)
                    Toggle("区分大小写", isOn: $caseSensitive)
                    Toggle("包含隐藏文件", isOn: $includeHidden)
                    Toggle("优先使用 Spotlight (mdfind)", isOn: $useSpotlight)
                    Spacer()
                    Text("找到 \(results.count) 项")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .padding()

            Divider()

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(8)
            }

            List(results) { item in
                HStack(spacing: 10) {
                    Image(nsImage: FileIconCache.shared.icon(for: item))
                        .resizable()
                        .frame(width: 18, height: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                        Text(item.url.deletingLastPathComponent().path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }

                    Spacer()

                    Text(OpenSpaceFormatters.formatBytes(item.size))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(OpenSpaceFormatters.formatDate(item.modificationDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 120, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    jumpToItem(item)
                }
                .contextMenu {
                    Button("在活动窗格中定位") {
                        jumpToItem(item)
                    }
                    Button("打开项目") {
                        NSWorkspace.shared.open(item.url)
                    }
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                }
            }
            .listStyle(.plain)

            Divider()

            HStack {
                Text("提示：双击搜索结果可直接在当前窗格定位并选中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 780, height: 540)
        .onAppear {
            if let local = store.activeLocalDirectory {
                searchRoot = local
            }
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    private func runSearch() {
        searchTask?.cancel()
        errorMessage = nil
        results = []
        isSearching = true

        let extensions = extensionsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let minBytes = Int64(minSizeKB).map { $0 * 1024 }
        let maxBytes = Int64(maxSizeKB).map { $0 * 1024 }

        let query = SearchQuery(
            text: keyword,
            isRegex: isRegex,
            caseSensitive: caseSensitive,
            extensions: extensions,
            minSizeBytes: minBytes,
            maxSizeBytes: maxBytes,
            modifiedAfter: modifiedWindow.cutoffDate,
            includeHidden: includeHidden,
            useSpotlight: useSpotlight
        )
        let root = searchRoot
        let svc = store.searchService

        searchTask = Task {
            do {
                for try await batch in svc.recursiveSearchStream(in: root, query: query, batchSize: 25) {
                    guard !Task.isCancelled else { return }
                    results.append(contentsOf: batch)
                }
                guard !Task.isCancelled else { return }
                isSearching = false
            } catch is CancellationError {
                isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                isSearching = false
            }
        }
    }

    private func jumpToItem(_ item: FileItem) {
        let parent = item.url.deletingLastPathComponent()
        store.navigate(paneID: store.activePaneID, to: .local(parent))
        store.selectionByPane[store.activePaneID] = [item.id]
        dismiss()
    }
}
