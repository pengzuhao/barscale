import CoreGraphics
import Foundation
import XCTest
@testable import BarScaleCore

final class BarScaleTests: XCTestCase {

    func testExpandTriggerModeCapabilities() {
        XCTAssertTrue(ExpandTriggerMode.click.supportsClick)
        XCTAssertFalse(ExpandTriggerMode.click.supportsHover)

        XCTAssertFalse(ExpandTriggerMode.hover.supportsClick)
        XCTAssertTrue(ExpandTriggerMode.hover.supportsHover)

        XCTAssertTrue(ExpandTriggerMode.clickAndHover.supportsClick)
        XCTAssertTrue(ExpandTriggerMode.clickAndHover.supportsHover)
    }

    func testToggleIconStyleSymbolsDifferBetweenStates() {
        for style in ToggleIconStyle.allCases {
            XCTAssertNotEqual(
                style.symbolName(isExpanded: false),
                style.symbolName(isExpanded: true)
            )
        }
    }

    func testHotkeyDisplayFormatting() {
        let binding = HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: true)
        XCTAssertEqual(binding.displayString, "⇧⌘B")

        let alwaysBinding = HotkeyBinding(keyCode: 11, carbonModifiers: 0x0B00, isEnabled: true)
        XCTAssertEqual(alwaysBinding.displayString, "⌥⇧⌘B")

        let disabled = HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: false)
        XCTAssertEqual(disabled.displayString, "未启用")
    }

    func testSpacingClampingAndPresets() {
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(-5), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(99), 24)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(-1), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(50), 20)

        XCTAssertEqual(MenuBarSpacingConfiguration.ultraCompact.itemSpacing, 2)
        XCTAssertEqual(MenuBarSpacingConfiguration.compact.itemSpacing, 4)
        XCTAssertEqual(MenuBarSpacingConfiguration.balanced.itemSpacing, 8)
        XCTAssertNil(MenuBarSpacingConfiguration.systemDefault.itemSpacing)
    }

    @MainActor
    func testSettingsStorePersistsAssignmentsDockTriggerAndHotkeys() {
        let suiteName = "com.barscale.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.showInDock)
        XCTAssertEqual(store.expandTriggerMode, .clickAndHover)
        XCTAssertEqual(store.section(for: "com.google.Chrome"), .alwaysVisible)

        store.showInDock = false
        store.expandTriggerMode = .hover
        store.hoverDelaySeconds = 0.30
        store.setSection(.hidden, for: "com.google.Chrome")
        store.setSection(.alwaysHidden, for: "io.github.keycastr")

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.showInDock)
        XCTAssertEqual(reloaded.expandTriggerMode, .hover)
        XCTAssertEqual(reloaded.hoverDelaySeconds, 0.30, accuracy: 0.001)
        XCTAssertEqual(reloaded.section(for: "com.google.Chrome"), .hidden)
        XCTAssertEqual(reloaded.section(for: "io.github.keycastr"), .alwaysHidden)
        XCTAssertEqual(reloaded.section(for: "com.tencent.xinWeChat"), .alwaysVisible)

        reloaded.resetAllAssignmentsToAlwaysVisible()
        XCTAssertTrue(reloaded.sectionAssignments.isEmpty)
    }

    func testComputeAllowedBundleIdentifiersAcrossAllThreeStates() {
        let running: Set<String> = [
            "com.tencent.xinWeChat",
            "com.electron.lark.helper",
            "com.google.Chrome",
            "com.raycast.macos",
            "io.github.keycastr",
            "com.brandnew.app"
        ]
        let own = "com.barscale.app"
        let hidden: Set<String> = ["com.google.Chrome", "com.raycast.macos"]
        let alwaysHidden: Set<String> = ["io.github.keycastr"]

        // 1. Collapsed: hides both hidden and alwaysHidden, keeps all others + own + brand new app
        let collapsed = StatusBarController.computeAllowedBundleIdentifiers(
            runningBundleIDs: running,
            ownBundleID: own,
            hiddenBundles: hidden,
            alwaysHiddenBundles: alwaysHidden,
            isHiddenExpanded: false,
            isAlwaysHiddenExpanded: false
        )
        XCTAssertNotNil(collapsed)
        XCTAssertTrue(collapsed!.contains(own))
        XCTAssertTrue(collapsed!.contains("com.tencent.xinWeChat"))
        XCTAssertTrue(collapsed!.contains("com.brandnew.app"))
        XCTAssertFalse(collapsed!.contains("com.google.Chrome"))
        XCTAssertFalse(collapsed!.contains("com.raycast.macos"))
        XCTAssertFalse(collapsed!.contains("io.github.keycastr"))

        // 2. Hidden Expanded: reveals hidden apps while keeping alwaysHidden apps hidden
        let hiddenExpanded = StatusBarController.computeAllowedBundleIdentifiers(
            runningBundleIDs: running,
            ownBundleID: own,
            hiddenBundles: hidden,
            alwaysHiddenBundles: alwaysHidden,
            isHiddenExpanded: true,
            isAlwaysHiddenExpanded: false
        )
        XCTAssertNotNil(hiddenExpanded)
        XCTAssertTrue(hiddenExpanded!.contains("com.google.Chrome"))
        XCTAssertTrue(hiddenExpanded!.contains("com.raycast.macos"))
        XCTAssertFalse(hiddenExpanded!.contains("io.github.keycastr"))

        // 3. Always-Hidden Expanded: returns nil so assertion is released and everything shows
        let allExpanded = StatusBarController.computeAllowedBundleIdentifiers(
            runningBundleIDs: running,
            ownBundleID: own,
            hiddenBundles: hidden,
            alwaysHiddenBundles: alwaysHidden,
            isHiddenExpanded: true,
            isAlwaysHiddenExpanded: true
        )
        XCTAssertNil(allExpanded)

        // 4. Empty hidden/alwaysHidden sets: returns nil even when collapsed
        let nothingToHide = StatusBarController.computeAllowedBundleIdentifiers(
            runningBundleIDs: running,
            ownBundleID: own,
            hiddenBundles: [],
            alwaysHiddenBundles: [],
            isHiddenExpanded: false,
            isAlwaysHiddenExpanded: false
        )
        XCTAssertNil(nothingToHide)
    }

    func testEnclosingHostAppURLResolvesNestedHelperToOuterApp() {
        let helperURL = URL(fileURLWithPath: "/Applications/Lark.app/Contents/Frameworks/Lark Helper.app")
        XCTAssertEqual(
            MenuBarAppDiscovery.enclosingHostAppURL(for: helperURL)?.path,
            "/Applications/Lark.app"
        )

        let normalURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        XCTAssertEqual(
            MenuBarAppDiscovery.enclosingHostAppURL(for: normalURL)?.path,
            "/Applications/Google Chrome.app"
        )
    }

    @MainActor
    func testDeduplicateByHostAppMergesMainAndHelperProcesses() {
        let entries = [
            MenuBarAppEntry(
                bundleIdentifier: "com.electron.lark.helper",
                displayName: "飞书",
                processName: "Lark Helper",
                bundlePath: "/Applications/Lark.app",
                menuBarOrder: 215.5
            ),
            MenuBarAppEntry(
                bundleIdentifier: "com.electron.lark",
                displayName: "飞书",
                processName: "飞书",
                bundlePath: "/Applications/Lark.app",
                menuBarOrder: 900.0
            ),
            MenuBarAppEntry(
                bundleIdentifier: "com.tencent.xinWeChat",
                displayName: "微信",
                processName: "微信",
                bundlePath: "/Applications/WeChat.app",
                menuBarOrder: 289.5
            )
        ]

        let deduped = MenuBarAppDiscovery.deduplicateByHostApp(entries)
        XCTAssertEqual(deduped.count, 2)
        let lark = deduped.first { $0.displayName == "飞书" }
        XCTAssertNotNil(lark)
        XCTAssertEqual(lark?.bundleIdentifier, "com.electron.lark.helper")
        XCTAssertEqual(Set(lark?.managedBundleIdentifiers ?? []), ["com.electron.lark", "com.electron.lark.helper"])

        let suiteName = "com.barscale.tests.merge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SettingsStore(defaults: defaults)
        store.setSection(.hidden, for: lark!.managedBundleIdentifiers)
        XCTAssertEqual(store.section(for: lark!), .hidden)
        XCTAssertEqual(store.section(for: "com.electron.lark"), .hidden)
        XCTAssertEqual(store.section(for: "com.electron.lark.helper"), .hidden)
    }

    func testAppIconRendererProducesNonEmptyImage() {
        let icon = AppIconRenderer.renderCGImage(pixelSize: 128)
        XCTAssertNotNil(icon)
        XCTAssertEqual(icon?.width, 128)
        XCTAssertEqual(icon?.height, 128)
    }

    func testProjectedToggleHitRectsAcrossDualDisplays() {
        let screen0 = (
            frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 948)
        )
        let screen1 = (
            frame: NSRect(x: 1512, y: -98, width: 1920, height: 1080),
            visibleFrame: NSRect(x: 1512, y: -98, width: 1920, height: 1080)
        )
        let toggleFrame = NSRect(x: 2773, y: 950, width: 28, height: 32)

        let rects = StatusBarController.projectedToggleHitRects(
            toggleFrame: toggleFrame,
            hostScreenFrame: screen1.frame,
            allScreens: [screen0, screen1],
            horizontalPadding: 8
        )
        XCTAssertEqual(rects.count, 2)
        XCTAssertTrue(rects[0].contains(NSPoint(x: 867, y: 965)))
        XCTAssertTrue(rects[1].contains(NSPoint(x: 2787, y: 965)))
        XCTAssertFalse(rects[1].contains(NSPoint(x: 2787, y: 500)))
    }

    func testMenuBarStripDetectionHandlesSecondaryDisplayWithEqualVisibleMaxY() {
        let screens = [
            (frame: NSRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 948)),
            (frame: NSRect(x: 1512, y: -98, width: 1920, height: 1080), visibleFrame: NSRect(x: 1512, y: -98, width: 1920, height: 1080))
        ]

        XCTAssertTrue(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 2500, y: 965), allScreens: screens))
        XCTAssertTrue(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 800, y: 965), allScreens: screens))
        XCTAssertFalse(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 2500, y: 850), allScreens: screens))
    }

    @MainActor
    func testTriggerManagerHoverEnterAndLeaveStateMachine() {
        final class MockPointerTarget: TriggerPointerTarget {
            var isAnyExpanded: Bool = false
            let toggleRect = NSRect(x: 2767, y: 948, width: 40, height: 34)
            let stripRect = NSRect(x: 1512, y: 938, width: 1920, height: 46)

            func isCursorOverToggle(_ mouseLocation: NSPoint) -> Bool {
                toggleRect.contains(mouseLocation)
            }

            func isCursorInAnyMenuBarStrip(_ mouseLocation: NSPoint, verticalGrace: CGFloat) -> Bool {
                stripRect.contains(mouseLocation)
            }
        }

        let suiteName = "com.barscale.tests.hover.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        store.expandTriggerMode = .clickAndHover
        store.hoverDelaySeconds = 0.15
        store.hoverLeaveHideDelaySeconds = 0.45

        let mockTarget = MockPointerTarget()
        let trigger = TriggerManager(settings: store, statusBar: mockTarget, installEventMonitors: false)
        defer { trigger.shutdown() }

        let toggleCenter = NSPoint(x: mockTarget.toggleRect.midX, y: mockTarget.toggleRect.midY)
        let stripPoint = NSPoint(x: mockTarget.toggleRect.midX - 120, y: mockTarget.toggleRect.midY)
        let outsidePoint = NSPoint(x: mockTarget.toggleRect.midX, y: 500)

        var expandCount = 0
        var collapseCount = 0
        trigger.onHoverExpandTriggered = {
            expandCount += 1
            mockTarget.isAnyExpanded = true
            trigger.notifyExpanded(source: .hover)
        }
        trigger.onAutoRehideTriggered = {
            collapseCount += 1
            mockTarget.isAnyExpanded = false
            trigger.notifyCollapsed()
        }

        let t0 = Date()
        trigger.evaluatePointerPosition(toggleCenter, now: t0, pressedButtons: 0)
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(0.05), pressedButtons: 0)
        XCTAssertEqual(expandCount, 0)

        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(0.20), pressedButtons: 0)
        XCTAssertEqual(expandCount, 1)
        XCTAssertTrue(mockTarget.isAnyExpanded)

        trigger.evaluatePointerPosition(stripPoint, now: t0.addingTimeInterval(1.0), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 0)

        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(1.5), pressedButtons: 0)
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(1.7), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 0)

        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(2.05), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 1)
        XCTAssertFalse(mockTarget.isAnyExpanded)

        // Hotkey expansion (including all-3-sections AlwaysHidden) MUST NOT snap shut in 0.45s
        // even when expandTriggerMode == .hover and cursor is outside the menu bar!
        store.expandTriggerMode = .hover
        mockTarget.isAnyExpanded = true
        trigger.notifyExpanded(source: .hotkey)

        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(3.0), pressedButtons: 0)
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(4.5), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 1, "Hotkey expand must stay open while cursor has never entered menu bar")
        XCTAssertTrue(mockTarget.isAnyExpanded)

        // Once cursor moves UP into menu bar and then leaves, it smoothly collapses after hoverLeaveHideDelaySeconds
        trigger.evaluatePointerPosition(stripPoint, now: t0.addingTimeInterval(5.0), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 1)
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(5.2), pressedButtons: 0)
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(5.8), pressedButtons: 0)
        XCTAssertEqual(collapseCount, 2)
        XCTAssertFalse(mockTarget.isAnyExpanded)

        store.expandTriggerMode = .click
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(6.5), pressedButtons: 0)
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(7.0), pressedButtons: 0)
        XCTAssertEqual(expandCount, 1)
    }
}
