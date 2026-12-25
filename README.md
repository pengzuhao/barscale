# BarScale

> Native macOS menu bar manager built with Swift 6 — zero spacer gaps, zero app-menu overlap, and automatic OS icon recovery.

English | [简体中文](README.zh-CN.md)

[![CI](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml/badge.svg)](https://github.com/pengzuhao/barscale/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pengzuhao/barscale?display_name=tag&style=flat-square)](https://github.com/pengzuhao/barscale/releases)
[![Platform](https://img.shields.io/badge/macOS-15%2B%20(Native%20Engine%2027%2B)-black?style=flat-square)](#quick-start)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue?style=flat-square)](LICENSE)

---

## Why BarScale?

Most macOS menu bar managers hide icons by stretching an invisible `NSStatusItem` spacer across the screen. On notched MacBooks and multi-display setups, that workaround leaves dead gaps, causes `<<` overflow, or collides with the active app's menu items.

**BarScale** takes a clean native approach using pure Swift 6 (`AppKit` + `SwiftUI`) with zero third-party dependencies:

- **Native `MenuBarAgent` Hiding (Zero Spacer Hacks)**: Dynamically bridges macOS 27's `MenuBarClientCore` (`MBAssessmentModeAssertion`) to hide and reflow icons by Bundle ID natively. No blank gaps, no menu collisions, and macOS automatically restores 100% of icons if the app exits or crashes.
- **Single Minimal Toggle Icon**: Keeps only **one** lightweight `<` toggle icon (`BarScale.Toggle`) in the menu bar — no extra divider icons or status text clutter.
- **Visual 3-Zone Drag-and-Drop Board**: Classifies running menu bar apps into **Always Visible**, **Hidden**, and **Always Hidden** zones with instant live updates, search filtering, and automatic Helper-to-Host `.app` merging (e.g., merging Electron Helper processes under their parent app name and icon).
- **Multi-Display Hover, Click & Global Hotkeys**: Projects toggle hit rectangles across built-in notched displays and external monitors, pauses auto-collapse when you click an expanded icon's dropdown menu, and keeps click/hotkey expansions open without snapping shut.
- **Foreground / Background Dock Modes & Spacing Compression**: Switch between Dock-visible (`.regular`) and menu-bar-only (`.accessory`) modes anytime, tune global `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` presets, and launch at login natively via `SMAppService`.

---

## System Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/barscale-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/barscale-architecture.light.png">
  <img alt="BarScale System Architecture" src="docs/architecture/barscale-architecture.light.png" width="100%">
</picture>

> Explore interactively: [Interactive HTML Diagram](docs/architecture/barscale-architecture.html) · Vector SVG: [Light](docs/architecture/barscale-architecture.light.svg) / [Dark](docs/architecture/barscale-architecture.dark.svg)

**At a Glance:**
- **Interaction & Trust Layer**: `SettingsWindowController` (5-tab SwiftUI manager), `TriggerManager` + `HotkeyManager` (multi-display hover state machine + Carbon global hotkeys), and `PermissionManager` (live Full Disk Access / Accessibility status with one-click `tccutil` cache reset).
- **BarScaleCore Runtime**: `AppDelegate` coordinates lifecycle, Dock policy, spacing presets, and login registration; `StatusBarController` owns the single `<` toggle and computes pure 3-zone visibility sets; `MenuBarAppDiscovery` merges system registry plists and live Accessibility scans while deduplicating Helper processes back to their host `.app`.
- **Persistence & macOS Native Layer**: `SettingsStore` persists rules and hotkeys locally in `UserDefaults`, while `NativeMenuBarAssertionEngine` dynamically loads `MenuBarClientCore` via `dlopen` to apply flicker-free assertions directly to `MenuBarAgent` (and soft-degrades safely on macOS 15–26).

---

## Core Workflow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/barscale-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/barscale-workflow.light.png">
  <img alt="BarScale Core Workflow" src="docs/architecture/barscale-workflow.light.png" width="100%">
</picture>

> Explore interactively: [Interactive HTML Workflow](docs/architecture/barscale-workflow.html) · Vector SVG: [Light](docs/architecture/barscale-workflow.light.svg) / [Dark](docs/architecture/barscale-workflow.dark.svg)

1. **Discover & Merge**: `MenuBarAppDiscovery` scans running menu bar apps from macOS registry plists (`com.apple.MenuBar.plist` / `ControlCenter`) and optional `AXExtrasMenuBar`, folding nested Helper processes into their parent `.app`.
2. **Assign 3 Zones**: Drag app rows or click **Keep / Fold / Hide** in the Layout Board to assign apps to **Always Visible**, **Hidden**, or **Always Hidden** — persisted immediately to `SettingsStore`.
3. **Trigger Expand or Collapse**: Hover over `<`, left-click `<`, `Option + Click` `<`, or press a Carbon global hotkey (`⇧⌘B` / `⌥⇧⌘B`) to toggle section visibility.
4. **Compute & Swap Assertion**: `StatusBarController` computes the exact allowed Bundle ID set (or `nil` when nothing needs hiding) and `NativeMenuBarAssertionEngine` activates the new `MBAssessmentModeAssertion` before invalidating the previous one for flicker-free reflow (or soft-degrades cleanly on macOS 15–26).
5. **Smart Auto-Rehide**: `TriggerManager` tracks pointer entry/exit across all displays, pausing hover-collapse while you interact with an app's dropdown menu and collapsing smoothly on leave, outside click, app switch, `Esc`, or idle timeout.

---

## Key Capabilities

### Quick Actions & Shortcuts

| Action | Behavior |
|---|---|
| Hover over `<` icon | Auto-expands **Hidden** zone and smoothly collapses on leave (Hover or Click + Hover mode) |
| Left-click `<` icon | Toggles **Hidden** zone (stays open until toggled, outside click, app switch, `Esc`, or idle) |
| `Option + Left-click` `<` icon | Toggles **Always Hidden** zone (reveals all icons) |
| Right-click `<` icon | Context menu (expand/collapse, trigger mode, spacing presets, Dock toggle, Settings, Quit) |
| `⇧⌘B` *(customizable)* | Global hotkey to toggle **Hidden** zone |
| `⌥⇧⌘B` *(customizable)* | Global hotkey to toggle **Always Hidden** zone |
| `⇧⌘D` *(foreground mode)* | Toggles Dock icon visibility (`.regular` vs `.accessory`) |
| Open Main Window *(optional)* | Customizable global hotkey (`⇧⌘E`, disabled by default) |

### 3-Zone Visibility Policy

| Zone | Default Visibility | Revealed By |
|---|---|---|
| **Always Visible** (`alwaysVisible`) | Shown at all times | Always shown (default for newly launched apps) |
| **Hidden** (`hidden`) | Collapsed by default | Hover `<`, Left-click `<`, or `⇧⌘B` |
| **Always Hidden** (`alwaysHidden`) | Deep-hidden even when **Hidden** is expanded | `Option + Left-click` `<` or `⌥⇧⌘B` |

### Menu Bar Spacing Presets

BarScale manages macOS current-host `NSStatusItemSpacing` (`0–24pt`) and `NSStatusItemSelectionPadding` (`0–20pt`) via `CFPreferences`, with one-click soft refresh of `ControlCenter` and `SystemUIServer`:

| Preset | `NSStatusItemSpacing` | `NSStatusItemSelectionPadding` | Recommended For |
|---|---|---|---|
| **Ultra Compact** | `2 pt` | `2 pt` | Maximum icon density |
| **Compact** | `4 pt` | `4 pt` | Notched MacBook displays |
| **Balanced** | `8 pt` | `6 pt` | Standard external monitors |
| **System Default** | Unset (macOS default) | Unset (macOS default) | Restoring stock spacing |

### System Permissions

BarScale works 100% locally and requires **at least one** discovery permission (monitored live in the **Permissions** tab with one-click System Settings links and `tccutil` cache reset):

1. **Full Disk Access (Recommended)**: Read-only access to macOS menu bar registries (`com.apple.MenuBar.plist` and `group.com.apple.controlcenter.plist`) to accurately discover all running menu bar apps and their order.
2. **Accessibility / Device Control & Data Access (Optional)**: Live `AXExtrasMenuBar` scanning to immediately detect newly launched apps before they are written to the system registry.

---

## Quick Start

### Option 1: Install from GitHub Releases

1. Download the latest **`BarScale-<tag>.dmg`** (or **`.zip`**) from [GitHub Releases](https://github.com/pengzuhao/barscale/releases).
2. Drag **`BarScale.app`** into your `/Applications` folder.
3. Launch BarScale, open the **Permissions** tab, grant **Full Disk Access** (or **Accessibility**), and organize your icons in the **Layout** tab.

> **Gatekeeper note**: Because community builds are ad-hoc signed with a fixed Bundle ID (`designated => identifier "com.barscale.app"`) rather than notarized, macOS may prompt on first launch. Open **System Settings → Privacy & Security** and click **Open Anyway**.

### Option 2: Build & Run from Source

**Prerequisites**: macOS 15+ and Swift 6.0+ (Xcode 16+ or Swift toolchain). The native `MenuBarAgent` hiding engine requires **macOS 27+**; on macOS 15–26 the app compiles, runs, and soft-degrades safely without crashing.

```bash
# Run unit tests (headless-safe, no WindowServer required)
swift test

# Build release binary
swift build -c release
```

Or open `Package.swift` directly in Xcode, select the `BarScale` scheme, and press `⌘R` to run or `⌘U` to test.

---

## Project Structure

```text
openBarscale/
├── Package.swift                          # Swift 6 Package manifest (BarScaleCore + BarScale + Tests)
├── Resources/
│   ├── Info.plist                         # Bundle metadata (com.barscale.app, LSUIElement=true)
│   └── AppIcon.icns                       # Compiled application icon
├── Sources/
│   ├── BarScale/
│   │   └── main.swift                     # NSApplication entry point
│   └── BarScaleCore/
│       ├── App/
│       │   ├── AppDelegate.swift          # App coordinator, Dock activation policy, callback wiring
│       │   ├── AppIconRenderer.swift      # Procedural CoreGraphics application icon renderer
│       │   ├── LaunchAtLoginManager.swift # SMAppService.mainApp login item manager
│       │   └── MainMenuBuilder.swift      # Standard macOS menu bar for foreground Dock mode
│       ├── Core/
│       │   ├── Interaction/
│       │   │   ├── HotkeyManager.swift    # Carbon RegisterEventHotKey global shortcut engine
│       │   │   └── TriggerManager.swift   # Multi-display hover & auto-rehide state machine
│       │   ├── MenuBar/
│       │   │   ├── MenuBarAppDiscovery.swift        # Dual-source plist + AX scanner & host merger
│       │   │   ├── MenuBarModels.swift              # Sections, app entries, trigger modes, keycodes
│       │   │   ├── NativeMenuBarAssertionEngine.swift # macOS 27 MenuBarClientCore dlopen bridge
│       │   │   └── StatusBarController.swift        # Single toggle item, 3-zone policy, hit projection
│       │   └── System/
│       │       ├── MenuBarSpacingManager.swift      # CFPreferences spacing & soft ControlCenter refresh
│       │       ├── PermissionManager.swift          # FDA/AX live checker & tccutil reset helpers
│       │       └── SettingsStore.swift              # UserDefaults + Codable settings persistence
│       └── UI/
│           ├── Components/
│           │   └── VisualEffectView.swift           # NSVisualEffectView & HotkeyRecorderButton
│           └── Settings/
│               └── SettingsWindowController.swift   # 5-tab SwiftUI NavigationSplitView interface
├── Tests/
│   └── BarScaleTests/
│       └── BarScaleTests.swift            # Pure policy, projection, merge & state machine tests
├── docs/
│   ├── SPEC.md                            # Technical specification & architecture reference
│   └── architecture/                      # Archify interactive HTML, SVG & PNG diagrams
├── .github/
│   ├── workflows/                         # CI (swift test/build) & Universal DMG/ZIP Release pipeline
│   ├── ISSUE_TEMPLATE/                    # Bug report & feature request forms
│   └── PULL_REQUEST_TEMPLATE.md           # PR verification checklist
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

---

## Documentation, Contributing & Security

- **Technical Specification**: Read [docs/SPEC.md](docs/SPEC.md) for the full design of the `MenuBarAgent` assertion model, dual-source discovery, multi-display hit projection, and persistence schema.
- **Contributing**: See [CONTRIBUTING.md](CONTRIBUTING.md) for local development workflow, Swift 6 concurrency requirements, and PR guidelines.
- **Security & Privacy**: See [SECURITY.md](SECURITY.md) for BarScale's local-first privacy guarantees, macOS permission scope, and vulnerability reporting process.
- **License**: Released under the [MIT License](LICENSE).
