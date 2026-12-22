import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

public enum ArrangementError: LocalizedError, Sendable {
    case missingAccessibilityPermission
    case immovableSystemItem
    case controlBoundsUnavailable
    case itemNotVisibleForDrag
    case operationInProgress

    public var errorDescription: String? {
        switch self {
        case .missingAccessibilityPermission:
            return "需要「辅助功能」权限才能在设置页拖拽重排菜单栏图标。"
        case .immovableSystemItem:
            return "该图标为系统固定项，macOS 不允许移动其位置。"
        case .controlBoundsUnavailable:
            return "无法定位 BarScale 分隔符坐标，请确认菜单栏可见后重试。"
        case .itemNotVisibleForDrag:
            return "该图标当前仍处于屏幕可见区域外，建议先收窄菜单栏图标间距或在外接屏调整。"
        case .operationInProgress:
            return "正在执行另一项重排操作，请稍后再试。"
        }
    }
}

/// 负责合成平滑、可恢复光标位置的 ⌘+拖拽 CGEvent，用于可视化三栏重排与临时提位
@MainActor
public final class ArrangementEngine {
    public private(set) var isBusy: Bool = false

    public init() {}

    /// 将目标图标移动到指定分区（常驻区 / 折叠区 / 永久隐藏区）
    public func moveItem(
        _ item: MenuBarItemInfo,
        to targetSection: MenuBarSection,
        statusBar: StatusBarController,
        scanner: MenuBarScanner
    ) async throws {
        guard AXIsProcessTrusted() else {
            throw ArrangementError.missingAccessibilityPermission
        }
        guard !item.isImmovableSystemItem else {
            throw ArrangementError.immovableSystemItem
        }
        guard !isBusy else {
            throw ArrangementError.operationInProgress
        }

        isBusy = true
        defer { isBusy = false }

        let wasHiddenExpanded = statusBar.isHiddenInlineExpanded
        let wasAlwaysExpanded = statusBar.isAlwaysHiddenExpanded

        // 临时展开分隔符，让被隐藏的图标进入可视菜单栏区域以便完成 ⌘+拖拽
        statusBar.setTemporaryReveal(hidden: true, alwaysHidden: true)
        try? await Task.sleep(for: .milliseconds(120))

        defer {
            statusBar.setTemporaryReveal(hidden: wasHiddenExpanded, alwaysHidden: wasAlwaysExpanded)
            statusBar.applyCurrentLengths()
        }

        guard let controls = statusBar.currentControlBounds() else {
            throw ArrangementError.controlBoundsUnavailable
        }

        // 重新扫描以拿到展开后的最新坐标
        let refreshedItems = scanner.scanItems(controls: controls, excludingWindowIDs: statusBar.ownWindowIDs)
        let currentItem = refreshedItems.first(where: { $0.windowID == item.windowID })
            ?? refreshedItems.first(where: { $0.stableKey == item.stableKey })
            ?? item

        let activeScreenFrame = StatusBarController.appKitToCG(statusBar.activeScreen.frame)
        guard currentItem.frame.midX >= activeScreenFrame.minX,
              currentItem.frame.midX <= activeScreenFrame.maxX
        else {
            throw ArrangementError.itemNotVisibleForDrag
        }

        let targetX = computeTargetX(
            for: targetSection,
            controls: controls,
            screenFrameCG: activeScreenFrame
        )
        let startPoint = CGPoint(x: currentItem.frame.midX, y: currentItem.frame.midY)
        let endPoint = CGPoint(x: targetX, y: currentItem.frame.midY)

        await performCommandDrag(from: startPoint, to: endPoint)
        try? await Task.sleep(for: .milliseconds(100))
    }

    /// 供 ClickProxy 临时将某个图标移到 toggle 左侧可见位置或归位
    public func dragRaw(from start: CGPoint, to end: CGPoint) async {
        guard AXIsProcessTrusted(), !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await performCommandDrag(from: start, to: end)
    }

    private func computeTargetX(
        for section: MenuBarSection,
        controls: ControlItemBounds,
        screenFrameCG: CGRect
    ) -> CGFloat {
        switch section {
        case .visible:
            // 放到 toggle 按钮右侧（常驻区最左端）
            return min(screenFrameCG.maxX - 30, controls.toggleFrame.maxX + 14)
        case .hidden:
            // 放到 toggle 按钮左侧、alwaysHidden 分隔符右侧
            return max(screenFrameCG.minX + 40, controls.toggleFrame.minX - 18)
        case .alwaysHidden:
            if let alwaysFrame = controls.alwaysHiddenControlFrame,
               alwaysFrame.minX > screenFrameCG.minX + 24 {
                return alwaysFrame.minX - 18
            }
            return max(screenFrameCG.minX + 30, controls.toggleFrame.minX - 60)
        }
    }

    private func performCommandDrag(from start: CGPoint, to end: CGPoint) async {
        let originalCursor = CGEvent(source: nil)?.location
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        // 1. 移动到起点并按下 ⌘ + 左键
        postMouseEvent(source: source, type: .mouseMoved, at: start, flags: [])
        try? await Task.sleep(for: .milliseconds(20))

        postMouseEvent(source: source, type: .leftMouseDown, at: start, flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(45))

        // 2. 分段插值平滑拖拽，防止 WindowServer 丢弃瞬移事件
        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            postMouseEvent(source: source, type: .leftMouseDragged, at: point, flags: .maskCommand)
            try? await Task.sleep(for: .milliseconds(12))
        }

        // 3. 抬起左键并恢复光标
        try? await Task.sleep(for: .milliseconds(30))
        postMouseEvent(source: source, type: .leftMouseUp, at: end, flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(25))

        if let originalCursor {
            CGWarpMouseCursorPosition(originalCursor)
        }
    }

    private func postMouseEvent(
        source: CGEventSource,
        type: CGEventType,
        at point: CGPoint,
        flags: CGEventFlags
    ) {
        let button: CGMouseButton = .left
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: button
        ) else {
            return
        }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}
