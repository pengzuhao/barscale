import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

/// 负责从第二行悬浮栏或快速搜索中代理点击真实菜单栏图标，并在点击屏外图标时临时提位后自动还原
@MainActor
public final class ClickProxy {
    public private(set) var hasActiveTemporaryReveal: Bool = false

    private let scanner: MenuBarScanner
    private weak var statusBar: StatusBarController?

    public init(scanner: MenuBarScanner, statusBar: StatusBarController) {
        self.scanner = scanner
        self.statusBar = statusBar
    }

    /// 触发点击目标菜单栏图标（支持左键、右键、Option+点击）
    public func clickItem(
        _ item: MenuBarItemInfo,
        modifiers: NSEvent.ModifierFlags = [],
        isRightClick: Bool = false
    ) async {
        guard let statusBar else { return }

        let screenCG = StatusBarController.appKitToCG(statusBar.activeScreen.frame)
        let notchRightX = statusBar.activeScreen.auxiliaryTopRightArea?.minX
        let visibleLeftEdge = max(screenCG.minX + 4, (notchRightX ?? screenCG.minX) + 2)

        // 判断目标图标当前是否已在可见菜单栏区域内
        let isCurrentlyVisible = item.frame.midX >= visibleLeftEdge && item.frame.midX <= screenCG.maxX

        if isCurrentlyVisible {
            await performClick(at: CGPoint(x: item.frame.midX, y: item.frame.midY), modifiers: modifiers, isRightClick: isRightClick)
            return
        }

        // 若被折叠/挤出可视区：临时放开分隔符使其进入菜单栏，让弹出的原生菜单/Popover 锚定在用户眼前
        let needsAlwaysReveal = item.section == .alwaysHidden
        statusBar.setTemporaryReveal(hidden: true, alwaysHidden: needsAlwaysReveal)
        hasActiveTemporaryReveal = true

        try? await Task.sleep(for: .milliseconds(90))

        // 重新扫描目标图标展开后的最新在屏位置（不依赖 AX 合成 windowID）
        let controls = statusBar.currentControlBounds()
        let refreshed = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG
        )
        let liveItem = refreshed.first(where: { $0.matchesIdentity(of: item) })
            ?? refreshed.first(where: { $0.stableKey == item.stableKey })
            ?? item

        if liveItem.frame.midX >= visibleLeftEdge && liveItem.frame.midX <= screenCG.maxX {
            await performClick(
                at: CGPoint(x: liveItem.frame.midX, y: liveItem.frame.midY),
                modifiers: modifiers,
                isRightClick: isRightClick
            )
            return
        }

        // 若即便展开仍被刘海遮挡：尝试直接通过 AXPress 触发目标菜单项（不产生屏幕跳转）
        if !isRightClick,
           let axElement = scanner.findAXElement(for: liveItem),
           AXUIElementPerformAction(axElement, kAXPressAction as CFString) == .success {
            return
        }

        // 最后兜底：直接向当前扫描坐标发送点击事件
        await performClick(
            at: CGPoint(x: liveItem.frame.midX, y: liveItem.frame.midY),
            modifiers: modifiers,
            isRightClick: isRightClick
        )
    }

    /// 交互结束（点击外部/切换窗口/自动收起）时关闭临时提位展开
    public func finishTemporaryRevealIfNeeded() {
        guard hasActiveTemporaryReveal else { return }
        hasActiveTemporaryReveal = false
        statusBar?.applyCurrentLengths()
    }

    private func performClick(
        at point: CGPoint,
        modifiers: NSEvent.ModifierFlags,
        isRightClick: Bool
    ) async {
        guard AXIsProcessTrusted(), let source = CGEventSource(stateID: .hidSystemState) else {
            return
        }

        let originalCursor = CGEvent(source: nil)?.location
        let cgFlags = Self.cgFlags(from: modifiers)
        let downType: CGEventType = isRightClick ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = isRightClick ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = isRightClick ? .right : .left

        if let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: button) {
            move.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(15))

        if let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button) {
            down.flags = cgFlags
            down.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(20))

        if let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button) {
            up.flags = cgFlags
            up.post(tap: .cghidEventTap)
        }
        try? await Task.sleep(for: .milliseconds(25))

        if let originalCursor {
            CGWarpMouseCursorPosition(originalCursor)
        }
    }

    private static func cgFlags(from modifiers: NSEvent.ModifierFlags) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        return flags
    }
}
