# BarScale

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag)](https://github.com/pengzuhao/barscale/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black.svg)](#系统要求)

**BarScale** 是一款轻量、原生的 macOS 菜单栏图标折叠与溢出管理工具，使用纯 Swift 6（AppKit + SwiftUI）开发，零第三方重依赖，彻底解决菜单栏图标过多、被刘海遮挡无法正常展示的问题。

---

## 核心特性

- **前台 / 后台双运行模式（程序坞显示与隐藏）**
  - **前台模式**：在程序坞（Dock）显示 BarScale 图标，支持 `⌘Tab` 切换、点击程序坞快速唤起主控制窗口；关闭窗口不会退出应用，自动保持菜单栏后台运行。
  - **后台模式**：一键隐藏程序坞图标，仅在顶部菜单栏安静常驻，零打扰；随时可在菜单栏右键或主窗口一键切回。
- **灵活选择触发展开方式（Hover / 点击）**
  - 支持在设置或菜单栏右键菜单中自由切换：**仅点击**、**悬停（Hover）**、**点击 + 悬停**。
  - 悬停模式内置防误触延迟与「菜单栏 → 悬浮栏」滑动衔接走廊，光标移出后平滑自动收起。
- **三区分组管理**
  - **常驻区**：始终显示在菜单栏右侧。
  - **折叠区**：日常收起，按需一键或悬停展开。
  - **永久隐藏区**：收纳几乎不点但又关不掉的后台图标，按住 `Option + 点击` 或通过快速搜索调用。
- **智能自适应「第二行悬浮栏」**
  - 自动测算当前屏刘海（`auxiliaryTopRightArea`）与左侧应用菜单宽度：空间够用时在主菜单栏原地展开；放不下时自动在菜单栏正下方弹出原生毛玻璃第二行悬浮栏（超宽自动多行折行），完整展示全部图标并支持左右键代理点击。
- **双轨编排 + 间距压缩 + 快速搜索**
  - 支持系统原生 `⌘ + 拖拽` 与主窗口内三栏可视化拖拽整理图标归属。
  - 内置系统菜单栏图标间距压缩调节（`NSStatusItemSpacing` / `NSStatusItemSelectionPadding`），支持紧凑/均衡预设与一键恢复系统默认。
  - 全局快捷键（默认 `⇧⌘B` 切换折叠区、`⇧⌘K` 快速搜索任意菜单栏图标并回车直达点击）。

---

## 下载与安装

1. 前往 [GitHub Releases](https://github.com/pengzuhao/barscale/releases) 下载最新版本的 **`BarScale.dmg`**（或 `BarScale.zip`）。
2. 双击打开并将 **`BarScale.app`** 拖入 `应用程序（Applications）` 文件夹。
3. 打开 BarScale 即可使用；如需开机自启，在主窗口「通用」页勾选「登录时自动启动 BarScale」。

> 首次打开未公证的开源应用时，若 macOS 提示来自未识别开发者，请在「系统设置 → 隐私与安全性」底部点击「仍要打开」。

---

## 权限说明与隐私承诺

BarScale 采用**分层权限 + 平滑降级**设计，全部逻辑在本地运行，不联网、不收集任何数据：

| 权限级别 | 可用功能 |
|---|---|
| **零权限（开箱即用）** | 三区分隔符折叠与原地展开、原生 `⌘+拖拽`、程序坞显示/隐藏切换、系统菜单栏间距压缩、开机自启 |
| **+ 辅助功能（Accessibility）** | 悬浮栏点击代理、主窗口三栏可视化拖拽重排、完整扫描全部菜单栏项、无刘海屏应用菜单边界测算 |
| **+ 屏幕录制（Screen Recording）** | 通过 macOS 原生 `ScreenCaptureKit` 截取折叠区图标实时画面展示在第二行悬浮栏与快速搜索中 |

---

## 快捷操作一览

| 操作 | 效果 |
|---|---|
| 左键点击菜单栏 BarScale 图标 | 展开 / 收起折叠区（点击或混合模式） |
| 鼠标悬停在 BarScale 图标上 | 自动展开折叠区，移开自动收起（悬停或混合模式） |
| `Option + 左键` 点击 BarScale 图标 | 展开 / 收起永久隐藏区 |
| 右键点击 BarScale 图标 | 打开快捷菜单（切换点击/悬停模式、显示/隐藏程序坞图标、打开主窗口） |
| `⇧⌘B`（可自定义） | 全局展开 / 收起折叠区 |
| `⇧⌘K`（可自定义） | 唤起菜单栏图标快速搜索框 |

---

## 系统要求与源码构建

- **系统要求**：macOS 15（Sequoia）及以上（原生支持 Apple Silicon 与 Intel，已适配 macOS 26 / 27 `MenuBarAgent`）。
- **源码构建**：使用 Xcode 直接打开 `Package.swift` 按 `⌘R` 运行，或运行 `swift test` / `swift build`。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
