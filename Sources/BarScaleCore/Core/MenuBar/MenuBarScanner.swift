import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation

/// 双源菜单栏图标扫描器：
/// 1. CGWindowList (layer 25) 快速路径（macOS 15–25 及独立窗口状态项）
/// 2. AXUIElement kAXExtrasMenuBarAttribute 补充路径（兼容 macOS 26/27 MenuBarAgent 托管状态栏）
@MainActor
public final class MenuBarScanner {
    /// macOS 状态栏图标标准窗口层级 (kCGStatusWindowLevel == 25)
    public static let statusBarWindowLayer = 25

    /// 排除系统菜单栏背景/无关守护进程占位窗口
    private static let ignoredOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Spotlight",
        "Notification Center",
        "MenuBarAgent"
    ]

    /// 不可用 ⌘+拖拽移动的系统固定菜单项（如时钟、控制中心主图标）
    private static let immovableControlCenterTitles: Set<String> = [
        "Clock",
        "BentoBox",
        "Control Center"
    ]

    public init() {}

    /// 扫描全部菜单栏图标（包括被分隔符挤到屏幕外侧的折叠/永久隐藏图标）
    /// 当分隔符处于折叠态（macOS 27 钳位占位框）时，自动借助 cachedSections 准确区分折叠区与永久隐藏区
    public func scanItems(
        controls: ControlItemBounds?,
        excludingWindowIDs: Set<CGWindowID>,
        activeScreenFrameCG: CGRect? = nil,
        cachedSections: [String: MenuBarSection] = [:]
    ) -> [MenuBarItemInfo] {
        let cgItems = scanViaCGWindowList(
            controls: controls,
            excludingWindowIDs: excludingWindowIDs,
            activeScreenFrameCG: activeScreenFrameCG,
            cachedSections: cachedSections
        )
        let axItems = scanViaAccessibilityExtras(
            controls: controls,
            activeScreenFrameCG: activeScreenFrameCG,
            cachedSections: cachedSections
        )

        let merged = mergeAndDeduplicate(cgItems: cgItems, axItems: axItems)
        return merged.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.windowID < rhs.windowID
        }
    }

    private static func resolveSection(
        rect: CGRect,
        stableKey: String,
        controls: ControlItemBounds?,
        cachedSections: [String: MenuBarSection]
    ) -> MenuBarSection {
        guard let controls else { return .visible }
        if controls.hasValidExpandedSpacers {
            return MenuBarGeometry.classifySection(itemFrame: rect, controls: controls)
        }
        // 折叠态下 toggleFrame 始终准确在屏，但其左侧两个 10000pt 分隔符在 macOS 27 可能被钳位成同一占位框
        if rect.midX >= controls.toggleFrame.minX - 1 {
            return .visible
        }
        if let cached = cachedSections[stableKey], cached != .visible {
            return cached
        }
        return MenuBarGeometry.classifySection(itemFrame: rect, controls: controls)
    }

    private static func belongsToActiveScreen(_ rect: CGRect, screenCG: CGRect?) -> Bool {
        guard let screenCG else { return true }
        // 菜单栏图标 Y 应位于当前活动屏幕顶部菜单栏带内
        guard abs(rect.minY - screenCG.minY) <= 18 else { return false }
        // 允许被折叠挤到当前屏左侧屏外的图标（rect.minX < screenCG.minX），但排除落在右侧另一块外接屏上的图标
        return rect.minX < screenCG.maxX + 4
    }

    /// 路径 1：基于 CGWindowListCopyWindowInfo 扫描 layer 25 窗口
    private func scanViaCGWindowList(
        controls: ControlItemBounds?,
        excludingWindowIDs: Set<CGWindowID>,
        activeScreenFrameCG: CGRect?,
        cachedSections: [String: MenuBarSection]
    ) -> [MenuBarItemInfo] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var pidBundleCache: [pid_t: String?] = [:]
        var results: [MenuBarItemInfo] = []

        for entry in rawList {
            guard let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == Self.statusBarWindowLayer,
                  let windowNumber = entry[kCGWindowNumber as String] as? UInt32,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let ownerName = entry[kCGWindowOwnerName as String] as? String
            else {
                continue
            }

            let windowID = CGWindowID(windowNumber)
            if excludingWindowIDs.contains(windowID) { continue }
            if Self.ignoredOwnerNames.contains(ownerName) { continue }
            if ownerPID == ProcessInfo.processInfo.processIdentifier { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.width >= 4,
                  rect.height >= 12,
                  rect.height <= 64,
                  rect.width < 1200,
                  Self.belongsToActiveScreen(rect, screenCG: activeScreenFrameCG)
            else {
                continue
            }

            let title = (entry[kCGWindowName as String] as? String) ?? ""
            if ownerName == "SystemUIServer" && title == "Menubar" {
                continue
            }

            let bundleID = resolveBundleID(pid: ownerPID, cache: &pidBundleCache)
            let baseKey = bundleID ?? ownerName
            let stableKey = title.isEmpty ? baseKey : "\(baseKey)::\(title)"
            let section = Self.resolveSection(
                rect: rect,
                stableKey: stableKey,
                controls: controls,
                cachedSections: cachedSections
            )
            let isImmovable = Self.isImmovableItem(bundleID: bundleID, ownerName: ownerName, title: title)

            results.append(MenuBarItemInfo(
                windowID: windowID,
                ownerPID: ownerPID,
                ownerName: ownerName,
                bundleIdentifier: bundleID,
                title: title,
                frame: rect,
                section: section,
                isImmovableSystemItem: isImmovable
            ))
        }

        return results
    }

    /// 路径 2：基于 Accessibility kAXExtrasMenuBarAttribute 扫描所有运行中 App 的菜单栏项
    private func scanViaAccessibilityExtras(
        controls: ControlItemBounds?,
        activeScreenFrameCG: CGRect?,
        cachedSections: [String: MenuBarSection]
    ) -> [MenuBarItemInfo] {
        guard AXIsProcessTrusted() else { return [] }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        var results: [MenuBarItemInfo] = []
        var syntheticIDCounter: UInt32 = 0xF000_0000

        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            if pid == selfPID { continue }

            let ownerName = app.localizedName ?? app.bundleIdentifier ?? "App(\(pid))"
            if Self.ignoredOwnerNames.contains(ownerName) { continue }

            let axApp = AXUIElementCreateApplication(pid)
            var extrasRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &extrasRef) == .success,
                  let extrasRef
            else {
                continue
            }

            let extrasBar = extrasRef as! AXUIElement
            var childrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(extrasBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                  let children = childrenRef as? [AXUIElement],
                  !children.isEmpty
            else {
                continue
            }

            let bundleID = app.bundleIdentifier
            for child in children {
                guard let rect = Self.axFrame(of: child),
                      rect.width >= 4,
                      rect.height >= 12,
                      rect.height <= 64,
                      rect.width < 1200,
                      Self.belongsToActiveScreen(rect, screenCG: activeScreenFrameCG)
                else {
                    continue
                }

                let title = Self.axTitle(of: child)
                let baseKey = bundleID ?? ownerName
                let stableKey = title.isEmpty ? baseKey : "\(baseKey)::\(title)"
                let section = Self.resolveSection(
                    rect: rect,
                    stableKey: stableKey,
                    controls: controls,
                    cachedSections: cachedSections
                )
                let isImmovable = Self.isImmovableItem(bundleID: bundleID, ownerName: ownerName, title: title)

                syntheticIDCounter &+= 1
                results.append(MenuBarItemInfo(
                    windowID: CGWindowID(syntheticIDCounter),
                    ownerPID: pid,
                    ownerName: ownerName,
                    bundleIdentifier: bundleID,
                    title: title,
                    frame: rect,
                    section: section,
                    isImmovableSystemItem: isImmovable
                ))
            }
        }

        return results
    }

    /// 合并双源结果：优先保留拥有真实 CGWindowID 的 CG 条目，补充 AX 独有条目（避免重复）
    private func mergeAndDeduplicate(
        cgItems: [MenuBarItemInfo],
        axItems: [MenuBarItemInfo]
    ) -> [MenuBarItemInfo] {
        if axItems.isEmpty { return cgItems }
        if cgItems.isEmpty { return axItems }

        var merged = cgItems
        for ax in axItems {
            let duplicated = merged.contains { existing in
                existing.ownerPID == ax.ownerPID &&
                abs(existing.frame.midX - ax.frame.midX) <= 8 &&
                abs(existing.frame.midY - ax.frame.midY) <= 8
            }
            if !duplicated {
                merged.append(ax)
            }
        }
        return merged
    }

    private func resolveBundleID(pid: pid_t, cache: inout [pid_t: String?]) -> String? {
        if let cached = cache[pid] {
            return cached
        }
        let resolved = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        cache[pid] = resolved
        return resolved
    }

    private static func isImmovableItem(bundleID: String?, ownerName: String, title: String) -> Bool {
        let isControlCenter = bundleID == "com.apple.controlcenter"
            || ownerName == "Control Center"
            || ownerName == "控制中心"
        guard isControlCenter else { return false }
        return immovableControlCenterTitles.contains(title)
            || title.contains("Clock")
            || title.contains("时钟")
            || title.contains("BentoBox")
    }

    public static func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef
        else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    public static func axTitle(of element: AXUIElement) -> String {
        for attr in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, attr as CFString, &ref) == .success,
               let str = ref as? String,
               !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return str
            }
        }
        return ""
    }

    /// 查找指定图标对应的 AXUIElement，供 AXPress 兜底点击使用
    public func findAXElement(for item: MenuBarItemInfo) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        let axApp = AXUIElementCreateApplication(item.ownerPID)
        var extrasRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXExtrasMenuBarAttribute as CFString, &extrasRef) == .success,
              let extrasRef
        else {
            return nil
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extrasRef as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement]
        else {
            return nil
        }

        // 先精确匹配位置，再按标题匹配
        if let byFrame = children.first(where: { child in
            guard let rect = Self.axFrame(of: child) else { return false }
            return abs(rect.midX - item.frame.midX) <= 10 && abs(rect.midY - item.frame.midY) <= 10
        }) {
            return byFrame
        }

        if !item.title.isEmpty,
           let byTitle = children.first(where: { Self.axTitle(of: $0) == item.title }) {
            return byTitle
        }

        return children.first
    }

    /// 借助辅助功能查询当前前台 App 左侧菜单项的最右边界 X，用于无刘海屏精确测算可用空间
    public func frontmostAppMenuMaxX() -> CGFloat? {
        guard AXIsProcessTrusted(),
              let frontApp = NSWorkspace.shared.frontmostApplication
        else {
            return nil
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        var menuBarObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXMenuBarAttribute as CFString, &menuBarObj) == .success,
              let menuBarObj
        else {
            return nil
        }

        let menuBar = menuBarObj as! AXUIElement
        var childrenObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &childrenObj) == .success,
              let children = childrenObj as? [AXUIElement],
              !children.isEmpty
        else {
            return nil
        }

        var maxX: CGFloat?
        for child in children {
            guard let rect = Self.axFrame(of: child) else { continue }
            let rightEdge = rect.maxX
            maxX = maxX.map { max($0, rightEdge) } ?? rightEdge
        }
        return maxX
    }
}
