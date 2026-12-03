import OpenSpaceCore
import SwiftUI

/// Multi-rule batch rename modal with live preview and conflict detection.
struct BatchRenameSheet: View {
    @Bindable var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @LocalState private var rules: [BatchRenameRule] = [
        .findReplace(find: "", replace: "", isRegex: false, caseSensitive: false, scope: .stemOnly)
    ]
    @LocalState private var targetURLs: [URL] = []

    private var previewItems: [BatchRenamePreviewItem] {
        store.batchRenameService.preview(urls: targetURLs, rules: rules)
    }

    private var readyCount: Int {
        previewItems.filter { $0.status == .ready }.count
    }

    private var hasErrors: Bool {
        previewItems.contains(where: { $0.status.isError })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("批量重命名")
                        .font(.title3.weight(.semibold))
                    Text("已选中 \(targetURLs.count) 个项目，支持多规则串联与正则捕获组")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("查找与替换") {
                        rules.append(.findReplace(find: "", replace: "", isRegex: false, caseSensitive: false, scope: .stemOnly))
                    }
                    Button("添加前缀 / 后缀") {
                        rules.append(.prefixSuffix(prefix: "", suffix: "", applyToFullName: false))
                    }
                    Button("序号模板") {
                        rules.append(.numbering(template: "{name}_{n}", start: 1, step: 1, padding: 3))
                    }
                    Button("大小写 / 命名风格") {
                        rules.append(.caseTransform(mode: .snakeCase, scope: .stemOnly))
                    }
                    Button("修改扩展名") {
                        rules.append(.changeExtension(newExtension: "", lowercaseOnly: false))
                    }
                } label: {
                    Label("添加规则", systemImage: "plus")
                }
            }
            .padding()

            Divider()

            HSplitView {
                // Left: Rule Editor Stack
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                            ruleEditorCard(index: index, rule: rule)
                        }
                    }
                    .padding(12)
                }
                .frame(minWidth: 320, idealWidth: 360)

                // Right: Live Preview Table
                VStack(spacing: 0) {
                    HStack {
                        Text("原文件名")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("新文件名预览")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("状态")
                            .frame(width: 110, alignment: .trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .controlBackgroundColor))

                    Divider()

                    List(previewItems) { row in
                        HStack(spacing: 8) {
                            Text(row.originalName)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(row.newName)
                                .fontWeight(row.status == .ready ? .medium : .regular)
                                .foregroundStyle(row.status.isError ? .red : .primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            statusBadge(for: row.status)
                                .frame(width: 110, alignment: .trailing)
                        }
                        .font(.system(size: 12))
                    }
                    .listStyle(.plain)
                }
                .frame(minWidth: 380)
            }
            .frame(minHeight: 360)

            Divider()

            HStack {
                if hasErrors {
                    Label("存在命名冲突或非法名称，请先修正", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Text("将更改 \(readyCount) 个项目")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button("执行重命名") {
                    executeRename()
                }
                .buttonStyle(.borderedProminent)
                .disabled(readyCount == 0 || hasErrors)
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 820, height: 520)
        .onAppear {
            targetURLs = store.selectedLocalURLs(for: store.activePaneID)
        }
    }

    @ViewBuilder
    private func ruleEditorCard(index: Int, rule: BatchRenameRule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(index + 1). \(rule.displayName)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if rules.count > 1 {
                    Button {
                        rules.remove(at: index)
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            switch rule {
            case .findReplace(let id, let find, let replace, let isRegex, let caseSensitive, let scope):
                TextField("查找内容", text: binding(index) {
                    .findReplace(id: id, find: $0, replace: replace, isRegex: isRegex, caseSensitive: caseSensitive, scope: scope)
                } get: { _ in find })
                .textFieldStyle(.roundedBorder)

                TextField("替换为", text: binding(index) {
                    .findReplace(id: id, find: find, replace: $0, isRegex: isRegex, caseSensitive: caseSensitive, scope: scope)
                } get: { _ in replace })
                .textFieldStyle(.roundedBorder)

                HStack {
                    Toggle("正则", isOn: binding(index) {
                        .findReplace(id: id, find: find, replace: replace, isRegex: $0, caseSensitive: caseSensitive, scope: scope)
                    } get: { _ in isRegex })
                    Toggle("区分大小写", isOn: binding(index) {
                        .findReplace(id: id, find: find, replace: replace, isRegex: isRegex, caseSensitive: $0, scope: scope)
                    } get: { _ in caseSensitive })
                    Spacer()
                    Picker("作用范围", selection: binding(index) {
                        .findReplace(id: id, find: find, replace: replace, isRegex: isRegex, caseSensitive: caseSensitive, scope: $0)
                    } get: { _ in scope }) {
                        ForEach(RenameTargetScope.allCases, id: \.self) { s in
                            Text(s.displayName).tag(s)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                }
                .font(.caption)

            case .prefixSuffix(let id, let prefix, let suffix, let applyToFullName):
                HStack {
                    TextField("前缀", text: binding(index) {
                        .prefixSuffix(id: id, prefix: $0, suffix: suffix, applyToFullName: applyToFullName)
                    } get: { _ in prefix })
                    .textFieldStyle(.roundedBorder)

                    TextField("后缀", text: binding(index) {
                        .prefixSuffix(id: id, prefix: prefix, suffix: $0, applyToFullName: applyToFullName)
                    } get: { _ in suffix })
                    .textFieldStyle(.roundedBorder)
                }
                Toggle("包含扩展名在内", isOn: binding(index) {
                    .prefixSuffix(id: id, prefix: prefix, suffix: suffix, applyToFullName: $0)
                } get: { _ in applyToFullName })
                .font(.caption)

            case .numbering(let id, let template, let start, let step, let padding):
                TextField("模板（支持 {name} 与 {n}）", text: binding(index) {
                    .numbering(id: id, template: $0, start: start, step: step, padding: padding)
                } get: { _ in template })
                .textFieldStyle(.roundedBorder)

                HStack {
                    Stepper("起始 \(start)", value: binding(index) {
                        .numbering(id: id, template: template, start: $0, step: step, padding: padding)
                    } get: { _ in start }, in: 0...9999)
                    Stepper("步长 \(step)", value: binding(index) {
                        .numbering(id: id, template: template, start: start, step: $0, padding: padding)
                    } get: { _ in step }, in: 1...100)
                    Stepper("位数 \(padding)", value: binding(index) {
                        .numbering(id: id, template: template, start: start, step: step, padding: $0)
                    } get: { _ in padding }, in: 1...8)
                }
                .font(.caption)

            case .caseTransform(let id, let mode, let scope):
                Picker("风格", selection: binding(index) {
                    .caseTransform(id: id, mode: $0, scope: scope)
                } get: { _ in mode }) {
                    ForEach(CaseTransformMode.allCases, id: \.self) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                Picker("范围", selection: binding(index) {
                    .caseTransform(id: id, mode: mode, scope: $0)
                } get: { _ in scope }) {
                    ForEach(RenameTargetScope.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }

            case .changeExtension(let id, let newExt, let lowercaseOnly):
                TextField("新扩展名（如 jpg / md）", text: binding(index) {
                    .changeExtension(id: id, newExtension: $0, lowercaseOnly: lowercaseOnly)
                } get: { _ in newExt })
                .textFieldStyle(.roundedBorder)
                .disabled(lowercaseOnly)

                Toggle("仅将原扩展名转为小写", isOn: binding(index) {
                    .changeExtension(id: id, newExtension: newExt, lowercaseOnly: $0)
                } get: { _ in lowercaseOnly })
                .font(.caption)
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator, lineWidth: 0.5))
    }

    private func binding<T>(_ index: Int, set: @escaping (T) -> BatchRenameRule, get: @escaping (BatchRenameRule) -> T) -> Binding<T> {
        Binding(
            get: { get(rules[index]) },
            set: { newVal in rules[index] = set(newVal) }
        )
    }

    @ViewBuilder
    private func statusBadge(for status: BatchRenameStatus) -> some View {
        switch status {
        case .unchanged:
            Text("无变化")
                .foregroundStyle(.secondary)
        case .ready:
            Label("就绪", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .conflict(let msg), .invalid(let msg):
            Text(msg)
                .foregroundStyle(.red)
                .lineLimit(1)
                .help(msg)
        }
    }

    private func executeRename() {
        do {
            let record = try store.batchRenameService.execute(previewItems: previewItems)
            store.undoStack.append(record)
            store.refreshAllVisiblePanes()
            store.showToast("已完成 \(readyCount) 个项目的批量重命名")
            dismiss()
        } catch {
            store.showToast("批量重命名失败：\(error.localizedDescription)", isError: true)
        }
    }
}
