# BarScale

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag)](https://github.com/pengzuhao/barscale/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black.svg)](#系统要求与源码构建)

**BarScale** 是一款**零系统隐私权限**、轻量原生的 macOS 菜单栏图标折叠与空间优化工具，使用纯 Swift 6（AppKit + SwiftUI）构建，下载打开即用，绝不索要辅助功能或屏幕录制权限。

---

## 核心特性

- **零权限，打开即用**：完全不请求「辅助功能」「屏幕录制」「输入监控」等任何敏感隐私权限，原生兼容 macOS 15 – 27，彻底告别系统权限弹窗与升级授权失效。
- **前台 / 后台双模式（支持程序坞显示与隐藏）**：
  - **前台模式**：在程序坞（Dock）显示 BarScale 图标，支持 `⌘Tab` 切换与点击程序坞唤起主窗口；关闭窗口不退出应用，自动保持菜单栏常驻。
  - **后台模式**：一键隐藏程序坞图标，仅保留顶部菜单栏极简入口，零打扰；随时可右键菜单栏图标切回前台显示。
- **自由选择触发展开方式（Hover / 点击）**：
  - 支持一键切换 **仅点击**、**悬停（Hover）**、**点击 + 悬停**。
  - 悬停模式采用原生 `NSTrackingArea`（空闲零轮询、零权限），内置防误触延迟与移离菜单栏平滑自动收起。
- **三区折叠 + 编辑布局模式**：
  - **常驻区 | 折叠区 | 永久隐藏区** 三段管理（支持按需在设置中关闭永久隐藏区切回两区）；采用每区 2 块动态 `47%` 屏宽机制，适配 macOS 27 `MenuBarAgent` 单项 50% 屏宽上限，展开紧凑无多余空白缝，折叠 0ms 瞬时收起无半截断层。
  - 内置 **「编辑布局模式」**：一键在顶部菜单栏亮出清晰文字 **`◀ 折叠区 |`** 与 **`◀ 永久隐藏 |`**，按住 `⌘` 直接在菜单栏拖动任意图标即可完成归类；支持一键重置界线位置。
- **系统菜单栏间距压缩**：
  - 内置 `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` 调节（紧凑/均衡/自定义/恢复默认），单屏原生多容纳约 40% 图标，直接缓解刘海屏图标溢出问题。
- **全局快捷键 & 开机自启**：
  - 支持自定义全局快捷键（默认 `⇧⌘B` 切换折叠区）与原生 `SMAppService` 开机自启。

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
| 左键点击菜单栏 BarScale 图标 | 展开 / 收起折叠区（点击或混合模式） |
| 鼠标悬停在 BarScale 图标上 | 自动展开折叠区，移离菜单栏自动收起（悬停或混合模式） |
| `Option + 左键` 点击 BarScale 图标 | 展开 / 收起永久隐藏区 |
| 右键点击 BarScale 图标 | 快捷菜单（切换点击/悬停、开启编辑布局模式、显示/隐藏程序坞图标、打开主窗口） |
| `⇧⌘B`（可自定义） | 全局展开 / 收起折叠区 |
| `⇧⌘D`（前台模式） | 切换程序坞图标显示 / 隐藏 |

---

## 系统要求与源码构建

- **系统要求**：macOS 15（Sequoia）及以上（Universal 二进制，原生支持 Apple Silicon 与 Intel，已实测适配 macOS 27）。
- **源码构建**：使用 Xcode 直接打开 `Package.swift` 按 `⌘R` 运行，或运行 `swift test` / `swift build`。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
