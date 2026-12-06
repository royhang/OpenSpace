# OpenSpace

一个参考 **QSpace Pro** 设计理念打造的开源、原生 macOS 多窗格文件管理器（Swift 6 + SwiftUI + AppKit，MIT License）。

> **当前阶段：`v0.3.0`（效率工作流打磨中）** — 已完成原生 AppKit `NSTableView` 列表、`⌘P` 快速跳转面板、流式搜索、文件模板、冲突弹窗与 GitHub CI。详情见 [`docs/`](docs/ROADMAP.md)。

---

## 项目文档（推荐先看）

| 文档 | 内容说明 |
| :--- | :--- |
| [产品需求文档（PRD）](docs/PRD.md) | 产品定位、P0/P1/P2 功能分级、DoD 验收标准与待决策项 |
| [界面与交互规范（UI/UX Spec）](docs/UI_UX_SPEC.md) | 窗口尺寸预算、工具栏/路径栏约束、响应式列表规则与快捷键表 |
| [技术架构与诊断（Architecture）](docs/ARCHITECTURE.md) | 模块分层、当前技术债坦诚盘点与工程安全机制 |
| [现状审计与路线图（Roadmap）](docs/ROADMAP.md) | 各模块成熟度盘点及 `v0.2` → `v1.0` 分阶段迭代计划 |

---

## 核心特性

- **多窗格自由布局（1 / 2 / 3 / 4 窗格）**
  - 支持单窗格、左右双窗格、上下双窗格、三窗格（左主 / 右主 / 上主）以及四宫格布局。
  - 切换布局时自动保留隐藏窗格的标签页与导航历史。
- **每窗格独立多标签与工作区**
  - 支持标签页新建、复制、锁定（锁定后进入子目录会自动打开新标签页）、关闭其他未锁定标签页。
  - 支持保存/载入多窗格**工作区（Workspaces）**，并在启动时自动恢复上次会话。
- **三大视图模式 & 交互细节**
  - **列表视图**：可排序列头（名称自然排序、大小、修改日期、种类）、Finder 标签圆点、行内重命名。
  - **图标视图**：基于 `QLThumbnailGenerator` 的高清异步缩略图与可调图标滑块。
  - **分栏视图**：macOS Miller Columns 多级目录浏览 + 右侧实时文件预览面板。
- **高效跨窗格操作与文件暂存架（Stash Shelf）**
  - 一键**复制到另一窗格 (`⌘⇧C`)** / **移动到另一窗格 (`⌘⇧M`)**。
  - 支持跨窗格、跨目录、以及与 macOS Finder 双向拖放（同卷默认移动，跨卷或按住 `Option` 键复制）。
  - 底部可折叠**暂存架（Stash Shelf）**：临时收集来自多个不同目录的文件，统一复制、移动或打包为 ZIP。
  - 完整剪切 (`⌘X`)、复制 (`⌘C`)、粘贴 (`⌘V`)、移动粘贴 (`⌘⌥V`) 与文件操作撤销 (`⌘Z`)。
- **Quick Look 空格预览与文件简介**
  - 按 `Space` 即刻调起原生 `QLPreviewPanel`（支持本地文件，也支持透明提取压缩包/远程文件预览），上下方向键切换选中时实时刷新。
  - 文件简介面板展示完整路径、POSIX 权限、所有者、UTI、文件夹递归体积、Finder 彩色标签管理与 **SHA-256** 校验值计算。
- **压缩包直览与打包解压**
  - 支持将 `.zip`、`.tar`、`.tar.gz` / `.tgz`、`.tar.bz2`、`.tar.xz` 当作普通文件夹直接在窗格中浏览、搜索层级或按需提取单个文件，也支持一键打包为 ZIP / TAR.GZ。
- **双窗格目录对比与同步**
  - 支持按“修改日期与大小”或“SHA-256 内容哈希”递归比对任意两个目录。
  - 内置左→右增量、左→右镜像、右→左增量、右→左镜像、双向智能合并 5 种策略，支持逐行覆盖操作，删除默认移至废纸篓。
- **多规则批量重命名**
  - 支持查找替换（含正则表达式与捕获组）、前缀/后缀、序号模板（`{name}_{n}`）、大小写/命名风格转换（`snake_case`、`camelCase`、`kebab-case`、`Title Case`）与修改扩展名。
  - 右侧实时预览全部变更，自动拦截重名与磁盘冲突，采用两阶段原子重命名避免交换命名冲突与 APFS 大小写冲突。
- **实时过滤、递归搜索与文件夹体积计算**
  - 窗格顶部支持即时文件名/标签过滤 (`⌘F`)；高级递归搜索 (`⌘⇧F`) 支持正则表达式、扩展名、文件大小区间、修改时间以及 Spotlight (`mdfind`) 加速，双击结果直达文件并选中。
  - 按 `⌘⌥J` 并发计算当前目录所有子文件夹真实占用体积。
- **远程连接（SFTP / SMB / WebDAV）**
  - 密码安全存储在 macOS 钥匙串（Keychain），支持 SFTP（SSH 私钥 / BatchMode）、WebDAV（HTTP/HTTPS PROPFIND 浏览与上传下载）、SMB 局域网共享一键挂载并浏览。

---

## 常用快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘1` / `⌘2` / `⌘3` / `⌘4` | 单窗格 / 双窗格 / 三窗格 / 四窗格 |
| `⌃Tab` / `Tab` | 切换到下一个活动窗格 |
| `⌘T` / `⌘W` | 新建 / 关闭标签页 |
| `Space` | Quick Look 快速预览 |
| `Return` | 行内重命名所选项目 |
| `⌘⇧C` / `⌘⇧M` | 复制 / 移动所选项目到另一窗格 |
| `⌘X` / `⌘C` / `⌘V` | 剪切 / 复制 / 粘贴 |
| `⌘⌥V` | 移动已复制项目到当前窗格 |
| `⌘Z` | 撤销上一步文件操作 |
| `⌘L` / `⌘F` | 编辑路径栏（支持 `Tab` 补全） / 实时过滤当前目录 |
| `⌘P` | 打开快速跳转面板（子目录 / 收藏 / 最近 / 工作区 / 远程） |
| `⌘⇧F` | 高级流式递归搜索 |
| `⌘⇧R` | 批量重命名 |
| `⌘⇧S` | 双窗格目录对比与同步 |
| `⌘⇧K` | 远程连接管理 |
| `⌘⇧B` | 显示/隐藏暂存架 |
| `⌘⇧.` | 显示/隐藏隐藏文件 |
| `⌘⌥J` | 计算文件夹体积 |

---

## 项目架构

```text
├── Package.swift                 # SwiftPM 清单（Swift 6.0，macOS 14+，零外部依赖）
├── Sources/
│   ├── OpenSpaceCore/            # 纯 Swift 核心引擎（Sendable 模型、服务、解析器）
│   │   ├── Models/               # FileItem, PaneLayout, TabState, BatchRename, Sync, Remote 等
│   │   └── Services/             # FileSystemService, ArchiveService, FolderSyncService,
│   │                             # BatchRenameService, SearchService, RemoteService,
│   │                             # FolderSizeService, DirectoryWatcher, PersistenceService
│   └── OpenSpaceApp/             # SwiftUI + AppKit 桌面应用
│       ├── Store/                # @MainActor AppStore, QuickLookController
│       ├── Utilities/            # FileIconCache, Formatters
│       └── Views/                # MainWindowView, MultiPaneContainerView, FilePaneView,
│                                 # FileListView, FileGridView, FileColumnView, StashShelfView 等
├── Tests/OpenSpaceCoreTests/     # Swift Testing 单元测试套件
└── scripts/
    ├── generate_icon.swift       # 生成 macOS .icns 应用图标
    └── bundle_app.sh             # 编译并打包签名 dist/OpenSpace.app
```

---

## 构建、测试与打包

### 环境要求
- macOS 14.0+（Apple Silicon 或 Intel）
- Swift 6.0+（仅需 Apple Command Line Tools 或 Xcode）

### 常用命令

```bash
# 0. 克隆仓库
git clone https://github.com/royhang/OpenSpace.git && cd OpenSpace

# 1. 编译调试版本
swift build

# 2. 运行 Swift Testing 单元测试
swift test --disable-xctest --enable-swift-testing

# 3. 编译打包独立的 OpenSpace.app（输出至 dist/OpenSpace.app）
bash scripts/bundle_app.sh

# 4. 启动应用
open dist/OpenSpace.app
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
