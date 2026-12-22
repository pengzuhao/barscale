import CoreGraphics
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

    func testSpacingClamping() {
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(-5), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(99), 24)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(-1), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(50), 20)
    }

    @MainActor
    func testSettingsStorePersistsDockTriggerAndHotkeys() {
        let suiteName = "com.barscale.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.showInDock)
        XCTAssertEqual(store.expandTriggerMode, .clickAndHover)
        XCTAssertEqual(store.toggleHiddenHotkey.displayString, "⇧⌘B")

        store.showInDock = false
        store.expandTriggerMode = .hover
        store.hoverDelaySeconds = 0.35
        store.toggleEditLayoutHotkey = HotkeyBinding(keyCode: 14, carbonModifiers: 0x0300, isEnabled: true)

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.showInDock)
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

    func testCollapseBlockLengthStaysUnderMacOS27HalfScreenLimit() {
        for width in [1512, 1728, 1920, 2560, 3840] as [CGFloat] {
            let block = StatusBarController.collapseBlockLength(forScreenWidth: width)
            XCTAssertLessThan(block, width * 0.50, "single block must stay under 50% of \(width)")
            XCTAssertGreaterThan(block * 2, width * 0.90, "two blocks must cover >90% of \(width)")
        }
    }
}
