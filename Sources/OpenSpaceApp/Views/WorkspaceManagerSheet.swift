import OpenSpaceCore
import SwiftUI

/// Modal to save, load, rename, and delete multi-pane workspace snapshots.
struct WorkspaceManagerSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @LocalState private var newWorkspaceName: String = ""
    @LocalState private var renamingID: UUID?
    @LocalState private var renameText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("工作区管理")
                        .font(.title3.weight(.semibold))
                    Text("保存当前多窗格布局与全部标签页，一键切换不同工作上下文")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()

            Divider()

            HStack(spacing: 8) {
                TextField("输入新工作区名称（如：Swift 开发、媒体整理）...", text: $newWorkspaceName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { saveNew() }
                Button("保存当前布局") {
                    saveNew()
                }
                .buttonStyle(.borderedProminent)
                .disabled(newWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()

            Divider()

            if store.workspaces.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("尚未保存任何工作区")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.workspaces) { ws in
                        HStack(spacing: 10) {
                            Image(systemName: ws.layoutMode.symbolName)
                                .font(.title3)
                                .foregroundStyle(.purple)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 3) {
                                if renamingID == ws.id {
                                    TextField("名称", text: $renameText)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit {
                                            store.renameWorkspace(ws.id, to: renameText)
                                            renamingID = nil
                                        }
                                } else {
                                    Text(ws.name)
                                        .font(.headline)
                                }
                                Text("\(ws.layoutMode.displayName) · 更新于 \(OpenSpaceFormatters.formatDate(ws.updatedAt))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button("重命名") {
                                renamingID = ws.id
                                renameText = ws.name
                            }
                            .controlSize(.small)

                            Button("载入") {
                                store.loadWorkspace(ws)
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button(role: .destructive) {
                                store.deleteWorkspace(ws.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .listStyle(.plain)
            }

            Divider()

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding()
        }
        .frame(width: 600, height: 440)
    }

    private func saveNew() {
        let trimmed = newWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.saveCurrentWorkspace(named: trimmed)
        newWorkspaceName = ""
    }
}
