import AppKit
import OpenSpaceCore
import SwiftUI

/// Dual-pane directory comparison & synchronization modal.
struct FolderSyncSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum DiffFilter: String, CaseIterable {
        case all = "全部"
        case onlyLeft = "仅左侧"
        case onlyRight = "仅右侧"
        case changed = "有差异"
        case identical = "相同"
    }

    @LocalState private var leftDir: URL = FileManager.default.homeDirectoryForCurrentUser
    @LocalState private var rightDir: URL = FileManager.default.homeDirectoryForCurrentUser
    @LocalState private var comparisonMode: SyncComparisonMode = .dateAndSize
    @LocalState private var preset: SyncPresetDirection = .leftToRightIncremental
    @LocalState private var moveDeletedToTrash: Bool = true
    @LocalState private var includeHidden: Bool = false
    @LocalState private var diffFilter: DiffFilter = .all

    @LocalState private var diffItems: [SyncDiffItem] = []
    @LocalState private var isScanning = false
    @LocalState private var isSyncing = false
    @LocalState private var syncProgress: Double = 0
    @LocalState private var statusText = "请选择左右目录并点击“对比”"

    private var filteredItems: [SyncDiffItem] {
        switch diffFilter {
        case .all:
            return diffItems
        case .onlyLeft:
            return diffItems.filter { $0.status == .onlyLeft }
        case .onlyRight:
            return diffItems.filter { $0.status == .onlyRight }
        case .changed:
            return diffItems.filter { $0.status != .identical }
        case .identical:
            return diffItems.filter { $0.status == .identical }
        }
    }

    private var actionableCount: Int {
        diffItems.filter { $0.action != .skip }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 10) {
                HStack {
                    Text("双窗格文件夹对比与同步")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Picker("对比方式", selection: $comparisonMode) {
                        ForEach(SyncComparisonMode.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    .frame(width: 210)

                    Picker("同步策略", selection: $preset) {
                        ForEach(SyncPresetDirection.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .frame(width: 240)
                    .onChange(of: preset) { _, newPreset in
                        diffItems = store.folderSyncService.applyDefaultActions(to: diffItems, preset: newPreset)
                    }
                }

                HStack(spacing: 8) {
                    directoryPickerField(title: "左侧目录", url: $leftDir)
                    Button {
                        let tmp = leftDir
                        leftDir = rightDir
                        rightDir = tmp
                        runComparison()
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                    }
                    .help("交换左右目录")
                    directoryPickerField(title: "右侧目录", url: $rightDir)

                    Button("对比") {
                        runComparison()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isScanning || isSyncing)
                }

                HStack {
                    Picker("筛选", selection: $diffFilter) {
                        ForEach(DiffFilter.allCases, id: \.self) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 340)

                    Toggle("包含隐藏文件", isOn: $includeHidden)
                        .font(.caption)

                    Spacer()
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()

            Divider()

            // Diff Table
            HStack(spacing: 8) {
                Text("相对路径").frame(maxWidth: .infinity, alignment: .leading)
                Text("左侧").frame(width: 90, alignment: .trailing)
                Text("状态").frame(width: 92, alignment: .center)
                Text("操作").frame(width: 150, alignment: .center)
                Text("右侧").frame(width: 90, alignment: .trailing)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if isScanning {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描并比对目录...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(filteredItems) { item in
                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: item.isDirectory ? "folder.fill" : "doc")
                                    .foregroundStyle(item.isDirectory ? Color.accentColor : .secondary)
                                Text(item.relativePath)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text(item.leftURL == nil ? "-" : (item.isDirectory ? "文件夹" : OpenSpaceFormatters.formatBytes(item.leftSize)))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 90, alignment: .trailing)

                            statusPill(item.status)
                                .frame(width: 92, alignment: .center)

                            Picker("", selection: actionBinding(for: item.id)) {
                                ForEach(SyncItemAction.allCases, id: \.self) { act in
                                    Text(act.displayName).tag(act)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 150)

                            Text(item.rightURL == nil ? "-" : (item.isDirectory ? "文件夹" : OpenSpaceFormatters.formatBytes(item.rightSize)))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 90, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                    }
                }
                .listStyle(.plain)
            }

            Divider()

            // Footer
            HStack {
                Toggle("删除文件时移至废纸篓", isOn: $moveDeletedToTrash)
                    .font(.caption)

                if isSyncing {
                    ProgressView(value: syncProgress)
                        .frame(width: 160)
                }

                Spacer()

                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("执行同步（\(actionableCount) 项）") {
                    executeSync()
                }
                .buttonStyle(.borderedProminent)
                .disabled(actionableCount == 0 || isScanning || isSyncing)
            }
            .padding()
        }
        .frame(width: 920, height: 580)
        .onAppear {
            if let left = store.activeLocalDirectory {
                leftDir = left
            }
            if let right = store.secondaryLocalDirectory {
                rightDir = right
            } else {
                rightDir = leftDir
            }
            if leftDir != rightDir {
                runComparison()
            }
        }
    }

    @ViewBuilder
    private func directoryPickerField(title: String, url: Binding<URL>) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(url.wrappedValue.path)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("选择...") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.directoryURL = url.wrappedValue
                if panel.runModal() == .OK, let chosen = panel.url {
                    url.wrappedValue = chosen
                }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
    }

    @ViewBuilder
    private func statusPill(_ status: SyncDiffStatus) -> some View {
        let color: Color = switch status {
        case .onlyLeft: .blue
        case .onlyRight: .purple
        case .leftNewer, .rightNewer, .differentSize, .differentContent: .orange
        case .identical: .green
        case .typeMismatch: .red
        }
        Text(status.displayName)
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func actionBinding(for id: String) -> Binding<SyncItemAction> {
        Binding(
            get: { diffItems.first(where: { $0.id == id })?.action ?? .skip },
            set: { newAction in
                if let idx = diffItems.firstIndex(where: { $0.id == id }) {
                    diffItems[idx].action = newAction
                }
            }
        )
    }

    private func runComparison() {
        isScanning = true
        statusText = "正在对比..."
        let opts = SyncOptions(
            comparisonMode: comparisonMode,
            preset: preset,
            includeHidden: includeHidden,
            moveDeletedToTrash: moveDeletedToTrash
        )
        let left = leftDir
        let right = rightDir
        Task {
            do {
                let results = try await store.folderSyncService.compare(leftDir: left, rightDir: right, options: opts)
                diffItems = results
                let changed = results.filter { $0.status != .identical }.count
                statusText = "共 \(results.count) 项，其中 \(changed) 项存在差异"
                isScanning = false
            } catch {
                statusText = "对比失败：\(error.localizedDescription)"
                isScanning = false
            }
        }
    }

    private func executeSync() {
        isSyncing = true
        syncProgress = 0
        let itemsToRun = diffItems
        let left = leftDir
        let right = rightDir
        let toTrash = moveDeletedToTrash

        Task {
            do {
                let report = try await store.folderSyncService.execute(
                    items: itemsToRun,
                    leftDir: left,
                    rightDir: right,
                    moveDeletedToTrash: toTrash
                ) { done, total, _ in
                    Task { @MainActor in
                        syncProgress = Double(done) / Double(max(1, total))
                    }
                }
                isSyncing = false
                store.refreshAllVisiblePanes()
                let msg = "同步完成：→右 \(report.copiedToRight)，←左 \(report.copiedToLeft)，删 \(report.deletedLeft + report.deletedRight)"
                store.showToast(msg, isError: !report.errors.isEmpty)
                runComparison()
            } catch {
                isSyncing = false
                store.showToast("同步失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
}
