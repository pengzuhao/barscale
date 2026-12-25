# BarScale Technical Specification

This document describes the architecture, native macOS integration model, permission boundaries, interaction state machines, persistence schema, and verification strategy of **BarScale** (`com.barscale.app`).

---

## 1. Overview & Design Goals

**BarScale** is a native macOS menu bar icon manager written in **Swift 6.0** using only Apple system frameworks (`AppKit`, `SwiftUI`, `Carbon`, `ServiceManagement`, `CoreGraphics`, `ApplicationServices`, `Combine`). It has zero external Swift package dependencies.

### Core Design Principles
1. **No Spacer-Item Hacks**: Rejects stretching invisible `NSStatusItem.length` blocks to push icons off-screen, eliminating dead horizontal gaps, `<<` overflow artifacts, and collisions with the foreground application's menu bar.
2. **OS-Enforced Crash Safety**: Relies on macOS 27's assertion lifecycle (`MBAssessmentModeAssertion`) so that terminating or crashing BarScale immediately restores 100% of menu bar icons without cleanup scripts.
3. **Minimal Menu Bar Footprint**: Keeps only one square toggle item (`BarScale.Toggle`) in the menu bar — no divider status items or text badges.
4. **Strict Swift 6 Concurrency**: UI, coordinators, and AppKit controllers are `@MainActor`-isolated; pure policy, geometry projection, host-bundle resolution, and preference-clamping functions are `nonisolated` for deterministic headless unit testing.
5. **Graceful OS Degradation**: Targets `.macOS(.v15)` for compilation and Universal (`arm64` + `x86_64`) distribution while probing `MenuBarClientCore` dynamically at runtime so macOS 15–26 runs without crashes.

---

## 2. Architecture & Module Map

`Package.swift` defines two products — the `BarScaleCore` library target and the `BarScale` executable target — plus `BarScaleTests`:

| Module / File | Responsibility |
|---|---|
| `Sources/BarScale/main.swift` | Bootstraps `NSApplication.shared`, attaches `AppDelegate`, and runs the AppKit event loop. |
| `Sources/BarScaleCore/App/AppDelegate.swift` | Top-level `@MainActor` coordinator. Wires callbacks between `MenuBarAppDiscovery`, `StatusBarController`, `TriggerManager`, `HotkeyManager`, and `SettingsWindowController`; manages `.regular` / `.accessory` Dock activation policy and clean shutdown. |
| `Sources/BarScaleCore/App/MainMenuBuilder.swift` | Installs standard macOS Application (`⌘,`, `⇧⌘D`, `⌘H`, `⌘Q`), Edit (`⌘Z/X/C/V/A`), and Window (`⌘W`, `⌘M`) menus when running in foreground Dock mode. |
| `Sources/BarScaleCore/App/LaunchAtLoginManager.swift` | Wraps `SMAppService.mainApp` registration/unregistration and publishes live login status. |
| `Sources/BarScaleCore/App/AppIconRenderer.swift` | Procedural `CoreGraphics` icon renderer (`128/256/512px`) used as a runtime fallback when `CFBundleIconFile` is absent (e.g., `swift run`). |
| `Sources/BarScaleCore/Core/MenuBar/MenuBarModels.swift` | Defines `MenuBarSection`, `MenuBarAppEntry`, `ExpandTriggerMode`, `ToggleIconStyle`, `HotkeyBinding`, and `KeyCodeMapper`. |
| `Sources/BarScaleCore/Core/MenuBar/NativeMenuBarAssertionEngine.swift` | Dynamic `dlopen` bridge to macOS 27 `MenuBarClientCore` (`MBAssessmentModeAssertion` / `MBAssessmentModeConfiguration`). |
| `Sources/BarScaleCore/Core/MenuBar/MenuBarAppDiscovery.swift` | Dual-source running menu bar app scanner (system registry plists + `AXExtrasMenuBar`), workspace lifecycle observer, and Helper-to-Host `.app` deduplicator. |
| `Sources/BarScaleCore/Core/MenuBar/StatusBarController.swift` | Owns the single `NSStatusItem` toggle, computes 3-zone visibility policy, projects multi-display hit rectangles, and presents the right-click context menu. |
| `Sources/BarScaleCore/Core/Interaction/TriggerManager.swift` | Multi-display hover detection and auto-rehide state machine, decoupled via `TriggerPointerTarget`. |
| `Sources/BarScaleCore/Core/Interaction/HotkeyManager.swift` | Carbon `RegisterEventHotKey` global shortcut engine (signature `BSCL` / `0x4253434C`). |
| `Sources/BarScaleCore/Core/System/SettingsStore.swift` | `ObservableObject` persistence layer backed by `UserDefaults` and JSON `Codable` encoding. |
| `Sources/BarScaleCore/Core/System/PermissionManager.swift` | Probes Full Disk Access & Accessibility status, runs 1.2s live polling while Settings is open, and provides one-click `tccutil reset` recovery. |
| `Sources/BarScaleCore/Core/System/MenuBarSpacingManager.swift` | Reads/writes current-host `NSStatusItemSpacing` & `NSStatusItemSelectionPadding` via `CFPreferences` and performs gentle `ControlCenter`/`SystemUIServer` restarts. |
| `Sources/BarScaleCore/UI/Settings/SettingsWindowController.swift` | 5-tab SwiftUI `NavigationSplitView` window (`Layout`, `General`, `Spacing`, `Hotkeys`, `Permissions`) with drag-and-drop zone cards. |
| `Sources/BarScaleCore/UI/Components/VisualEffectView.swift` | `NativeVisualEffectView` (`NSVisualEffectView` wrapper) and `HotkeyRecorderButton` (`NSView` first-responder key capture). |

---

## 3. macOS 27 `MenuBarAgent` Assertion Model

### 3.1 Dynamic Framework Probing (`NativeMenuBarAssertionEngine`)
- Opens `/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore` lazily via `dlopen(..., RTLD_LAZY)`.
- Checks `isSupported` by confirming both `MBAssessmentModeAssertion` and `MBAssessmentModeConfiguration` exist via `NSClassFromString`.
- Resolves Objective-C IMPs dynamically (`initWithAllowedSystemItems:allowedBundleIdentifiers:` and `activateWithConfiguration:completionHandler:`) with typed C function pointers.
- Always permits all built-in macOS system items (`0...64` as `NSNumber` array) so Clock, Control Center, Battery, Wi-Fi, Bluetooth, Sound, and Spotlight remain untouched.

### 3.2 Flicker-Free Assertion Swapping
- Tracks `lastAppliedBundleSet: Set<String>?` to skip redundant updates when visibility state has not changed.
- Increments a monotonic `generation: UInt64` counter on each update to discard stale async completion callbacks.
- **Activate-before-invalidate**: Creates and activates `nextAssertion` first; only after `completionHandler` succeeds on the matching `generation` does it store `nextAssertion` and call `invalidate` on `previousAssertion`. If superseded or errored, `nextAssertion` is invalidated immediately.
- Calling `applyAllowedBundles(nil)` or `restoreAll()` invalidates the active assertion completely, restoring stock menu bar state with zero ongoing overhead.

### 3.3 Pure 3-Zone Visibility Policy (`StatusBarController.computeAllowedBundleIdentifiers`)

Given the current set of running application Bundle IDs, BarScale's own Bundle ID (`com.barscale.app`), the `hidden` and `alwaysHidden` sets, and expansion booleans:

1. **Always-Hidden Expanded (`isAlwaysHiddenExpanded == true`)**: Returns `nil` → releases assertion and displays all icons.
2. **Hidden Expanded (`isHiddenExpanded == true`)**: `bundlesToHide = alwaysHiddenBundles`.
3. **Collapsed (`!isHiddenExpanded && !isAlwaysHiddenExpanded`)**: `bundlesToHide = hiddenBundles ∪ alwaysHiddenBundles`.
4. **Zero-Overhead Short-Circuit**: If `bundlesToHide.isEmpty`, returns `nil` (no assertion held).
5. **Self-Protection Guarantee**: Computes `(runningBundleIDs ∪ {ownBundleID}) \ bundlesToHide ∪ {ownBundleID}` so BarScale's own toggle icon is never hidden and newly launched unclassified apps remain visible by default.

---

## 4. Permissions & Dual-Source Discovery

### 4.1 Permission Management (`PermissionManager`)
- **Full Disk Access (Recommended)**: Probed read-only (`checkFullDiskAccess()`) by checking readability and opening a `FileHandle` against:
  1. `~/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist`
  2. `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist`
  3. `~/Library/Safari/Bookmarks.plist` (fallback)
- **Accessibility / Device Control & Data Access (Optional)**: Checked via `AXIsProcessTrusted()`. On macOS 27+, the UI label adapts to match Apple's updated privacy pane name (`设备控制和数据访问（辅助功能）`).
- **Live Monitoring**: When the Settings window is open, a 1.2-second `RunLoop.main` timer refreshes both flags and automatically triggers `MenuBarAppDiscovery.scanNow()` when either permission flips to granted. The timer stops immediately on `windowWillClose`.
- **Stale TCC Cache Recovery**: Includes explicit user-triggered helpers invoking `/usr/bin/tccutil reset Accessibility <bundleID>` and `/usr/bin/tccutil reset SystemPolicyAllFiles <bundleID>` before opening the corresponding System Settings URL (`x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility` or `Privacy_AllFiles`). Release builds sign with `-r='designated => identifier "com.barscale.app"'` so upgrades preserve TCC grants across binary hash changes.

### 4.2 Dual-Source App Discovery & Host Deduplication (`MenuBarAppDiscovery`)
1. **Source 1 — System Menu Bar Registry**:
   - Reads `TrailingItemPreferredPositions` from `com.apple.MenuBar.plist`, extracting keys prefixed with `status:<bundleID>::` and filtering out negative stale positions (`pos > 0`).
   - Reads `trackedApplications` binary plist data from `group.com.apple.controlcenter.plist` to collect registered `bundle._0` and `location.bundle._0` identifiers.
2. **Source 2 — Live Accessibility Scan (`AXExtrasMenuBar`)**:
   - When `isAccessibilityGranted` is true, queries `kAXExtrasMenuBarAttribute` → `kAXChildrenAttribute` → `kAXPositionAttribute` for each running process, capturing the minimum X coordinate and converting it to a descending order score (`max(0, 4000 - axX)`).
3. **Exclusion & Optional System Items**:
   - Permanently excludes BarScale itself and core OS shell daemons (`com.apple.MenuBarAgent`, `com.apple.controlcenter`, `com.apple.loginwindow`, `com.apple.WindowManager`, `com.apple.dock`, `com.apple.dock.extra`, `com.apple.notificationcenterui`, `com.apple.finder`).
   - Exposes optional system extras with friendly names (`com.apple.TextInputMenuAgent`, `com.apple.systemuiserver`, `com.apple.campo`, `com.apple.Siri`), defaulting them to `.alwaysVisible`.
4. **Helper-to-Host `.app` Resolution & Deduplication**:
   - `enclosingHostAppURL(for:)` walks path components to find the outermost `.app` bundle (e.g., `/Applications/Lark.app/Contents/Frameworks/Lark Helper.app` → `/Applications/Lark.app`), resolving display name and app icon from the host bundle.
   - `deduplicateByHostApp(_:)` groups non-system entries sharing the same outer `.app` path into a single `MenuBarAppEntry`, keeping the lowest `menuBarOrder` as primary while storing all associated Bundle IDs in `managedBundleIdentifiers`. Moving the card updates all managed Bundle IDs atomically.
5. **Lifecycle Observers**: Subscribes to `NSWorkspace.didLaunchApplicationNotification` (with an 800ms delay for `NSStatusItem` registration) and `NSWorkspace.didTerminateApplicationNotification`, notifying `StatusBarController.refreshVisibilityPolicy()`.

---

## 5. Multi-Display Hover, Click & Hotkey Interaction

### 5.1 Single Toggle Status Item (`StatusBarController`)
- Creates one `NSStatusItem` with `NSStatusItem.squareLength`, `autosaveName = "BarScale.Toggle"`, and default preferred position `240` (written only if unset).
- Explicitly sets `button.toolTip = nil` to prevent AppKit's `NSToolTipManager` from stranding tooltips mid-screen when menu bar reflow shifts `NSStatusBarWindow`.
- Supports 4 SF Symbol styles (`chevron`, `dot`, `slash`, `bar`), each with distinct collapsed/expanded template symbols.
- Handles left-click (toggle **Hidden**), `Option + left-click` (toggle **Always Hidden**), and right-click (on-demand `NSMenu` attached and cleared cleanly around `button.performClick(nil)`).

### 5.2 Multi-Display Hit Projection
- `menuBarHeight(frame:visibleFrame:)` computes `max(34, frame.maxY - visibleFrame.maxY)` so secondary displays where `visibleFrame.maxY == frame.maxY` still have an accurate menu bar strip height.
- `projectedToggleHitRects` computes `rightOffset = hostScreenFrame.maxX - toggleFrame.maxX` and projects an interactive hit rectangle (`width = max(22, toggleFrame.width) + horizontalPadding * 2`, default padding `8pt`) onto every attached `NSScreen`.
- `isPointInAnyMenuBarStrip` checks horizontal screen bounds and a vertical grace band (`verticalGrace = 10pt` below the menu bar) across all displays.

### 5.3 Hover & Auto-Rehide State Machine (`TriggerManager`)
- Decoupled from `StatusBarController` via `@MainActor public protocol TriggerPointerTarget`, allowing full deterministic testing in headless CI with mock coordinates and timestamps.
- Monitors global/local `.mouseMoved`, global `.leftMouseDown`/`.rightMouseDown`, local `.keyDown` (`Esc`, keyCode `53`), `NSWorkspace.didActivateApplicationNotification`, plus an 80ms `RunLoop.main` poll timer active only while hover tracking is required.
- Ignores hover transitions while any mouse button is held (`pressedButtons != 0`).
- **Source-Aware Collapse Semantics (`ExpandSource`: `.hover`, `.click`, `.hotkey`)**:
  - **Hover expand (`.hover`)**: Collapses after `hoverLeaveHideDelaySeconds` (clamped `>= 0.15s`) once cursor exits the menu bar strip.
  - **Click / Hotkey expand (`.click` / `.hotkey`)**: Never snaps shut immediately when the pointer is outside the menu bar (even in pure `.hover` mode). Only enables hover-leave collapse if the user is in `.hover` mode *and* actually moved the cursor into the menu bar strip after expanding (`cursorVisitedMenuBarSinceExpand == true`).
  - **Dropdown Menu Protection**: Clicking inside any menu bar strip sets `clickedInsideMenuBarSinceExpand = true`, pausing hover-leave auto-collapse so users can navigate third-party status menus comfortably, while resetting the idle rehide timer.
  - **Explicit Dismissals**: Outside click (`rehideOnOutsideClick`), foreground app switch (`rehideOnAppSwitch`), `Esc` key, or idle timer (`autoRehideEnabled`, delay clamped `>= 1.5s`, deferred if pointer is in the menu bar or a button is pressed).

### 5.4 Global Hotkeys (`HotkeyManager` & `HotkeyRecorderButton`)
- Registers up to 3 global shortcuts with Carbon `RegisterEventHotKey` (`signature = 0x4253434C` `'BSCL'`):
  - `toggleHidden` (ID `1`, default `⇧⌘B`, keyCode `11`, modifiers `0x0300`, enabled)
  - `toggleAlwaysHidden` (ID `2`, default `⌥⇧⌘B`, keyCode `11`, modifiers `0x0B00`, enabled)
  - `openMainWindow` (ID `3`, default `⇧⌘E`, keyCode `14`, modifiers `0x0300`, disabled)
- Debounces setting edits by `100ms` before unregistering and re-registering active hotkeys.
- `HotkeyRecorderButton` captures key presses via a first-responder `NSView`, cancels on `Esc` (keyCode `53`), and requires at least one modifier key (`⌘`, `⌥`, `⇧`, or `⌃`).

---

## 6. Data Persistence & System Utilities

### 6.1 `SettingsStore` (`UserDefaults.standard`)

| Key | Type / Encoding | Default |
|---|---|---|
| `barscale.showInDock` | `Bool` | `true` (foreground `.regular` mode) |
| `barscale.expandTriggerMode` | `String` (`click` / `hover` / `clickAndHover`) | `clickAndHover` |
| `barscale.toggleIconStyle` | `String` (`chevron` / `dot` / `slash` / `bar`) | `chevron` |
| `barscale.hoverDelaySeconds` | `Double` | `0.15` |
| `barscale.hoverLeaveHideDelaySeconds` | `Double` | `0.45` |
| `barscale.autoRehideEnabled` | `Bool` | `true` |
| `barscale.autoRehideDelaySeconds` | `Double` | `6.0` |
| `barscale.rehideOnOutsideClick` | `Bool` | `true` |
| `barscale.rehideOnAppSwitch` | `Bool` | `true` |
| `barscale.sectionAssignments` | JSON `[String: MenuBarSection]` | `{}` (unlisted apps default to `.alwaysVisible`) |
| `barscale.hotkey.toggleHidden` | JSON `HotkeyBinding` | `⇧⌘B` (enabled) |
| `barscale.hotkey.toggleAlwaysHidden` | JSON `HotkeyBinding` | `⌥⇧⌘B` (enabled) |
| `barscale.hotkey.openMainWindow` | JSON `HotkeyBinding` | `⇧⌘E` (disabled) |

Entries moved back to `.alwaysVisible` are removed from `sectionAssignments` to keep stored preferences minimal.

### 6.2 Menu Bar Spacing (`MenuBarSpacingManager`)
- Reads and writes `NSStatusItemSpacing` (clamped `0...24`) and `NSStatusItemSelectionPadding` (clamped `0...20`) in `(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)` and synchronizes immediately.
- Passing `.systemDefault` writes `nil` to remove custom overrides.
- `refreshSystemMenuBar()` calls `terminate()` on running `com.apple.controlcenter` and `com.apple.systemuiserver` instances so `launchd` relaunches them within ~1 second with the updated spacing.

---

## 7. Build, Packaging & Test Verification

### 7.1 Local Build & Headless Unit Tests
```bash
swift test
swift build -c release
```

`Tests/BarScaleTests/BarScaleTests.swift` runs completely headlessly (no WindowServer or permissions required) and covers:
- `ExpandTriggerMode` capability flags and `ToggleIconStyle` distinct symbol mapping.
- `HotkeyBinding` modifier/keyCode formatting (`⇧⌘B`, `⌥⇧⌘B`, disabled state).
- `MenuBarSpacingManager` clamping bounds and preset values.
- `SettingsStore` round-trip persistence in isolated ephemeral `UserDefaults` suites.
- `StatusBarController.computeAllowedBundleIdentifiers` across collapsed, hidden-expanded, always-hidden-expanded, and empty-rule states.
- `MenuBarAppDiscovery.enclosingHostAppURL` and `deduplicateByHostApp` multi-process merging + multi-bundle section assignment.
- `AppIconRenderer.renderCGImage` pixel output verification.
- Multi-display `projectedToggleHitRects` and `isPointInAnyMenuBarStrip` geometry (including secondary monitors with equal `visibleFrame.maxY`).
- `TriggerManager` end-to-end hover enter/leave, hotkey anti-snap-shut, post-visit hover leave, and click-only suppression state machine.

### 7.2 CI & Release Pipeline
- **CI (`.github/workflows/ci.yml`)**: Runs `swift test` and `swift build -c release` on `macos-15` for pushes and pull requests to `main`.
- **Release (`.github/workflows/release.yml`)**: Triggered by `v*` tags or manual dispatch on `macos-15`. Runs `swift test`, compiles a Universal binary (`--arch arm64 --arch x86_64`), assembles `BarScale.app`, updates `CFBundleShortVersionString`, applies ad-hoc designated signing (`codesign --force --deep --sign - -r='designated => identifier "com.barscale.app"'`), packages compressed `.dmg` and `.zip` archives with `SHA256SUMS.txt`, and publishes to GitHub Releases.
