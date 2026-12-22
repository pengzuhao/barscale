import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

public enum ArrangementError: LocalizedError, Sendable {
    case missingAccessibilityPermission
    case immovableSystemItem
    case controlBoundsUnavailable
    case itemNotVisibleForDrag(String)
    case itemBlockedByNotch(String)
    case moveDidNotTakeEffect(item: String, target: MenuBarSection, actual: MenuBarSection)
    case operationInProgress

    public var errorDescription: String? {
        switch self {
        case .missingAccessibilityPermission:
            return "需要「辅助功能」权限才能在设置页拖拽重排菜单栏图标。"
        case .immovableSystemItem:
            return "该图标为系统固定项，macOS 不允许移动其位置。"
        case .controlBoundsUnavailable:
            return "无法定位 BarScale 分隔符坐标，请确认菜单栏可见后重试。"
        case .itemNotVisibleForDrag(let name):
            return "「\(name)」展开后仍位于当前屏幕可见区之外，建议先收窄菜单栏图标间距或在无刘海外接屏调整。"
        case .itemBlockedByNotch(let name):
            return "「\(name)」展开后位于屏幕刘海遮挡区域，macOS 无法对其执行模拟拖拽；请先将部分常驻图标移入折叠区或收窄间距后再试。"
        case .moveDidNotTakeEffect(let name, let target, let actual):
            return "未能将「\(name)」移至\(target.displayName)（当前仍在\(actual.displayName)）。可尝试按住 ⌘ 直接在顶部菜单栏手动拖动，或检查空间是否被刘海占满。"
        case .operationInProgress:
            return "正在执行另一项重排操作，请稍后再试。"
        }
    }
}

/// 负责合成平滑、带 Command 键状态同步与落点核验的 ⌘+拖拽 CGEvent
@MainActor
public final class ArrangementEngine {
    public private(set) var isBusy: Bool = false

    public init() {}

    /// 将目标图标移动到指定分区（常驻区 / 折叠区 / 永久隐藏区），并核验真实落区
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

        // 打开宽跑道分隔符，让所有隐藏图标展开且两个分隔符之间有明确的落点安全区
        statusBar.setArrangementRunwayReveal()
        try? await Task.sleep(for: .milliseconds(180))

        defer {
            statusBar.applyCurrentLengths()
        }

        let activeScreen = statusBar.activeScreen
        let activeScreenCG = StatusBarController.appKitToCG(activeScreen.frame)
        let notchRightX = activeScreen.auxiliaryTopRightArea?.minX
        let safeMinX = max(activeScreenCG.minX + 16, (notchRightX ?? activeScreenCG.minX) + 10)
        let safeMaxX = activeScreenCG.maxX - 24

        // 最多尝试 2 次：第 1 次按精确计算落点，若因目标图标宽度或系统吸附未命中则微调重试
        var lastObservedSection = item.section
        let nudgeAttempts: [CGFloat] = [0, targetSection == .hidden ? 8 : 12]

        for (attemptIdx, nudge) in nudgeAttempts.enumerated() {
            guard let controls = statusBar.currentControlBounds() else {
                throw ArrangementError.controlBoundsUnavailable
            }

            let refreshedItems = scanner.scanItems(
                controls: controls,
                excludingWindowIDs: statusBar.ownWindowIDs,
                activeScreenFrameCG: activeScreenCG
            )

            guard let currentItem = Self.locateItem(item, in: refreshedItems) else {
                throw ArrangementError.itemNotVisibleForDrag(item.displayTitle)
            }

            if currentItem.section == targetSection {
                BarScaleLogger.log("moveItem: \(item.displayTitle) already in \(targetSection.rawValue)")
                return
            }

            if let notchRightX, currentItem.frame.midX < notchRightX + 2 {
                BarScaleLogger.log("moveItem blocked by notch: \(item.displayTitle) frame=\(currentItem.frame) notchRightX=\(notchRightX)")
                throw ArrangementError.itemBlockedByNotch(item.displayTitle)
            }

            guard currentItem.frame.midX >= activeScreenCG.minX,
                  currentItem.frame.midX <= activeScreenCG.maxX
            else {
                BarScaleLogger.log("moveItem out of screen: \(item.displayTitle) frame=\(currentItem.frame) screen=\(activeScreenCG)")
                throw ArrangementError.itemNotVisibleForDrag(item.displayTitle)
            }

            let targetX = MenuBarGeometry.dragTargetX(
                for: targetSection,
                sourceSection: currentItem.section,
                controls: controls,
                safeMinX: safeMinX,
                safeMaxX: safeMaxX,
                nudgeOffset: nudge
            )

            let startPoint = CGPoint(x: currentItem.frame.midX, y: currentItem.frame.midY)
            let endPoint = CGPoint(x: targetX, y: currentItem.frame.midY)

            BarScaleLogger.log(
                "moveItem attempt #\(attemptIdx + 1): \(currentItem.displayTitle) \(currentItem.section.rawValue)->\(targetSection.rawValue) " +
                "start=\(startPoint) end=\(endPoint) toggle=\(controls.toggleFrame) hidden=\(String(describing: controls.hiddenControlFrame)) always=\(String(describing: controls.alwaysHiddenControlFrame))"
            )

            await performCommandDrag(from: startPoint, to: endPoint)
            try? await Task.sleep(for: .milliseconds(160))

            // 拖拽后实时复扫核验是否真正落入目标分区
            if let postControls = statusBar.currentControlBounds() {
                let postItems = scanner.scanItems(
                    controls: postControls,
                    excludingWindowIDs: statusBar.ownWindowIDs,
                    activeScreenFrameCG: activeScreenCG
                )
                if let moved = Self.locateItem(item, in: postItems) {
                    lastObservedSection = moved.section
                    BarScaleLogger.log("moveItem post-scan: \(moved.displayTitle) frame=\(moved.frame) section=\(moved.section.rawValue)")
                    if moved.section == targetSection {
                        return
                    }
                }
            }
        }

        throw ArrangementError.moveDidNotTakeEffect(
            item: item.displayTitle,
            target: targetSection,
            actual: lastObservedSection
        )
    }

    private static func locateItem(_ target: MenuBarItemInfo, in items: [MenuBarItemInfo]) -> MenuBarItemInfo? {
        if target.hasRealWindowID,
           let exact = items.first(where: { $0.hasRealWindowID && $0.windowID == target.windowID }) {
            return exact
        }
        let sameIdentity = items.filter { $0.ownerPID == target.ownerPID && $0.stableKey == target.stableKey }
        if sameIdentity.count == 1 {
            return sameIdentity[0]
        }
        if sameIdentity.count > 1 {
            return sameIdentity.min(by: { abs($0.frame.midX - target.frame.midX) < abs($1.frame.midX - target.frame.midX) })
        }
        return items.first(where: { $0.stableKey == target.stableKey })
    }

    private func performCommandDrag(from start: CGPoint, to end: CGPoint) async {
        let originalCursor = CGEvent(source: nil)?.location
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }

        // 1. 先移到起点并显式按下 Command 键（flagsChanged + keyDown），确保 MenuBarAgent 与事件监听 App 都识别为 ⌘+拖拽
        postMouseEvent(source: source, type: .mouseMoved, at: start, flags: [])
        try? await Task.sleep(for: .milliseconds(25))

        postCommandKey(source: source, keyDown: true)
        try? await Task.sleep(for: .milliseconds(35))

        postMouseEvent(source: source, type: .leftMouseDown, at: start, flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(60))

        // 2. 平滑插值拖拽
        let steps = 16
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            postMouseEvent(source: source, type: .leftMouseDragged, at: point, flags: .maskCommand)
            try? await Task.sleep(for: .milliseconds(14))
        }

        // 3. 在落点稍作停顿让菜单栏完成让位动画，再松开左键与 Command 键
        try? await Task.sleep(for: .milliseconds(55))
        postMouseEvent(source: source, type: .leftMouseUp, at: end, flags: .maskCommand)
        try? await Task.sleep(for: .milliseconds(30))

        postCommandKey(source: source, keyDown: false)
        try? await Task.sleep(for: .milliseconds(25))

        if let originalCursor {
            CGWarpMouseCursorPosition(originalCursor)
        }
    }

    private func postCommandKey(source: CGEventSource, keyDown: Bool) {
        // keyCode 55 = Left Command (kVK_Command)
        if let keyEvent = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: keyDown) {
            keyEvent.flags = keyDown ? .maskCommand : []
            keyEvent.post(tap: .cghidEventTap)
        }
    }

    private func postMouseEvent(
        source: CGEventSource,
        type: CGEventType,
        at point: CGPoint,
        flags: CGEventFlags
    ) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else {
            return
        }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }
}
