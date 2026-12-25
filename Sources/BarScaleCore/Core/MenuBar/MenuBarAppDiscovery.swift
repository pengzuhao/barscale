import AppKit
import ApplicationServices
import Combine
import Foundation

/// 运行中菜单栏应用实时发现服务（双授权源融合）：
/// 1. 辅助功能（AXExtrasMenuBar）：实时遍历每个运行中应用的菜单栏附加项，拿到最准确的当前在栏图标与水平坐标；
/// 2. macOS 27 系统菜单栏注册表（com.apple.MenuBar.plist + group.com.apple.controlcenter.plist）：
///    结合 NSWorkspace.runningApplications 补全所有已注册菜单栏应用（含系统隔离场景下的第三方图标）并解析真实排序；
/// 3. 自动将 Helper 进程（如 Lark Helper）映射回宿主应用真实名称与清晰图标。
@MainActor
public final class MenuBarAppDiscovery: ObservableObject {
    @Published public private(set) var apps: [MenuBarAppEntry] = []
    @Published public private(set) var lastScanTime: Date?
    @Published public private(set) var usedAccessibilityScan: Bool = false
    @Published public private(set) var usedSystemRegistryScan: Bool = false

    private let permissions: PermissionManager
    private var launchObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var pendingLaunchScanTask: Task<Void, Never>?
    private var iconCache: [String: NSImage] = [:]
    private static let maxCachedIcons = 128

    /// 永不纳入用户隐藏列表的核心系统/自身进程
    private static let excludedBundleIDs: Set<String> = [
        "com.barscale.app",
        "com.apple.MenuBarAgent",
        "com.apple.controlcenter",
        "com.apple.loginwindow",
        "com.apple.WindowManager",
        "com.apple.dock",
        "com.apple.dock.extra",
        "com.apple.notificationcenterui",
        "com.apple.finder"
    ]

    /// 可选管理的系统附加项（默认归入常驻区，用户可按需移入折叠区/永久隐藏区）
    private static let optionalSystemBundleNames: [String: String] = [
        "com.apple.TextInputMenuAgent": "输入法",
        "com.apple.systemuiserver": "系统附加项（VPN / 时间机器）",
        "com.apple.campo": "Siri",
        "com.apple.Siri": "Siri"
    ]

    public var onAppsChanged: (([MenuBarAppEntry]) -> Void)?

    public init(permissions: PermissionManager) {
        self.permissions = permissions
        observeWorkspaceApps()
        scanNow()
    }

    public func shutdown() {
        pendingLaunchScanTask?.cancel()
        pendingLaunchScanTask = nil
        if let obs = launchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            launchObserver = nil
        }
        if let obs = terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            terminateObserver = nil
        }
        onAppsChanged = nil
    }

    public func icon(for entry: MenuBarAppEntry) -> NSImage {
        if let cached = iconCache[entry.bundleIdentifier] {
            return cached
        }
        if iconCache.count >= Self.maxCachedIcons {
            iconCache.removeAll(keepingCapacity: true)
        }
        let image: NSImage
        if entry.bundleIdentifier == "com.apple.TextInputMenuAgent" {
            image = NSImage(systemSymbolName: "globe", accessibilityDescription: entry.displayName)
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
        } else if entry.bundleIdentifier == "com.apple.systemuiserver" {
            image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: entry.displayName)
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
        } else if let path = entry.bundlePath {
            image = NSWorkspace.shared.icon(forFile: path)
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        image.size = NSSize(width: 24, height: 24)
        iconCache[entry.bundleIdentifier] = image
        return image
    }

    public func scanNow() {
        permissions.refresh()

        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barscale.app"
        let runningApps = NSWorkspace.shared.runningApplications

        // 1. 尝试从 macOS 27 系统菜单栏注册表读取已知菜单栏应用集合与位置
        let registryResult = Self.readSystemMenuBarRegistry()
        usedSystemRegistryScan = registryResult.succeeded

        // 2. 若已获辅助功能授权，通过 AXExtrasMenuBar 实时扫描当前菜单栏附加项
        let axPositions: [String: Double]
        if permissions.isAccessibilityGranted {
            axPositions = Self.scanAccessibilityExtras(runningApps: runningApps, ownBundleID: ownBundleID)
            usedAccessibilityScan = true
        } else {
            axPositions = [:]
            usedAccessibilityScan = false
        }

        // 3. 融合去重：优先展示真实在跑的菜单栏应用
        var discovered: [String: MenuBarAppEntry] = [:]

        for app in runningApps {
            guard let bid = app.bundleIdentifier,
                  bid != ownBundleID,
                  !Self.excludedBundleIDs.contains(bid)
            else { continue }

            let inAX = axPositions[bid] != nil
            let inRegistry = registryResult.knownBundles.contains(bid)
            guard inAX || inRegistry else { continue }

            let resolved = Self.resolveDisplayMetadata(for: app, bundleID: bid)
            let order: Double
            if let regPos = registryResult.preferredPositions[bid] {
                order = regPos
            } else if let axX = axPositions[bid] {
                // AX x 越小越靠左，转换成与 preferredPosition 同向（越大越靠左），兼容超宽/多屏高坐标
                order = max(0, 100_000 - axX)
            } else {
                order = 900
            }

            if discovered[bid] == nil {
                discovered[bid] = MenuBarAppEntry(
                    bundleIdentifier: bid,
                    displayName: resolved.displayName,
                    processName: app.localizedName ?? bid,
                    bundlePath: resolved.appBundlePath,
                    menuBarOrder: order,
                    isSystemItem: Self.optionalSystemBundleNames[bid] != nil
                )
            }
        }

        // 按菜单栏从右到左合并同宿主 .app（例如 Lark + Lark Helper → 仅显示 1 条「飞书」，并同时管理两个 Bundle ID）
        let merged = Self.deduplicateByHostApp(Array(discovered.values))
        let sorted = merged.sorted { lhs, rhs in
            if abs(lhs.menuBarOrder - rhs.menuBarOrder) > 0.5 {
                return lhs.menuBarOrder < rhs.menuBarOrder
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }

        apps = sorted
        lastScanTime = Date()
        onAppsChanged?(sorted)
    }

    /// 合并共享同一宿主 `.app` 路径的进程条目（保留菜单栏坐标更精确者为主 ID，同时纳管全部关联 Bundle ID）
    nonisolated public static func deduplicateByHostApp(_ entries: [MenuBarAppEntry]) -> [MenuBarAppEntry] {
        var byGroupKey: [String: [MenuBarAppEntry]] = [:]
        for entry in entries {
            let key: String
            if !entry.isSystemItem, let path = entry.bundlePath, path.hasSuffix(".app") {
                key = "app:\(path)"
            } else {
                key = "bid:\(entry.bundleIdentifier)"
            }
            byGroupKey[key, default: []].append(entry)
        }

        return byGroupKey.values.compactMap { group in
            guard let primary = group.min(by: { $0.menuBarOrder < $1.menuBarOrder }) else { return nil }
            let allBundles = Array(Set(group.flatMap(\.managedBundleIdentifiers))).sorted()
            return MenuBarAppEntry(
                bundleIdentifier: primary.bundleIdentifier,
                managedBundleIdentifiers: allBundles,
                displayName: primary.displayName,
                processName: primary.processName,
                bundlePath: primary.bundlePath,
                menuBarOrder: primary.menuBarOrder,
                isSystemItem: primary.isSystemItem
            )
        }
    }

    private func observeWorkspaceApps() {
        let nc = NSWorkspace.shared.notificationCenter
        launchObserver = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingLaunchScanTask?.cancel()
                self.pendingLaunchScanTask = Task { @MainActor [weak self] in
                    // 新启动的应用通常在 0.8s 内注册完 NSStatusItem（合并短时间内的批量启动）
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled else { return }
                    self?.scanNow()
                }
            }
        }

        terminateObserver = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scanNow()
            }
        }
    }

    // MARK: - Source 1: Accessibility AXExtrasMenuBar 实时扫描

    private static func scanAccessibilityExtras(
        runningApps: [NSRunningApplication],
        ownBundleID: String
    ) -> [String: Double] {
        var result: [String: Double] = [:]

        for app in runningApps {
            guard let bid = app.bundleIdentifier,
                  bid != ownBundleID,
                  !excludedBundleIDs.contains(bid)
            else { continue }

            let appAX = AXUIElementCreateApplication(app.processIdentifier)
            // 防止卡死/无响应的第三方应用阻塞主线程 IPC（默认超时 6 秒）
            AXUIElementSetMessagingTimeout(appAX, 0.15)
            var extrasRef: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(appAX, kAXExtrasMenuBarAttribute as CFString, &extrasRef)
            guard status == .success,
                  let extrasRef,
                  CFGetTypeID(extrasRef) == AXUIElementGetTypeID()
            else { continue }
            let extrasBar = extrasRef as! AXUIElement

            var childrenRef: CFTypeRef?
            let cStatus = AXUIElementCopyAttributeValue(extrasBar, kAXChildrenAttribute as CFString, &childrenRef)
            guard cStatus == .success, let children = childrenRef as? [AXUIElement], !children.isEmpty else {
                continue
            }

            var minX: Double?
            for child in children {
                var posRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef) == .success,
                   let posRef,
                   CFGetTypeID(posRef) == AXValueGetTypeID() {
                    let axVal = posRef as! AXValue
                    var pt = CGPoint.zero
                    if AXValueGetType(axVal) == .cgPoint, AXValueGetValue(axVal, .cgPoint, &pt), pt.x.isFinite {
                        let xVal = Double(pt.x)
                        minX = minX.map { min($0, xVal) } ?? xVal
                    }
                }
            }
            if let minX {
                result[bid] = minX
            } else {
                // 存在菜单栏子项但未上报有效坐标时仍记录发现（使用温和默认值）
                result[bid] = 99_100
            }
        }
        return result
    }

    // MARK: - Source 2: macOS 27 系统菜单栏注册表（com.apple.MenuBar.plist + controlcenter.plist）

    private struct SystemRegistrySnapshot {
        var succeeded: Bool
        var knownBundles: Set<String>
        var preferredPositions: [String: Double]
    }

    private static func readSystemMenuBarRegistry() -> SystemRegistrySnapshot {
        let home = NSHomeDirectory()
        var known = Set<String>()
        var positions: [String: Double] = [:]
        var succeeded = false

        // A. com.apple.MenuBar.plist -> TrailingItemPreferredPositions
        let menuBarPlistURL = URL(
            fileURLWithPath: home + "/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist"
        )
        if let dict = NSDictionary(contentsOf: menuBarPlistURL),
           let trailing = dict["TrailingItemPreferredPositions"] as? [String: Double] {
            succeeded = true
            for (key, pos) in trailing where key.hasPrefix("status:") {
                let rest = String(key.dropFirst("status:".count))
                guard let sep = rest.range(of: "::") else { continue }
                let bid = String(rest[..<sep.lowerBound])
                known.insert(bid)
                // 过滤负数异常值（如历史临时项 -962），保留正向有效菜单栏坐标
                if pos > 0 {
                    if let existing = positions[bid] {
                        positions[bid] = min(existing, pos)
                    } else {
                        positions[bid] = pos
                    }
                }
            }
        }

        // B. group.com.apple.controlcenter.plist -> trackedApplications
        let ccPlistURL = URL(
            fileURLWithPath: home + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist"
        )
        if let dict = NSDictionary(contentsOf: ccPlistURL),
           let data = dict["trackedApplications"] as? Data,
           let arr = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] {
            succeeded = true
            for entry in arr {
                if let b = entry["bundle"] as? [String: Any], let bid = b["_0"] as? String {
                    known.insert(bid)
                }
                if let loc = entry["location"] as? [String: Any],
                   let b = loc["bundle"] as? [String: Any], let bid = b["_0"] as? String {
                    known.insert(bid)
                }
            }
        }

        return SystemRegistrySnapshot(
            succeeded: succeeded,
            knownBundles: known,
            preferredPositions: positions
        )
    }

    // MARK: - Helper 进程归属宿主应用解析（如 Lark Helper → 飞书）

    private static func resolveDisplayMetadata(
        for app: NSRunningApplication,
        bundleID: String
    ) -> (displayName: String, appBundlePath: String?) {
        if let friendly = optionalSystemBundleNames[bundleID] {
            return (friendly, app.bundleURL?.path)
        }

        guard let rawURL = app.bundleURL else {
            return (app.localizedName ?? bundleID, nil)
        }

        // 若是嵌套在宿主 .app/Contents/... 内的 Helper 应用，向上回溯取宿主 .app 的名称与图标
        let hostAppURL = enclosingHostAppURL(for: rawURL) ?? rawURL
        let hostBundle = Bundle(url: hostAppURL)
        let hostName = (hostBundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (hostBundle?.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? (hostBundle?.localizedInfoDictionary?["CFBundleName"] as? String)
            ?? (hostBundle?.infoDictionary?["CFBundleName"] as? String)
            ?? app.localizedName
            ?? hostAppURL.deletingPathExtension().lastPathComponent

        return (hostName, hostAppURL.path)
    }

    /// 向上查找最外层 `.app` 宿主包路径（例如 `Lark.app/Contents/Frameworks/Lark Helper.app` → `Lark.app`）
    nonisolated public static func enclosingHostAppURL(for bundleURL: URL) -> URL? {
        let components = bundleURL.pathComponents
        var prefixPath = ""
        for comp in components {
            if comp == "/" {
                prefixPath = "/"
            } else {
                prefixPath = (prefixPath as NSString).appendingPathComponent(comp)
            }
            if comp.hasSuffix(".app") {
                return URL(fileURLWithPath: prefixPath)
            }
        }
        return nil
    }
}
