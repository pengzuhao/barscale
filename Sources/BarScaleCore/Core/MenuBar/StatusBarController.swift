import AppKit
import Combine
import Foundation

/// 极简单图标菜单栏控制器（基于 macOS 27 原生 `MBAssessmentModeAssertion` 显隐引擎）：
/// - 顶部菜单栏仅常驻 1 个极简 `<` / `>` 主开关按钮（零分隔符、零空白占位块、零遮挡应用菜单）
/// - 折叠时仅隐藏用户放入「折叠区」与「永久隐藏区」的精确 Bundle ID，其余全部运行中应用与系统图标 100% 保持正常显示
/// - 展开「折叠区」时自动释放折叠区图标，同时仍保持「永久隐藏区」收起
/// - `Option + 左键` 或快捷键可展开「永久隐藏区」，退出或崩溃时自动 100% 恢复完整菜单栏
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let toggleAutosaveName = "BarScale.Toggle"
    public static let defaultTogglePreferredPosition: Double = 240

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isAlwaysHiddenExpanded: Bool = false

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isAlwaysHiddenExpanded
    }

    public private(set) var toggleItem: NSStatusItem?

    public var onToggleHiddenRequested: (() -> Void)?
    public var onToggleAlwaysHiddenRequested: (() -> Void)?
    public var onOpenMainWindowRequested: (() -> Void)?
    public var onToggleDockVisibilityRequested: (() -> Void)?
    public var onApplySpacingPresetRequested: ((MenuBarSpacingConfiguration) -> Void)?

    private let settings: SettingsStore
    private let assertionEngine: NativeMenuBarAssertionEngine
    private var cancellables: Set<AnyCancellable> = []

    public init(
        settings: SettingsStore,
        assertionEngine: NativeMenuBarAssertionEngine = NativeMenuBarAssertionEngine()
    ) {
        self.settings = settings
        self.assertionEngine = assertionEngine
        super.init()

        createToggleItem()
        bindSettings()
        applyVisibilityPolicy()
    }

    public func shutdown() {
        cancellables.removeAll()
        assertionEngine.restoreAll()
        if let item = toggleItem {
            NSStatusBar.system.removeStatusItem(item)
            toggleItem = nil
        }
    }

    private func createToggleItem() {
        let posKey = "NSStatusItem Preferred Position \(Self.toggleAutosaveName)"
        if UserDefaults.standard.object(forKey: posKey) == nil {
            UserDefaults.standard.set(Self.defaultTogglePreferredPosition, forKey: posKey)
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = Self.toggleAutosaveName
        item.isVisible = true

        if let button = item.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // 不设置 NSStatusBarButton.toolTip：菜单栏动态展开/收起时系统会移动 NSStatusBarWindow，
            // AppKit 的 NSToolTipManager 容易丢失 mouseExited 导致气泡卡死在屏幕中央。
            button.toolTip = nil
        }
        toggleItem = item
        updateToggleIcon()
    }

    private func bindSettings() {
        settings.$toggleIconStyle
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleIcon()
            }
            .store(in: &cancellables)

        settings.$sectionAssignments
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyVisibilityPolicy()
            }
            .store(in: &cancellables)
    }

    public func updateToggleIcon() {
        guard let button = toggleItem?.button else { return }
        let symbol = settings.toggleIconStyle.symbolName(isExpanded: isAnyExpanded)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BarScale")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
    }

    public func setHiddenExpanded(_ expanded: Bool) {
        isHiddenExpanded = expanded
        if !expanded {
            isAlwaysHiddenExpanded = false
        }
        applyVisibilityPolicy()
        updateToggleIcon()
    }

    public func setAlwaysHiddenExpanded(_ expanded: Bool) {
        isAlwaysHiddenExpanded = expanded
        if expanded {
            isHiddenExpanded = true
        }
        applyVisibilityPolicy()
        updateToggleIcon()
    }

    public func collapseAll() {
        isHiddenExpanded = false
        isAlwaysHiddenExpanded = false
        applyVisibilityPolicy()
        updateToggleIcon()
    }

    /// 供应用启动/退出事件触发，确保新打开的未归类应用始终立即可见，已归类应用按分区生效
    public func refreshVisibilityPolicy() {
        applyVisibilityPolicy()
        updateToggleIcon()
    }

    /// 纯函数计算当前应放行显示的 Bundle ID 集合（返回 `nil` 表示无需隐藏任何图标，直接释放系统 Assertion）
    nonisolated public static func computeAllowedBundleIdentifiers(
        runningBundleIDs: Set<String>,
        ownBundleID: String,
        hiddenBundles: Set<String>,
        alwaysHiddenBundles: Set<String>,
        isHiddenExpanded: Bool,
        isAlwaysHiddenExpanded: Bool
    ) -> Set<String>? {
        if isAlwaysHiddenExpanded {
            return nil
        }

        let bundlesToHide: Set<String>
        if isHiddenExpanded {
            bundlesToHide = alwaysHiddenBundles
        } else {
            bundlesToHide = hiddenBundles.union(alwaysHiddenBundles)
        }

        // 若当前状态下没有任何图标需要隐藏，直接释放 Assertion，零系统开销
        if bundlesToHide.isEmpty {
            return nil
        }

        var allowed = runningBundleIDs
        allowed.insert(ownBundleID)
        allowed.subtract(bundlesToHide)
        // 绝不允许隐藏 BarScale 自身主按钮
        allowed.insert(ownBundleID)
        return allowed
    }

    private func applyVisibilityPolicy() {
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.barscale.app"
        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let hiddenBundles = settings.bundleIdentifiers(in: .hidden)
        let alwaysHiddenBundles = settings.bundleIdentifiers(in: .alwaysHidden)

        let allowed = Self.computeAllowedBundleIdentifiers(
            runningBundleIDs: runningBundleIDs,
            ownBundleID: ownBundleID,
            hiddenBundles: hiddenBundles,
            alwaysHiddenBundles: alwaysHiddenBundles,
            isHiddenExpanded: isHiddenExpanded,
            isAlwaysHiddenExpanded: isAlwaysHiddenExpanded
        )

        assertionEngine.applyAllowedBundles(allowed)
    }

    // MARK: - 多屏精准坐标与 Hover 命中检测

    public func toggleHitRectsOnAllScreens(horizontalPadding: CGFloat = 8) -> [NSRect] {
        guard let win = toggleItem?.button?.window else {
            return []
        }
        let screens = NSScreen.screens
        let containingScreen = screens.first { $0.frame.intersects(win.frame) }
        guard let hostScreen = containingScreen ?? win.screen ?? NSScreen.main ?? screens.first else {
            return []
        }
        return Self.projectedToggleHitRects(
            toggleFrame: win.frame,
            hostScreenFrame: hostScreen.frame,
            allScreens: screens.map { ($0.frame, $0.visibleFrame) },
            horizontalPadding: horizontalPadding
        )
    }

    nonisolated public static func projectedToggleHitRects(
        toggleFrame: NSRect,
        hostScreenFrame: NSRect,
        allScreens: [(frame: NSRect, visibleFrame: NSRect)],
        horizontalPadding: CGFloat = 8
    ) -> [NSRect] {
        guard toggleFrame.width > 0, hostScreenFrame.width > 0 else { return [] }
        let width = max(22, toggleFrame.width)
        let rawRightOffset = hostScreenFrame.maxX - toggleFrame.maxX
        guard rawRightOffset.isFinite, rawRightOffset >= -width, rawRightOffset <= hostScreenFrame.width else {
            return []
        }
        let rightOffset = max(0, rawRightOffset)
        let safePadding = max(0, horizontalPadding.isFinite ? horizontalPadding : 8)

        return allScreens.compactMap { screen in
            guard screen.frame.width > 0, screen.frame.height > 0 else { return nil }
            let mbh = menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame)
            let hitWidth = width + safePadding * 2
            let rawX = screen.frame.maxX - rightOffset - width - safePadding
            let minX = screen.frame.minX
            let maxX = max(minX, screen.frame.maxX - hitWidth)
            let clampedX = min(max(rawX, minX), maxX)
            return NSRect(
                x: clampedX,
                y: screen.frame.maxY - mbh - 2,
                width: hitWidth,
                height: mbh + 2
            )
        }
    }

    public func isCursorOverToggle(_ mouseLocation: NSPoint) -> Bool {
        toggleHitRectsOnAllScreens().contains { $0.contains(mouseLocation) }
    }

    public func isCursorInAnyMenuBarStrip(_ mouseLocation: NSPoint, verticalGrace: CGFloat = 10) -> Bool {
        Self.isPointInAnyMenuBarStrip(
            mouseLocation,
            allScreens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) },
            verticalGrace: verticalGrace
        )
    }

    nonisolated public static func isPointInAnyMenuBarStrip(
        _ point: NSPoint,
        allScreens: [(frame: NSRect, visibleFrame: NSRect)],
        verticalGrace: CGFloat = 10
    ) -> Bool {
        for screen in allScreens {
            guard point.x >= screen.frame.minX && point.x <= screen.frame.maxX else { continue }
            let mbh = menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame)
            if point.y >= screen.frame.maxY - mbh - verticalGrace && point.y <= screen.frame.maxY + 2 {
                return true
            }
        }
        return false
    }

    nonisolated public static func menuBarHeight(frame: NSRect, visibleFrame: NSRect) -> CGFloat {
        max(34, frame.maxY - visibleFrame.maxY)
    }

    // MARK: - 点击与右键菜单

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            onToggleHiddenRequested?()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu(relativeTo: sender)
            return
        }

        if event.modifierFlags.contains(.option) {
            onToggleAlwaysHiddenRequested?()
            return
        }

        onToggleHiddenRequested?()
    }

    private func showContextMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()
        let hiddenCount = settings.bundleIdentifiers(in: .hidden).count
        let alwaysCount = settings.bundleIdentifiers(in: .alwaysHidden).count

        let toggleTitle = isAnyExpanded
            ? "收起折叠区"
            : (hiddenCount > 0 ? "展开折叠区（\(hiddenCount)）" : "展开折叠区")
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        let alwaysTitle = isAlwaysHiddenExpanded
            ? "收起永久隐藏区"
            : (alwaysCount > 0 ? "显示永久隐藏区（\(alwaysCount) · Option+点击）" : "显示永久隐藏区（Option+点击）")
        let alwaysMenuItem = NSMenuItem(title: alwaysTitle, action: #selector(menuToggleAlwaysHidden), keyEquivalent: "")
        alwaysMenuItem.target = self
        menu.addItem(alwaysMenuItem)

        menu.addItem(.separator())

        let triggerParent = NSMenuItem(title: "触发展开方式", action: nil, keyEquivalent: "")
        let triggerSubmenu = NSMenu()
        for mode in ExpandTriggerMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(menuSelectTriggerMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = settings.expandTriggerMode == mode ? .on : .off
            triggerSubmenu.addItem(item)
        }
        triggerParent.submenu = triggerSubmenu
        menu.addItem(triggerParent)

        let spacingParent = NSMenuItem(title: "菜单栏图标间距", action: nil, keyEquivalent: "")
        let spacingSubmenu = NSMenu()
        for (title, tag) in [
            ("超紧凑（2pt · 容纳最多）", 0),
            ("紧凑（4pt · 推荐刘海屏）", 1),
            ("均衡（8pt）", 2),
            ("恢复系统默认", 3)
        ] {
            let item = NSMenuItem(title: title, action: #selector(menuApplySpacingPreset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            spacingSubmenu.addItem(item)
        }
        spacingParent.submenu = spacingSubmenu
        menu.addItem(spacingParent)

        let dockTitle = settings.showInDock ? "隐藏程序坞图标（后台运行）" : "显示程序坞图标（前台运行）"
        let dockItem = NSMenuItem(title: dockTitle, action: #selector(menuToggleDock), keyEquivalent: "")
        dockItem.target = self
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "管理菜单栏图标与设置…", action: #selector(menuOpenMainWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 BarScale", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        guard let toggleItem else { return }
        toggleItem.menu = menu
        button.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func menuToggleHidden() { onToggleHiddenRequested?() }
    @objc private func menuToggleAlwaysHidden() { onToggleAlwaysHiddenRequested?() }

    @objc private func menuSelectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = ExpandTriggerMode(rawValue: raw) {
            settings.expandTriggerMode = mode
        }
    }

    @objc private func menuApplySpacingPreset(_ sender: NSMenuItem) {
        let preset: MenuBarSpacingConfiguration
        switch sender.tag {
        case 0: preset = .ultraCompact
        case 1: preset = .compact
        case 2: preset = .balanced
        default: preset = .systemDefault
        }
        onApplySpacingPresetRequested?(preset)
    }

    @objc private func menuToggleDock() { onToggleDockVisibilityRequested?() }
    @objc private func menuOpenMainWindow() { onOpenMainWindowRequested?() }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
