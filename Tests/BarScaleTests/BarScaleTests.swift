import CoreGraphics
import XCTest
@testable import BarScaleCore

final class BarScaleTests: XCTestCase {

    // MARK: - 1. Section Classification (Expanded & Collapsed)

    func testSectionClassificationWhenExpanded() {
        let controls = ControlItemBounds(
            toggleFrame: CGRect(x: 1200, y: 0, width: 24, height: 32),
            hiddenControlFrame: CGRect(x: 1199, y: 0, width: 1, height: 32),
            alwaysHiddenControlFrame: CGRect(x: 1080, y: 0, width: 14, height: 32)
        )

        let visibleItem = CGRect(x: 1240, y: 0, width: 26, height: 32)
        let hiddenItem = CGRect(x: 1140, y: 0, width: 26, height: 32)
        let alwaysHiddenItem = CGRect(x: 1020, y: 0, width: 26, height: 32)

        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: visibleItem, controls: controls), .visible)
        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: hiddenItem, controls: controls), .hidden)
        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: alwaysHiddenItem, controls: controls), .alwaysHidden)
    }

    func testSectionClassificationWhenCollapsedOffscreen() {
        let controls = ControlItemBounds(
            toggleFrame: CGRect(x: 1200, y: 0, width: 24, height: 32),
            hiddenControlFrame: CGRect(x: -8800, y: 0, width: 10_000, height: 32),
            alwaysHiddenControlFrame: CGRect(x: -18_920, y: 0, width: 10_000, height: 32)
        )

        let visibleItem = CGRect(x: 1250, y: 0, width: 26, height: 32)
        let hiddenItem = CGRect(x: -8860, y: 0, width: 26, height: 32)
        let alwaysHiddenItem = CGRect(x: -18_980, y: 0, width: 26, height: 32)

        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: visibleItem, controls: controls), .visible)
        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: hiddenItem, controls: controls), .hidden)
        XCTAssertEqual(MenuBarGeometry.classifySection(itemFrame: alwaysHiddenItem, controls: controls), .alwaysHidden)
    }

    // MARK: - 2. Notch & Overflow Expansion Strategy

    func testAutoExpansionUsesFloatingBarWhenExceedingNotchSpace() {
        let metrics = MenuBarScreenMetrics(
            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949),
            menuBarHeight: 33,
            notchRightX: 860,
            frontmostAppMenuMaxX: 520,
            toggleMinX: 1080
        )

        // available = 1080 - 860 - 12 = 208
        XCTAssertEqual(MenuBarGeometry.availableInlineWidth(metrics: metrics), 208, accuracy: 0.1)

        // 图标总宽 180 <= 208 -> 原地展开
        XCTAssertFalse(
            MenuBarGeometry.shouldUseFloatingBar(
                mode: .auto,
                metrics: metrics,
                hiddenItemsTotalWidth: 180,
                hasScreenRecordingPermission: true
            )
        )

        // 图标总宽 260 > 208 -> 自动切第二行悬浮栏
        XCTAssertTrue(
            MenuBarGeometry.shouldUseFloatingBar(
                mode: .auto,
                metrics: metrics,
                hiddenItemsTotalWidth: 260,
                hasScreenRecordingPermission: true
            )
        )

        // 无屏幕录制权限时，auto 模式平滑降级为原地展开
        XCTAssertFalse(
            MenuBarGeometry.shouldUseFloatingBar(
                mode: .auto,
                metrics: metrics,
                hiddenItemsTotalWidth: 260,
                hasScreenRecordingPermission: false
            )
        )
    }

    func testFloatingPanelAnchorClampsWithinScreenBounds() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let toggleNearRightEdge = CGRect(x: 1470, y: 949, width: 24, height: 33)
        let panelSize = CGSize(width: 320, height: 48)

        let origin = MenuBarGeometry.floatingPanelOrigin(
            panelSize: panelSize,
            toggleFrameAppKit: toggleNearRightEdge,
            screenVisibleFrame: visibleFrame,
            gapBelowMenuBar: 6,
            horizontalMargin: 10
        )

        // 不应越出屏幕右侧边界 (1512 - 320 - 10 = 1182)
        XCTAssertEqual(origin.x, 1182, accuracy: 0.1)
        XCTAssertEqual(origin.y, 949 - 48 - 6, accuracy: 0.1)
    }

    func testFloatingPanelWrapsIntoMultipleRowsWhenManyIcons() {
        let layout = MenuBarGeometry.floatingPanelLayout(
            itemCount: 25,
            maxRowWidth: 420
        )
        XCTAssertGreaterThan(layout.rows, 1)
        XCTAssertLessThanOrEqual(layout.size.width, 420)
    }

    // MARK: - 3. Quick Search Ranking

    func testQuickSearchFuzzyMatchingAndOrdering() {
        let items = [
            MenuBarItemInfo(windowID: 1, ownerPID: 10, ownerName: "Docker Desktop", bundleIdentifier: "com.docker.docker", title: "", frame: .zero, section: .hidden),
            MenuBarItemInfo(windowID: 2, ownerPID: 11, ownerName: "AlDente", bundleIdentifier: "com.apphousekitchen.aldente", title: "Battery", frame: .zero, section: .visible),
            MenuBarItemInfo(windowID: 3, ownerPID: 12, ownerName: "Dropbox", bundleIdentifier: "com.getdropbox.dropbox", title: "", frame: .zero, section: .alwaysHidden),
            MenuBarItemInfo(windowID: 4, ownerPID: 13, ownerName: "WeChat", bundleIdentifier: "com.tencent.xinWeChat", title: "", frame: .zero, section: .hidden)
        ]

        let prefixMatches = MenuBarItemSearch.filter(items: items, query: "doc")
        XCTAssertEqual(prefixMatches.first?.ownerName, "Docker Desktop")

        let subseqMatches = MenuBarItemSearch.filter(items: items, query: "ad")
        XCTAssertTrue(subseqMatches.contains { $0.ownerName == "AlDente" })

        let sectionMatches = MenuBarItemSearch.filter(items: items, query: "永久隐藏")
        XCTAssertEqual(sectionMatches.map(\.ownerName), ["Dropbox"])
    }

    // MARK: - 4. Hotkey Formatting & Spacing Clamping

    func testHotkeyDisplayFormatting() {
        let binding = HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: true)
        XCTAssertEqual(binding.displayString, "⇧⌘B")

        let disabled = HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: false)
        XCTAssertEqual(disabled.displayString, "未启用")
    }

    func testSpacingClamping() {
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(-5), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampSpacing(99), 24)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(-1), 0)
        XCTAssertEqual(MenuBarSpacingManager.clampPadding(50), 20)
    }

    // MARK: - 5. Transparent Frame Detection

    func testTransparentFrameDetection() {
        // 全透明 8x8 位图 -> true
        var clearBytes = [UInt8](repeating: 0, count: 8 * 8 * 4)
        let clearCtx = CGContext(
            data: &clearBytes,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 8 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let clearImage = clearCtx.makeImage()!
        XCTAssertTrue(IconCaptureEngine.isCompletelyTransparent(clearImage))

        // 含非透明像素 -> false
        clearBytes[3] = 255
        clearBytes[0] = 200
        let opaqueCtx = CGContext(
            data: &clearBytes,
            width: 8,
            height: 8,
            bitsPerComponent: 8,
            bytesPerRow: 8 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let opaqueImage = opaqueCtx.makeImage()!
        XCTAssertFalse(IconCaptureEngine.isCompletelyTransparent(opaqueImage))
    }

    // MARK: - 6. Trigger Mode, Dock Mode & App Icon

    func testExpandTriggerModeCapabilities() {
        XCTAssertTrue(ExpandTriggerMode.click.supportsClick)
        XCTAssertFalse(ExpandTriggerMode.click.supportsHover)

        XCTAssertFalse(ExpandTriggerMode.hover.supportsClick)
        XCTAssertTrue(ExpandTriggerMode.hover.supportsHover)

        XCTAssertTrue(ExpandTriggerMode.clickAndHover.supportsClick)
        XCTAssertTrue(ExpandTriggerMode.clickAndHover.supportsHover)
    }

    @MainActor
    func testSettingsStorePersistsDockAndTriggerPreferences() {
        let suiteName = "com.barscale.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        XCTAssertTrue(store.showInDock)
        XCTAssertEqual(store.expandTriggerMode, .clickAndHover)

        store.showInDock = false
        store.expandTriggerMode = .hover

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.showInDock)
        XCTAssertEqual(reloaded.expandTriggerMode, .hover)
    }

    func testAppIconRendererProducesNonEmptyImage() {
        let icon = AppIconRenderer.renderCGImage(pixelSize: 128)
        XCTAssertNotNil(icon)
        XCTAssertEqual(icon?.width, 128)
        XCTAssertEqual(icon?.height, 128)
        if let icon {
            XCTAssertFalse(IconCaptureEngine.isCompletelyTransparent(icon))
        }
    }
}
