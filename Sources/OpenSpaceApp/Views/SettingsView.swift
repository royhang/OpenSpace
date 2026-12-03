import OpenSpaceCore
import SwiftUI

/// macOS Preferences window (⌘,).
struct SettingsView: View {
    @Bindable var store: AppStore

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            toolsTab
                .tabItem {
                    Label("外部工具", systemImage: "wrench.and.screwdriver")
                }

            shortcutsTab
                .tabItem {
                    Label("快捷键", systemImage: "keyboard")
                }
        }
        .frame(width: 520, height: 340)
    }

    private var generalTab: some View {
        Form {
            Picker("新窗口默认布局", selection: binding(\.defaultLayout)) {
                ForEach(PaneLayoutMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            Picker("文件冲突默认策略", selection: binding(\.defaultConflictPolicy)) {
                ForEach(FileConflictPolicy.allCases, id: \.self) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }

            Toggle("永久删除前弹窗确认", isOn: binding(\.confirmPermanentDelete))
            Toggle("按 Return 键触发重命名", isOn: binding(\.returnKeyRenames))
            Toggle("文件夹始终排在文件之前", isOn: binding(\.foldersFirst))
        }
        .formStyle(.grouped)
        .padding()
    }

    private var toolsTab: some View {
        Form {
            Picker("默认终端应用", selection: binding(\.preferredTerminal)) {
                Text("Terminal").tag("Terminal")
                Text("iTerm").tag("iTerm")
                Text("Warp").tag("Warp")
                Text("Ghostty").tag("Ghostty")
            }

            Picker("默认外部编辑器", selection: binding(\.preferredEditor)) {
                Text("Visual Studio Code").tag("Visual Studio Code")
                Text("Cursor").tag("Cursor")
                Text("Zed").tag("Zed")
                Text("Xcode").tag("Xcode")
                Text("TextEdit").tag("TextEdit")
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var shortcutsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                shortcutRow("⌘1 / ⌘2 / ⌘3 / ⌘4", "切换单/双/三/四窗格布局")
                shortcutRow("⌃Tab / Tab", "切换活动窗格")
                shortcutRow("⌘T / ⌘W", "新建 / 关闭标签页")
                shortcutRow("Space", "Quick Look 快速预览")
                shortcutRow("Return", "行内重命名所选项目")
                shortcutRow("⌘⇧C / ⌘⇧M", "复制 / 移动所选项目到另一窗格")
                shortcutRow("⌘X / ⌘C / ⌘V", "剪切 / 复制 / 粘贴")
                shortcutRow("⌘⌥V", "移动已复制的项目到当前窗格")
                shortcutRow("⌘Z", "撤销上一步文件操作")
                shortcutRow("⌘L / ⌘F", "编辑路径栏 / 当前目录实时过滤")
                shortcutRow("⌘⇧F", "打开高级递归搜索")
                shortcutRow("⌘⇧R", "打开批量重命名工具")
                shortcutRow("⌘⇧S", "打开双窗格目录对比与同步")
                shortcutRow("⌘⇧K", "打开远程连接管理 (SFTP/SMB/WebDAV)")
                shortcutRow("⌘⇧B", "显示/隐藏底部暂存架")
                shortcutRow("⌘⇧.", "显示/隐藏隐藏文件")
            }
            .padding()
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String) -> some View {
        HStack {
            Text(keys)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .frame(width: 170, alignment: .leading)
            Text(desc)
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                var updated = store.settings
                updated[keyPath: keyPath] = newValue
                store.updateSettings(updated)
            }
        )
    }
}
