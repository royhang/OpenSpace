# OpenSpace 技术架构与工程诊断（Architecture）

> 基线版本：`v0.2.0`（Swift 6.0 语言模式，macOS 14.0+，零第三方包依赖）

---

## 1. 模块分层与依赖关系

项目采用 `Package.swift` 管理的双层模块化结构，将无 UI 的核心引擎与 macOS 桌面视图层彻底解耦：

```mermaid
flowchart TD
    Tests["OpenSpaceCoreTests (Swift Testing)"] --> Core["OpenSpaceCore (Models + Services)"]
    App["OpenSpaceApp (SwiftUI + AppKit)"] --> Core

    subgraph OpenSpaceCore["OpenSpaceCore (Strict Sendable, No UI)"]
        Models["Models (12 文件): FileItem, PaneLayout, TabState, PaneState, Sync, Remote 等"]
        Services["Services (10 文件): FileSystem, Archive, FolderSync, BatchRename, Search, Remote, FolderSize, Watcher, Persistence, ProcessRunner"]
        Services --> Models
    end

    subgraph OpenSpaceApp["OpenSpaceApp (@MainActor)"]
        Store["Store: AppStore (+Navigation / +FileOperations / +Tools), QuickLookController"]
        Utils["Utilities: FileIconCache, Formatters, LocalState"]
        Views["Views (16 文件): MainWindow, NSTableView FileListView, Grid/Column, ConflictSheet 等"]
        Views --> Store
        Views --> Utils
    end
```

---

## 2. 目录结构与当前体量盘点

当前仓库源码总计 **10,079 行**（`Sources/`）+ **693 行**测试（`Tests/`）：

| 目标 / 目录 | 核心职责 | 代表文件 |
| :--- | :--- | :--- |
| `Sources/OpenSpaceCore/Models/` | 全量 `Sendable` 值类型模型（`struct` / `enum`） | `FileItem.swift`, `PaneLayout.swift`, `TabState.swift`, `PaneState.swift`, `BatchRenameModels.swift`, `ArchiveModels.swift`, `SyncModels.swift`, `RemoteModels.swift` |
| `Sources/OpenSpaceCore/Services/` | 磁盘 IO、子进程调用、压缩包解析、目录比对、远程协议与 JSON 持久化 | `FileSystemService.swift` (536 行), `RemoteService.swift` (593 行), `FolderSyncService.swift` (360 行), `ArchiveService.swift` (340 行), `BatchRenameService.swift` (289 行), `ProcessRunner.swift` (194 行) |
| `Sources/OpenSpaceApp/Store/` | 应用全局状态机与原生 Quick Look 面板控制器 | `AppStore.swift` (1,471 行), `QuickLookController.swift` |
| `Sources/OpenSpaceApp/Utilities/` | 图标与缩略图缓存、本地化格式化、CLT 编译兼容包装器 | `FileIconCache.swift`, `Formatters.swift`, `LocalState.swift` |
| `Sources/OpenSpaceApp/Views/` | 主窗口、侧边栏、多窗格容器、三大文件视图、暂存架及 6 个功能模态面板 | `MainWindowView.swift`, `FilePaneView.swift` (515 行), `FileListView.swift` (439 行), `BreadcrumbPathBar.swift`, `FolderSyncSheet.swift`, `BatchRenameSheet.swift`, `RemoteManagerSheet.swift` |
| `Tests/OpenSpaceCoreTests/` | Apple Swift Testing 单元测试套件 | 7 个测试文件、20 项 `@Test` 用例 |
| `scripts/` | 图标生成与 `.app` 打包签名流水线 | `generate_icon.swift`, `bundle_app.sh` |

---

## 3. 已完成与演进中的技术重构

### 已完成（`v0.2.0`）
1. **`AppStore` 模块化拆分**：已将原先 1,471 行的单文件按职责拆分为 `AppStore.swift`（核心状态与标签/布局）、`AppStore+Navigation.swift`（目录加载、选区保持与 Quick Look）、`AppStore+FileOperations.swift`（文件 CRUD、交互式冲突检测、可取消队列与撤销）及 `AppStore+Tools.swift`（归档、体积统计、暂存架、工作区与远程）。
2. **`FileListView` 迁移至原生 AppKit `NSTableView`**：构建 `OpenSpaceTableView` + `NameTableCellView`，原生支持列宽拖动、响应式列折叠、多选/Type-Select 首字母定位、仅选中文件名主干的行内重命名、文件夹目标拖拽与原生 `NSMenu` 右键菜单。
3. **路径自动补全与交互式冲突解决**：新增 `PathCompletionService`（支持 `~` 展开与 `Tab` 补全）及 `FileConflictSheet`（支持在 `.ask` 策略下比对源与目标文件大小/时间后决定跳过、保留两者或覆盖），传输队列新增真实 `Task` 取消句柄。

### 后续仍需关注的技术债
1. **`RemoteService.swift`（593 行）SFTP 子进程模式**：当前依赖 `/usr/bin/sftp -b -`（`BatchMode=yes`），仅支持 SSH Key / `ssh-agent`，尚未引入 `ControlMaster` 复用与交互式密码提示。
2. **`LocalState.swift` 兼容层说明**：本机在仅安装 Apple Command Line Tools（Swift 6.4.2 + macOS 27.2 SDK，无完整 Xcode IDE）的环境下，系统 SDK 将 `@State` 声明为 `#externalMacro(module: "SwiftUIMacros", type: "StateMacro")`，而 CLT 未附带 `SwiftUIMacros` 插件，因此用 25 行的 `LocalState` 包装 `SwiftUI.State<Value>`，运行时行为完全等价且兼容 CLT 与 Xcode。

---

## 4. 关键工程约束与安全机制

1. **Swift 6 严格并发隔离**：
   - `OpenSpaceCore` 所有模型均为 `Sendable` 值类型；文件枚举、SHA-256 流式分片哈希（1 MB chunk）、归档读写与目录对比均在脱离主线程的并发上下文执行。
   - `FolderSizeService` 为独立 `actor`，内部缓存计算结果并定期检查 `Task.isCancelled`。
2. **无死锁子进程执行（`ProcessRunner`）**：
   - 严禁通过 `/bin/sh -c` 拼接用户文件名（杜绝命令注入），全部直接传递 `argv` 数组。
   - 使用独立后台队列**并发排空 `stdout` 与 `stderr` Pipe**后再 `waitUntilExit()`，防止子进程输出超过 64 KB 缓冲区引发永久死锁；支持超时终止与 Swift Task 取消联动。
3. **原子批量重命名与 APFS 大小写安全**：
   - `FileSystemService.rename` 对仅改变字母大小写的重命名（如 `readme.md` → `ReadMe.md`）先经由临时隐藏文件名中转，避免 APFS 默认大小写不敏感引发“同名文件已存在”错误。
   - `BatchRenameService.execute` 采用两阶段原子移动（全量先移入 `.openspace_br_<uuid>`，再落位目标名），支持 `a.txt ↔ b.txt` 循环互换并具备失败回滚能力。
4. **安全边界**：
   - **Zip-Slip 防护**：`ArchiveService` 拒绝任何包含 `..` 路径分量的归档条目提取。
   - **凭证隔离**：`RemoteConnectionProfile` 的 JSON 持久化不包含任何明文密码，所有密码由 `KeychainHelper` 写入 macOS 钥匙串。
   - **Session 版本迁移**：`AppSessionSnapshot` 携带 `version` 字段（当前 `currentVersion = 2`），不兼容的旧版会话 JSON 自动失效并回落至干净默认值。

---

## 5. 构建、测试与打包流水线

- **调试构建**：`swift build`
- **单元测试**：`swift test --disable-xctest --enable-swift-testing`（显式启用 Swift Testing、禁用未在 CLT 提供的 XCTest）
- **应用图标与打包**：`bash scripts/bundle_app.sh`
  - 以 Release 模式编译 `OpenSpace` 二进制
  - 运行 `scripts/generate_icon.swift` 生成多分辨率 `.iconset` 并通过 `/usr/bin/iconutil` 合成 `OpenSpace.icns`
  - 组装 `dist/OpenSpace.app/Contents/{Info.plist, MacOS/OpenSpace, Resources/OpenSpace.icns}`
  - 执行 `plutil -lint` 校验及 `codesign --force --deep --sign -` 签名验证
