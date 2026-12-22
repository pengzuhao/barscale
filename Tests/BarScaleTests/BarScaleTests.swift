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

        let editBinding = HotkeyBinding(keyCode: 14, carbonModifiers: 0x0300, isEnabled: true)
        XCTAssertEqual(editBinding.displayString, "⇧⌘E")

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
    func testSettingsStorePersistsDockTriggerAndHotkeys() {
        let suiteName = "com.barscale.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.showInDock)
        XCTAssertTrue(store.enableAlwaysHiddenSection)
        XCTAssertEqual(store.expandTriggerMode, .clickAndHover)
        XCTAssertEqual(store.toggleHiddenHotkey.displayString, "⇧⌘B")

        store.showInDock = false
        store.enableAlwaysHiddenSection = false
        store.expandTriggerMode = .hover
        store.hoverDelaySeconds = 0.35
        store.toggleEditLayoutHotkey = HotkeyBinding(keyCode: 14, carbonModifiers: 0x0300, isEnabled: true)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.showInDock)
        XCTAssertFalse(reloaded.enableAlwaysHiddenSection)
        XCTAssertEqual(reloaded.expandTriggerMode, .hover)
        XCTAssertEqual(reloaded.hoverDelaySeconds, 0.35, accuracy: 0.001)
        XCTAssertTrue(reloaded.toggleEditLayoutHotkey.isEnabled)
    }

    func testAppIconRendererProducesNonEmptyImage() {
        let icon = AppIconRenderer.renderCGImage(pixelSize: 128)
        XCTAssertNotNil(icon)
        XCTAssertEqual(icon?.width, 128)
        XCTAssertEqual(icon?.height, 128)
    }

    func testCollapseBlockLengthRespectsMacOSVersionAndSmallestConnectedDisplay() {
        // macOS 15 Sequoia: uses classic 10,000pt single-block hide
        XCTAssertEqual(
            StatusBarController.collapseBlockLength(forScreenWidths: [1512, 1920], macOSMajorVersion: 15),
            StatusBarController.legacyCollapseLength
        )
        XCTAssertFalse(StatusBarController.usesSplitOverflowHelper(macOSMajorVersion: 15))

        // macOS 26/27+: MUST stay strictly under 50% of the NARROWEST connected display
        let dualWidths: [CGFloat] = [1512, 1920]
        let dualBlock = StatusBarController.collapseBlockLength(forScreenWidths: dualWidths, macOSMajorVersion: 27)
        XCTAssertLessThan(dualBlock, 1512 * 0.50, "Must stay strictly under 50% of 1512px MacBook Notch display")
        XCTAssertLessThan(dualBlock, 1920 * 0.50)
        XCTAssertGreaterThan(dualBlock, 650)
        XCTAssertTrue(StatusBarController.usesSplitOverflowHelper(macOSMajorVersion: 27))

        for width in [1280, 1512, 1728, 1920, 2560, 3840] as [CGFloat] {
            let block = StatusBarController.collapseBlockLength(forScreenWidths: [width], macOSMajorVersion: 27)
            XCTAssertLessThan(block, width * 0.50, "Single block must stay under 50% of \(width)")
            XCTAssertGreaterThan(block * 2, width * 0.90, "Two blocks must cover >90% of \(width)")
        }
    }

    func testProjectedToggleHitRectsAcrossDualDisplays() {
        let screen0 = (
            frame: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 948)
        )
        // Secondary display where visibleFrame.maxY == frame.maxY (exact real macOS 27 behavior)
        let screen1 = (
            frame: NSRect(x: 1512, y: -98, width: 1920, height: 1080),
            visibleFrame: NSRect(x: 1512, y: -98, width: 1920, height: 1080)
        )
        // Toggle sits at x=2773, w=28 on Screen 1 (rightOffset = 3432 - 2801 = 631)
        let toggleFrame = NSRect(x: 2773, y: 950, width: 28, height: 32)

        let rects = StatusBarController.projectedToggleHitRects(
            toggleFrame: toggleFrame,
            hostScreenFrame: screen1.frame,
            allScreens: [screen0, screen1],
            horizontalPadding: 8
        )
        XCTAssertEqual(rects.count, 2)

        // Screen 0 projected center: 1512 - 631 - 14 = 867, y = 965
        XCTAssertTrue(rects[0].contains(NSPoint(x: 867, y: 965)), "Hover on MacBook Screen 0 should hit projected toggle")
        // Screen 1 center: 2787, y = 965
        XCTAssertTrue(rects[1].contains(NSPoint(x: 2787, y: 965)), "Hover on external Screen 1 should hit toggle")
        // Mid-screen below menu bar should NOT hit
        XCTAssertFalse(rects[1].contains(NSPoint(x: 2787, y: 500)))
    }

    func testMenuBarStripDetectionHandlesSecondaryDisplayWithEqualVisibleMaxY() {
        let screens = [
            (frame: NSRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 948)),
            (frame: NSRect(x: 1512, y: -98, width: 1920, height: 1080), visibleFrame: NSRect(x: 1512, y: -98, width: 1920, height: 1080))
        ]

        // Middle of the 30pt menu bar on Screen 1 (y = 965) MUST be detected as inside strip!
        XCTAssertTrue(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 2500, y: 965), allScreens: screens))
        // Middle of Screen 0 menu bar (y = 965)
        XCTAssertTrue(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 800, y: 965), allScreens: screens))
        // Well below menu bar (y = 850) MUST be outside strip
        XCTAssertFalse(StatusBarController.isPointInAnyMenuBarStrip(NSPoint(x: 2500, y: 850), allScreens: screens))
    }

    func testLayoutHealthWarningMessages() {
        XCTAssertTrue(MenuBarLayoutHealth.healthy.isHealthy)
        XCTAssertNil(MenuBarLayoutHealth.healthy.warningMessage)
        XCTAssertFalse(MenuBarLayoutHealth.hiddenDividerRightOfToggle.isHealthy)
        XCTAssertNotNil(MenuBarLayoutHealth.hiddenDividerRightOfToggle.warningMessage)
        XCTAssertFalse(MenuBarLayoutHealth.alwaysDividerRightOfHidden.isHealthy)
        XCTAssertNotNil(MenuBarLayoutHealth.alwaysDividerRightOfHidden.warningMessage)
    }

    func testDefaultPreferredPositionsAreStrictlyOrderedRightToLeft() {
        typealias P = StatusBarController.DefaultPreferredPosition
        XCTAssertLessThan(P.toggle, P.hiddenDivider)
        XCTAssertLessThan(P.hiddenDivider, P.hiddenOverflow)
        XCTAssertLessThan(P.hiddenOverflow, P.alwaysDivider)
        XCTAssertLessThan(P.alwaysDivider, P.alwaysOverflow)
    }

    @MainActor
    func testTriggerManagerHoverEnterAndLeaveStateMachine() throws {
        let suiteName = "com.barscale.tests.hover.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        store.expandTriggerMode = .clickAndHover
        store.hoverDelaySeconds = 0.15
        store.hoverLeaveHideDelaySeconds = 0.45

        let statusBar = StatusBarController(settings: store)
        defer { statusBar.shutdown() }
        let trigger = TriggerManager(settings: store, statusBar: statusBar)
        defer { trigger.shutdown() }

        // Allow MenuBarAgent to materialize toggleItem window frame on desktop displays
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        statusBar.collapseAll()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let hitRects = statusBar.toggleHitRectsOnAllScreens()
        try XCTSkipIf(hitRects.isEmpty, "Skipped on headless CI runner without an active WindowServer menu bar")
        let firstRect = hitRects[0]
        let toggleCenter = NSPoint(x: firstRect.midX, y: firstRect.midY)
        let outsidePoint = NSPoint(x: firstRect.midX, y: firstRect.minY - 200)

        var expandCount = 0
        var collapseCount = 0
        trigger.onHoverExpandTriggered = {
            expandCount += 1
            statusBar.setHiddenExpanded(true)
            trigger.notifyExpanded(viaHover: true)
        }
        trigger.onAutoRehideTriggered = {
            collapseCount += 1
            statusBar.collapseAll()
            trigger.notifyCollapsed()
        }

        // 1. Hover enter starts timer at t0; at t0 + 0.05s should NOT have expanded yet
        let t0 = Date()
        trigger.evaluatePointerPosition(toggleCenter, now: t0)
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(0.05))
        XCTAssertEqual(expandCount, 0)
        XCTAssertFalse(statusBar.isHiddenExpanded)

        // 2. Staying over toggle past 0.15s MUST trigger hover expand
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(0.20))
        XCTAssertEqual(expandCount, 1)
        XCTAssertTrue(statusBar.isHiddenExpanded)

        // 3. Moving horizontally inside menu bar strip MUST keep it expanded
        let stripPoint = NSPoint(x: max(10, toggleCenter.x - 120), y: toggleCenter.y)
        trigger.evaluatePointerPosition(stripPoint, now: t0.addingTimeInterval(1.0))
        XCTAssertEqual(collapseCount, 0)
        XCTAssertTrue(statusBar.isHiddenExpanded)

        // 4. Moving cursor away from menu bar strip collapses after hoverLeaveHideDelaySeconds (0.45s)
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(1.5))
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(1.7))
        XCTAssertEqual(collapseCount, 0, "Should wait full hoverLeaveHideDelaySeconds before collapsing")
        trigger.evaluatePointerPosition(outsidePoint, now: t0.addingTimeInterval(2.05))
        XCTAssertEqual(collapseCount, 1)
        XCTAssertFalse(statusBar.isHiddenExpanded)

        // 5. Switching to .click mode MUST disable hover expansion completely
        store.expandTriggerMode = .click
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(3.0))
        trigger.evaluatePointerPosition(toggleCenter, now: t0.addingTimeInterval(3.5))
        XCTAssertEqual(expandCount, 1, "Click-only mode must never trigger hover expand")
    }
}
