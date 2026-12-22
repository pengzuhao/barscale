# BarScale

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag)](https://github.com/pengzuhao/barscale/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black.svg)](#系统要求与源码构建)

**BarScale** 是一款**零系统隐私权限**、轻量原生的 macOS 菜单栏图标折叠与空间优化工具，使用纯 Swift 6（AppKit + SwiftUI）构建。下载安装即可使用，无需授予「辅助功能」「屏幕录制」或「输入监控」等敏感系统权限，原生适配 macOS 15 – 27 及刘海屏多显示器环境。

---

## 核心特性

- **开箱即用，零隐私权限**：
  - 完全不索要辅助功能 / 屏幕录制 / 输入监控权限，告别开源应用更新后授权失效与弹窗烦恼。
  - 首次启动自动将主按钮 `<` 停靠在菜单栏右侧（刘海屏同样清晰可见），并将折叠界线 `|` 置于合适位置，打开即生效。
- **原生三区折叠，绝不遮挡应用菜单**：
  - 支持 **常驻区 | 折叠区 | 永久隐藏区** 三段管理（`[永久隐藏区] ⋮ [折叠区] | [常驻区] <`），也可在设置中按需关闭永久隐藏区切回两区。
  - 顶部菜单栏仅使用极简原生模板图标（`<`、`>`、`|`、`⋮`），展开态辅助占位自动隐藏（0px 缝隙），绝不向菜单栏注入大段文字或干扰前台应用菜单。
  - 自适应 macOS 15（单块原生折叠）与 macOS 26/27+（按所有已连显示器最小宽度动态计算 `< 50%` 安全块宽，彻底避免 `MenuBarAgent` 踢出与双屏失效），内置界线顺序实时自检与一键重置保护。
- **多屏精准 Hover / 点击触发**：
  - 自由切换 **仅点击**、**悬停（Hover）**、**点击 + 悬停** 三种模式。
  - 零权限多屏指针命中投影，主屏、外接副屏以及后台状态下均能精准响应悬停展开与移出自动收起；点击折叠区图标下拉菜单时自动暂停移出收起，避免误关菜单。
- **前台 / 后台双模式（支持程序坞显示与隐藏）**：
  - **前台模式**：在程序坞（Dock）显示图标，支持 `⌘Tab` 切换与点击程序坞唤起设置窗口；关闭窗口不退出应用，继续在菜单栏常驻。
  - **后台模式**：一键隐藏程序坞图标，仅保留顶部菜单栏入口，随时可通过右键菜单切回前台显示。
- **系统菜单栏间距压缩**：
  - 内置 `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` 调节（超紧凑 2pt / 紧凑 4pt / 均衡 8pt / 自定义 / 恢复默认），在主窗口与右键菜单均可一键切换，单屏原生多容纳约 40% 图标。
- **全局快捷键 & 开机自启**：
  - 基于 Carbon `RegisterEventHotKey` 的零权限全局快捷键（默认 `⇧⌘B` 切换折叠区，支持自定义录制）与原生 `SMAppService` 登录自启。

---

## 下载与安装

1. 前往 [GitHub Releases](https://github.com/pengzuhao/barscale/releases) 下载最新版本的 **`BarScale.dmg`**（或 `BarScale.zip`）。
2. 双击打开并将 **`BarScale.app`** 拖入 `应用程序（Applications）` 文件夹。
3. 直接打开使用——**无需授予任何系统隐私权限**。

> 首次打开未公证的开源应用时，若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」底部点击「仍要打开」。

---

## 快捷操作一览

| 操作 | 效果 |
|---|---|
| 鼠标悬停在 `<` 图标上 | 自动展开折叠区，移离菜单栏平滑收起（悬停或混合模式） |
| 左键点击 `<` 图标 | 展开 / 收起折叠区 |
| `Option + 左键` 点击 `<` 图标 | 展开 / 收起永久隐藏区（`⋮` 左侧图标） |
| 按住 `⌘` 拖动 `|` / `⋮` 或其他图标 | 自由调整各分区图标归属 |
| 右键点击 `<` 图标 | 快捷菜单（展开/收起、切换点击/悬停、间距预设、程序坞显示/隐藏、重置界线、打开设置） |
| `⇧⌘B`（可自定义） | 全局展开 / 收起折叠区 |
| `⇧⌘D`（前台模式） | 切换程序坞图标显示 / 隐藏 |

---

## 系统要求与源码构建

- **系统要求**：macOS 15（Sequoia）及以上（Universal 二进制，原生支持 Apple Silicon 与 Intel，已实测适配 macOS 27）。
- **源码构建**：使用 Xcode 直接打开 `Package.swift` 按 `⌘R` 运行，或执行：

```bash
swift test
swift build -c release
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
