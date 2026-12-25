# BarScale

> 纯 Swift 6 构建的原生 macOS 菜单栏图标管理与折叠工具——零空白占位缝隙、零遮挡应用菜单、退出自动恢复全部图标。

[English](README.md) | 简体中文

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag&style=flat-square)](https://github.com/pengzuhao/barscale/releases)
[![Platform](https://img.shields.io/badge/macOS-15%2B%20(%E5%8E%9F%E7%94%9F%E5%BC%95%E6%93%8E%2027%2B)-black?style=flat-square)](#快速开始)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

---

## 为什么选择 BarScale？

传统 macOS 菜单栏折叠工具大多靠拉宽透明 `NSStatusItem` 占位块来挤走图标，在刘海屏与多屏环境下容易留下难看的空白空洞、触发 `<<` 溢出，甚至遮挡当前前台软件的顶部菜单。

**BarScale** 使用纯 Swift 6（`AppKit` + `SwiftUI`，零第三方依赖）打造，以原生机制彻底解决这些问题：

- **系统原生 `MenuBarAgent` 显隐引擎**：在 macOS 27+ 上动态加载 `MenuBarClientCore`（`MBAssessmentModeAssertion`），按 Bundle ID 由系统原生隐藏与重排图标；零空白缝隙、绝不遮挡应用菜单，应用退出或异常终止时 macOS 自动 100% 恢复全部图标。
- **单图标极简常驻**：顶部菜单栏仅保留 **1 个极简 `<` 主开关按钮**（`BarScale.Toggle`），不塞任何多余分隔符或文字提示。
- **可视化三区拖拽管理**：将运行中的菜单栏应用归类到**常驻区 / 折叠区 / 永久隐藏区**，实时生效并支持搜索筛选；自动将 Electron 等 Helper 子进程合并还原为宿主 `.app` 的真实名称与图标。
- **多屏精准悬停、点击与全局快捷键**：支持主屏（刘海屏）与外接副屏双屏坐标投影；点击折叠区图标下拉菜单时自动暂停移出收起；快捷键或点击展开不会因光标不在顶部而闪关。
- **前台 / 后台程序坞切换 & 系统间距压缩**：一键在显示 Dock 图标（`.regular`）与纯菜单栏后台运行（`.accessory`）间切换，内置 `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` 预设与原生 `SMAppService` 登录自启。

---

## 系统架构

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/barscale-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/barscale-architecture.light.png">
  <img alt="BarScale 系统架构图" src="docs/architecture/barscale-architecture.light.png" width="100%">
</picture>

> 在线交互浏览：[交互式 HTML 架构图](docs/architecture/barscale-architecture.html) · 矢量 SVG：[浅色版](docs/architecture/barscale-architecture.light.svg) / [深色版](docs/architecture/barscale-architecture.dark.svg)

**一眼看懂三层结构：**
- **交互与权限信任层**：`SettingsWindowController`（5 标签页 SwiftUI 管理面板）、`TriggerManager` + `HotkeyManager`（多屏悬停状态机 + Carbon 全局快捷键）与 `PermissionManager`（完全磁盘访问 / 辅助功能实时状态监测与 `tccutil` 旧缓存一键清理）。
- **BarScaleCore 运行时层**：`AppDelegate` 协调生命周期、程序坞策略、间距预设与开机自启；`StatusBarController` 维护唯一 `<` 主开关并计算纯函数三区显隐策略；`MenuBarAppDiscovery` 融合系统注册表与辅助功能扫描并将 Helper 进程合并回宿主 `.app`。
- **持久化与 macOS 原生层**：`SettingsStore` 通过 `UserDefaults` 本地持久化分区规则与快捷键，`NativeMenuBarAssertionEngine` 通过 `dlopen` 动态调用 `MenuBarClientCore` 向 `MenuBarAgent` 提交无闪烁 Assertion（macOS 15–26 自动优雅软降级）。

---

## 核心工作流

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/barscale-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/barscale-workflow.light.png">
  <img alt="BarScale 核心工作流" src="docs/architecture/barscale-workflow.light.png" width="100%">
</picture>

> 在线交互浏览：[交互式 HTML 工作流](docs/architecture/barscale-workflow.html) · 矢量 SVG：[浅色版](docs/architecture/barscale-workflow.light.svg) / [深色版](docs/architecture/barscale-workflow.dark.svg)

1. **双源扫描与宿主合并**：`MenuBarAppDiscovery` 从系统菜单栏注册表（`com.apple.MenuBar.plist` / `ControlCenter`）和可选 `AXExtrasMenuBar` 扫描运行中应用，并将嵌套 Helper 进程自动归并到最外层宿主 `.app`。
2. **三区拖拽分类**：在「图标布局」面板拖拽卡片或点击**「常驻 / 折叠 / 隐藏」**按钮完成分区，规则实时写入 `SettingsStore`。
3. **多方式触发展开/收起**：通过悬停 `<`、左键点击 `<`、`Option + 左键` 点击 `<` 或 Carbon 全局快捷键（`⇧⌘B` / `⌥⇧⌘B`）触发状态切换。
4. **计算策略与无闪烁切换**：`StatusBarController` 计算精确放行的 Bundle ID 集合（无需隐藏时返回 `nil` 零开销释放），`NativeMenuBarAssertionEngine` 采用「先激活新 Assertion、再释放旧 Assertion」实现无闪烁重排（macOS 15–26 安全软降级）。
5. **智能自动收起**：`TriggerManager` 在多屏坐标下监测光标，点击折叠图标下拉菜单时自动暂停移出收起；支持移离菜单栏、点外部区域、切换前台应用、按 `Esc` 或空闲超时自动收起。

---

## 核心能力

### 快捷操作一览

| 操作 | 效果 |
|---|---|
| 鼠标悬停在 `<` 图标上 | 自动展开**折叠区**，移离菜单栏后平滑收起（悬停或点击+悬停模式） |
| 左键点击 `<` 图标 | 展开 / 收起**折叠区**（保持展开直至再次点击、点外部、切应用、按 `Esc` 或超时） |
| `Option + 左键` 点击 `<` 图标 | 展开 / 收起**永久隐藏区**（临时显示全部图标） |
| 右键点击 `<` 图标 | 快捷菜单（展开/收起、切换触发方式、间距预设、程序坞显示/隐藏、主窗口、退出） |
| `⇧⌘B`（可自定义） | 全局展开 / 收起**折叠区** |
| `⌥⇧⌘B`（可自定义） | 全局展开 / 收起**永久隐藏区** |
| `⇧⌘D`（前台模式） | 切换程序坞图标显示 / 隐藏（`.regular` / `.accessory`） |
| 打开主窗口（可选） | 可自定义全局快捷键（默认 `⇧⌘E`，初始关闭） |

### 三区显隐策略

| 分区 | 默认状态 | 展开方式 |
|---|---|---|
| **常驻区**（`alwaysVisible`） | 始终显示 | 始终可见（新启动应用默认归入此区） |
| **折叠区**（`hidden`） | 默认收起 | 悬停 `<`、左键点击 `<` 或 `⇧⌘B` |
| **永久隐藏区**（`alwaysHidden`） | 展开折叠区时仍保持隐藏 | `Option + 左键` 点击 `<` 或 `⌥⇧⌘B` |

### 菜单栏间距预设

BarScale 通过 `CFPreferences` 管理当前主机全局域的 `NSStatusItemSpacing`（`0–24pt`）与 `NSStatusItemSelectionPadding`（`0–20pt`），支持一键温和重启 `ControlCenter` / `SystemUIServer` 即刻刷新：

| 预设 | `NSStatusItemSpacing` | `NSStatusItemSelectionPadding` | 适用场景 |
|---|---|---|---|
| **超紧凑** | `2 pt` | `2 pt` | 容纳最多图标 |
| **紧凑（推荐）** | `4 pt` | `4 pt` | MacBook 刘海屏 |
| **均衡** | `8 pt` | `6 pt` | 常规外接显示器 |
| **恢复系统默认** | 移除自定义值 | 移除自定义值 | 恢复 macOS 出厂间距 |

### 系统权限说明

BarScale 100% 本地运行，仅需授予以下**任一**扫描权限（在「权限状态」页实时自动检测，内置一键跳转系统设置与 `tccutil` 旧授权缓存清理）：

1. **完全磁盘访问权限（推荐）**：仅只读读取 macOS 系统菜单栏注册表（`com.apple.MenuBar.plist` 与 `group.com.apple.controlcenter.plist`），精准识别全部运行中菜单栏应用及真实排序。
2. **辅助功能 / 设备控制和数据访问（可选增强）**：通过 `AXExtrasMenuBar` 实时补充扫描尚未写入系统注册表的新启动应用。

---

## 快速开始

### 方式一：通过 GitHub Releases 安装

1. 前往 [GitHub Releases](https://github.com/pengzuhao/barscale/releases) 下载最新版本的 **`BarScale-<tag>.dmg`**（或 **`.zip`**）。
2. 双击打开并将 **`BarScale.app`** 拖入 `应用程序（Applications）` 文件夹。
3. 打开 BarScale，在「权限状态」页授予**完全磁盘访问权限**（或辅助功能），返回「图标布局」即可拖拽管理全部图标。

> **首次打开提示**：开源构建包采用固定 Bundle ID 策略（`designated => identifier "com.barscale.app"`）进行 ad-hoc 签名而未经过 Apple 公证。首次打开若提示未识别开发者，请在「系统设置 → 隐私与安全性」底部点击「仍要打开」。

### 方式二：从源码编译运行

**环境要求**：macOS 15+ 与 Swift 6.0+（Xcode 16+ 或命令行工具链）。原生按应用显隐引擎需 **macOS 27+**；在 macOS 15–26 上可正常编译、运行与单测，并自动安全软降级。

```bash
# 运行单元测试（无头安全，不依赖 WindowServer）
swift test

# 编译 Release 版本
swift build -c release
```

也可直接用 Xcode 打开 `Package.swift`，选择 `BarScale` scheme 按 `⌘R` 运行或 `⌘U` 执行单元测试。

---

## 项目结构

```text
openBarscale/
├── Package.swift                          # Swift 6 包清单（BarScaleCore + BarScale + 单测）
├── Resources/
│   ├── Info.plist                         # 应用元数据（com.barscale.app, LSUIElement=true）
│   └── AppIcon.icns                       # 应用图标资源
├── Sources/
│   ├── BarScale/
│   │   └── main.swift                     # NSApplication 启动入口
│   └── BarScaleCore/
│       ├── App/
│       │   ├── AppDelegate.swift          # 主协调器、程序坞策略与回调接线
│       │   ├── AppIconRenderer.swift      # CoreGraphics 程序化图标绘制器
│       │   ├── LaunchAtLoginManager.swift # SMAppService.mainApp 开机自启管理
│       │   └── MainMenuBuilder.swift      # 前台模式标准 macOS 应用主菜单
│       ├── Core/
│       │   ├── Interaction/
│       │   │   ├── HotkeyManager.swift    # Carbon RegisterEventHotKey 全局快捷键管理
│       │   │   └── TriggerManager.swift   # 多屏悬停与自动收起状态机
│       │   ├── MenuBar/
│       │   │   ├── MenuBarAppDiscovery.swift        # 注册表 + AX 双源发现与宿主合并
│       │   │   ├── MenuBarModels.swift              # 三区枚举、应用条目、触发模式、键码映射
│       │   │   ├── NativeMenuBarAssertionEngine.swift # macOS 27 MenuBarClientCore 动态桥接
│       │   │   └── StatusBarController.swift        # 极简单图标开关、三区策略与多屏投影
│       │   └── System/
│       │       ├── MenuBarSpacingManager.swift      # CFPreferences 间距控制与菜单栏刷新
│       │       ├── PermissionManager.swift          # FDA/AX 实时检测与 tccutil 重置工具
│       │       └── SettingsStore.swift              # UserDefaults + Codable 本地持久化
│       └── UI/
│           ├── Components/
│           │   └── VisualEffectView.swift           # 毛玻璃容器与快捷键录制按钮
│           └── Settings/
│               └── SettingsWindowController.swift   # 5 标签页 SwiftUI NavigationSplitView 界面
├── Tests/
│   └── BarScaleTests/
│       └── BarScaleTests.swift            # 策略计算、多屏投影、宿主合并与状态机单测
├── docs/
│   ├── SPEC.md                            # 技术规范与架构设计文档
│   └── architecture/                      # Archify 交互式 HTML、SVG 与 PNG 架构/工作流图
├── .github/
│   ├── workflows/                         # CI 单测构建与 Universal DMG/ZIP 发布流水线
│   ├── ISSUE_TEMPLATE/                    # Bug 反馈与功能建议表单
│   └── PULL_REQUEST_TEMPLATE.md           # PR 自检清单
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

---

## 文档、贡献与安全

- **技术规范**：阅读 [docs/SPEC.md](docs/SPEC.md) 了解 `MenuBarAgent` Assertion 模型、双源应用发现、多屏命中投影与持久化设计细节。
- **参与贡献**：参阅 [CONTRIBUTING.md](CONTRIBUTING.md) 了解本地开发、Swift 6 并发规范与 PR 提交流程。
- **安全与隐私**：参阅 [SECURITY.md](SECURITY.md) 了解 BarScale 的纯本地隐私模型、权限边界与安全漏洞披露流程。
- **开源协议**：本项目基于 [MIT License](LICENSE) 开源。
