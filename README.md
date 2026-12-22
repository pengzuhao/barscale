# BarScale

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag)](https://github.com/pengzuhao/barscale/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black.svg)](#系统要求与源码构建)

**BarScale** 是一款轻量原生的 macOS 菜单栏图标管理与折叠工具，使用纯 Swift 6（AppKit + SwiftUI）构建。它彻底抛弃传统的 `NSStatusItem.length` 空白占位块投机做法，采用 **macOS 27 系统原生 `MenuBarAgent` 显隐引擎 + 授权扫描 + 可视化三区拖拽管理**，实现零空白缝隙、零遮挡前台应用菜单的原生折叠体验。

---

## 核心特性

- **系统原生按应用显隐（非占位块投机）**：
  - 在 macOS 27+ 上通过 `MenuBarClientCore` 原生机制按 Bundle ID 控制菜单栏显隐，由 `MenuBarAgent` 原生隐藏与重排图标，**零空白空洞、零 `<<` 溢出、绝不遮挡前台软件菜单**。
  - 基于系统 Assertion 机制：退出应用或异常终止时 macOS 自动 100% 恢复全部菜单栏图标。
  - 顶部菜单栏仅常驻 **1 个极简 `<` 主开关图标**，不再往菜单栏塞任何分隔符或提示文字。
- **可视化三区拖拽管理（常驻区 / 折叠区 / 永久隐藏区）**：
  - 授权后自动扫描当前运行中的菜单栏应用（自动将 Helper 进程还原为宿主应用名称与图标，支持搜索筛选）。
  - 在主窗口内直接**拖拽卡片**或点击**「常驻 / 折叠 / 隐藏」**按钮即可实时在顶部菜单栏生效。
  - **永久隐藏区**：日常展开折叠区时仍保持隐藏，仅在 `Option + 左键` 点击 `<` 或按下快捷键（默认 `⌥⇧⌘B`）时展开。
- **多屏精准 Hover / 点击触发**：
  - 自由选择 **仅点击**、**悬停（Hover）**、**点击 + 悬停** 三种模式。
  - 支持主屏（刘海屏）与外接副屏双屏坐标投影，后台运行同样灵敏；点开折叠图标的下拉菜单时自动暂停移出收起。
- **前台 / 后台双模式（程序坞显示与隐藏）**：
  - **前台模式**：在程序坞（Dock）显示图标，支持 `⌘Tab` 切换与点击程序坞唤起主窗口；关闭窗口不退出应用，继续在顶部菜单栏运行。
  - **后台模式**：一键隐藏程序坞图标，仅保留顶部菜单栏极简入口，随时可通过右键菜单切回前台。
- **系统菜单栏间距压缩 & 全局快捷键**：
  - 内置 `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` 预设（超紧凑 2pt / 紧凑 4pt / 均衡 8pt / 恢复默认），缓解刘海屏图标过多问题。
  - 基于 Carbon `RegisterEventHotKey` 的全局快捷键（默认 `⇧⌘B` 折叠区、`⌥⇧⌘B` 永久隐藏区）与原生 `SMAppService` 登录自启。

---

## 系统权限说明

BarScale 需要授予以下系统权限之一（在「权限状态」页可一键跳转系统设置，状态实时自动更新）：

1. **完全磁盘访问权限（推荐）**：用于读取 macOS 系统菜单栏注册表（`com.apple.MenuBar.plist` 与 `ControlCenter`），精准识别全部运行中菜单栏应用及顺序。
2. **设备控制和数据访问 / 辅助功能（Accessibility）**：用于通过 `AXExtrasMenuBar` 实时扫描当前菜单栏附加项，补充发现尚未写入系统注册表的新启动应用。

---

## 下载与安装

1. 前往 [GitHub Releases](https://github.com/pengzuhao/barscale/releases) 下载最新版本的 **`BarScale.dmg`**（或 `BarScale.zip`）。
2. 双击打开并将 **`BarScale.app`** 拖入 `应用程序（Applications）` 文件夹。
3. 打开 BarScale，在「权限状态」页授予**完全磁盘访问权限**（或辅助功能），返回「图标布局」即可拖拽管理全部图标。

> 首次打开未公证的开源应用时，若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」底部点击「仍要打开」。

---

## 快捷操作一览

| 操作 | 效果 |
|---|---|
| 鼠标悬停在 `<` 图标上 | 自动展开折叠区，移离菜单栏平滑收起（悬停或混合模式） |
| 左键点击 `<` 图标 | 展开 / 收起折叠区 |
| `Option + 左键` 点击 `<` 图标 | 展开 / 收起永久隐藏区 |
| 右键点击 `<` 图标 | 快捷菜单（展开/收起、切换点击/悬停、间距预设、程序坞显示/隐藏、打开主窗口） |
| `⇧⌘B`（可自定义） | 全局展开 / 收起折叠区 |
| `⌥⇧⌘B`（可自定义） | 全局展开 / 收起永久隐藏区 |
| `⇧⌘D`（前台模式） | 切换程序坞图标显示 / 隐藏 |

---

## 系统要求与源码构建

- **系统要求**：macOS 15+ 编译运行，原生按应用显隐引擎需 macOS 27+（Universal 二进制，原生支持 Apple Silicon 与 Intel）。
- **源码构建**：使用 Xcode 直接打开 `Package.swift` 按 `⌘R` 运行，或执行：

```bash
swift test
swift build -c release
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
