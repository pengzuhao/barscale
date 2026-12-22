import AppKit
import Combine
import Foundation

/// 管理菜单栏原生 NSStatusItem（零权限，三区：常驻区 | 折叠区 | 永久隐藏区）：
/// - 每条界线仅配 1 个隐形辅助块 + 1 个界线项，展开态辅助块 length=0、界线紧凑 10pt，无多余空白缝
/// - 折叠态每条界线的两块均动态设为 `floor(screenWidth * 0.47)`（单块严格 < 50% 屏宽避免 macOS 27 踢出，两块合计覆盖 94% 屏宽），彻底藏掉左侧全部图标，不留半截断层
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let expandedDividerLength: CGFloat = 10

    public enum AutosaveName {
        public static let toggle = "BarScale.V4.Toggle"
        public static let hiddenOverflow = "BarScale.V4.Overflow"
        public static let hiddenDivider = "BarScale.V4.Divider"
        public static let alwaysOverflow = "BarScale.V4.AlwaysOverflow"
        public static let alwaysDivider = "BarScale.V4.AlwaysDivider"
    }

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isAlwaysHiddenExpanded: Bool = false
    @Published public private(set) var isEditLayoutMode: Bool = false
    @Published public private(set) var orderWarningMessage: String?

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isAlwaysHiddenExpanded || isEditLayoutMode
    }

    public private(set) var toggleItem: NSStatusItem!
    private var hiddenOverflowItem: NSStatusItem!
    public private(set) var hiddenDividerItem: NSStatusItem!

    private var alwaysOverflowItem: NSStatusItem?
    public private(set) var alwaysDividerItem: NSStatusItem?

    public var onToggleHiddenRequested: (() -> Void)?
    public var onToggleAlwaysHiddenRequested: (() -> Void)?
    public var onToggleEditLayoutRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onToggleDockVisibilityRequested: (() -> Void)?
    public var onHoverEnteredToggle: (() -> Void)?
    public var onHoverExitedToggle: (() -> Void)?

    private let settings: SettingsStore
    private var hoverOverlayView: ToggleHoverOverlayView?
    private var screenObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore) {
        self.settings = settings
        super.init()

        createStatusItems()
        bindSettings()
        observeScreenChanges()
        applyCurrentLengths()
    }

    public func shutdown() {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// 重置全部 BarScale 项的位置并按标准顺序重建，进入编辑模式方便立刻摆放
    public func resetControlItemPositions() {
        let defaults = UserDefaults.standard
        for name in [
            AutosaveName.toggle,
            AutosaveName.hiddenOverflow,
            AutosaveName.hiddenDivider,
            AutosaveName.alwaysOverflow,
            AutosaveName.alwaysDivider
        ] {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
        }

        removeAllStatusItems()
        createStatusItems()

        isEditLayoutMode = true
        isHiddenExpanded = true
        isAlwaysHiddenExpanded = settings.enableAlwaysHiddenSection
        orderWarningMessage = nil
        applyCurrentLengths()
        updateToggleIcon()
    }

    private func removeAllStatusItems() {
        if let item = alwaysDividerItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysDividerItem = nil
        }
        if let item = alwaysOverflowItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysOverflowItem = nil
        }
        if let item = hiddenDividerItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = hiddenOverflowItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = toggleItem { NSStatusBar.system.removeStatusItem(item) }
    }

    private func createStatusItems() {
        // 从右到左依次创建，确保严格紧邻：
        // [永久隐藏图标] [alwaysDivider] [alwaysOverflow] [折叠图标] [hiddenDivider] [hiddenOverflow] [toggleItem] [常驻图标]
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggleItem.autosaveName = AutosaveName.toggle
        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            installHoverTracker(on: button)
        }

        hiddenOverflowItem = NSStatusBar.system.statusItem(withLength: 0)
        hiddenOverflowItem.autosaveName = AutosaveName.hiddenOverflow
        configureInvisibleHelper(hiddenOverflowItem)

        hiddenDividerItem = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
        hiddenDividerItem.autosaveName = AutosaveName.hiddenDivider
        configureDividerButton(
            hiddenDividerItem,
            tooltip: "BarScale 折叠界线：按住 ⌘ 将想收起的图标拖到此界线左侧"
        )

        syncAlwaysHiddenItemPresence()
        updateToggleIcon()
    }

    private func syncAlwaysHiddenItemPresence() {
        if settings.enableAlwaysHiddenSection {
            if alwaysOverflowItem == nil {
                let helper = NSStatusBar.system.statusItem(withLength: 0)
                helper.autosaveName = AutosaveName.alwaysOverflow
                configureInvisibleHelper(helper)
                alwaysOverflowItem = helper
            }
            if alwaysDividerItem == nil {
                let divider = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
                divider.autosaveName = AutosaveName.alwaysDivider
                configureDividerButton(
                    divider,
                    tooltip: "BarScale 永久隐藏界线：按住 ⌘ 将几乎不用的图标拖到此界线左侧（Option+点击主按钮可展开）"
                )
                alwaysDividerItem = divider
            }
        } else {
            if let existing = alwaysDividerItem {
                NSStatusBar.system.removeStatusItem(existing)
                alwaysDividerItem = nil
            }
            if let existing = alwaysOverflowItem {
                NSStatusBar.system.removeStatusItem(existing)
                alwaysOverflowItem = nil
            }
            isAlwaysHiddenExpanded = false
        }
    }

    private func configureInvisibleHelper(_ item: NSStatusItem) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        button.image = nil
        button.alphaValue = 0.0
    }

    private func configureDividerButton(_ item: NSStatusItem, tooltip: String) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = Self.makeVerticalDividerImage()
        button.toolTip = tooltip
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isEditLayoutMode else { return }
                self.applyCurrentLengths()
            }
        }
    }

    private func installHoverTracker(on button: NSStatusBarButton) {
        hoverOverlayView?.removeFromSuperview()
        let overlay = ToggleHoverOverlayView(frame: button.bounds)
        overlay.autoresizingMask = [.width, .height]
        overlay.onMouseEntered = { [weak self] in
            self?.onHoverEnteredToggle?()
        }
        overlay.onMouseExited = { [weak self] in
            self?.onHoverExitedToggle?()
        }
        button.addSubview(overlay)
        hoverOverlayView = overlay
    }

    private static func makeVerticalDividerImage() -> NSImage {
        let size = NSSize(width: 6, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let bar = NSRect(x: 2, y: 2, width: 1.8, height: rect.height - 4)
            NSBezierPath(roundedRect: bar, xRadius: 0.9, yRadius: 0.9).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private func bindSettings() {
        settings.$toggleIconStyle
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleIcon()
            }
            .store(in: &cancellables)

        settings.$enableAlwaysHiddenSection
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncAlwaysHiddenItemPresence()
                self.applyCurrentLengths()
            }
            .store(in: &cancellables)
    }

    public func updateToggleIcon() {
        guard let button = toggleItem.button else { return }
        let symbol = isEditLayoutMode
            ? "checkmark.circle.fill"
            : settings.toggleIconStyle.symbolName(isExpanded: isAnyExpanded)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BarScale")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.toolTip = isEditLayoutMode
            ? "点击完成布局编辑并收起菜单栏"
            : "BarScale：左键展开/收起折叠区，Option+左键切换永久隐藏区，右键打开菜单"
    }

    public func setHiddenExpanded(_ expanded: Bool) {
        isEditLayoutMode = false
        isHiddenExpanded = expanded
        if !expanded {
            isAlwaysHiddenExpanded = false
        }
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func setAlwaysHiddenExpanded(_ expanded: Bool) {
        guard settings.enableAlwaysHiddenSection else {
            setHiddenExpanded(expanded)
            return
        }
        isEditLayoutMode = false
        isAlwaysHiddenExpanded = expanded
        if expanded {
            isHiddenExpanded = true
        }
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func setEditLayoutMode(_ enabled: Bool) {
        isEditLayoutMode = enabled
        isHiddenExpanded = enabled
        isAlwaysHiddenExpanded = enabled && settings.enableAlwaysHiddenSection
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func collapseAll() {
        isEditLayoutMode = false
        isHiddenExpanded = false
        isAlwaysHiddenExpanded = false
        applyCurrentLengths()
        updateToggleIcon()
    }

    /// 计算适配当前屏幕宽度的单块折叠长度（严格 < 50% 屏宽以避免 macOS 27 MenuBarAgent 踢出单项，两块合计覆盖 94% 屏宽）
    nonisolated public static func collapseBlockLength(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        max(420, floor(screenWidth * 0.47))
    }

    public func applyCurrentLengths() {
        if isEditLayoutMode {
            hiddenOverflowItem.length = 0
            hiddenDividerItem.length = NSStatusItem.variableLength
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = true
                btn.image = nil
                btn.title = " ◀ 折叠区 | "
                btn.alphaValue = 1.0
            }

            alwaysOverflowItem?.length = 0
            if let alwaysDivider = alwaysDividerItem {
                alwaysDivider.length = NSStatusItem.variableLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = true
                    btn.image = nil
                    btn.title = " ◀ 永久隐藏 | "
                    btn.alphaValue = 1.0
                }
            }
            return
        }

        let blockWidth = Self.collapseBlockLength(forScreenWidth: activeScreen.frame.width)

        // 1. 折叠区控制（收起前校核顺序：绝不允许界线在 toggleItem 右侧导致把 `<` 自己藏掉）
        if isHiddenExpanded {
            orderWarningMessage = nil
            hiddenOverflowItem.length = 0
            hiddenDividerItem.length = Self.expandedDividerLength
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage()
                btn.alphaValue = 0.55
            }
        } else if isDividerMisplacedRightOfToggle(hiddenDividerItem) || isDividerMisplacedRightOfToggle(hiddenOverflowItem) {
            orderWarningMessage = "检测到折叠界线被拖到了「<」主按钮右侧，为避免隐藏主按钮已暂停收起，请点击「重置界线位置」恢复顺序。"
            hiddenOverflowItem.length = 0
            hiddenDividerItem.length = Self.expandedDividerLength
        } else {
            orderWarningMessage = nil
            hiddenOverflowItem.length = blockWidth
            hiddenDividerItem.length = blockWidth
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = nil
                btn.alphaValue = 0.0
            }
        }

        // 2. 永久隐藏区控制（当折叠区展开但永久隐藏区未展开时，同样用 2 块 47% 屏宽彻底藏掉，不留半截断层）
        if let alwaysOverflow = alwaysOverflowItem, let alwaysDivider = alwaysDividerItem {
            if isAlwaysHiddenExpanded {
                alwaysOverflow.length = 0
                alwaysDivider.length = Self.expandedDividerLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = false
                    btn.title = ""
                    btn.image = Self.makeVerticalDividerImage()
                    btn.alphaValue = 0.55
                }
            } else if isHiddenExpanded {
                if isDividerMisplacedRightOfToggle(alwaysDivider) || isDividerMisplacedRightOfToggle(alwaysOverflow) {
                    orderWarningMessage = "检测到永久隐藏界线被拖到了「<」主按钮右侧，请点击「重置界线位置」恢复顺序。"
                    alwaysOverflow.length = 0
                    alwaysDivider.length = Self.expandedDividerLength
                } else {
                    alwaysOverflow.length = blockWidth
                    alwaysDivider.length = blockWidth
                    if let btn = alwaysDivider.button {
                        btn.isEnabled = false
                        btn.title = ""
                        btn.image = nil
                        btn.alphaValue = 0.0
                    }
                }
            } else {
                alwaysOverflow.length = 0
                alwaysDivider.length = Self.expandedDividerLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = false
                    btn.title = ""
                    btn.image = nil
                    btn.alphaValue = 0.0
                }
            }
        }
    }

    /// 判断某个分隔符当前是否误被拖到了 toggleItem 右侧（仅在可见窄宽下检测，避免屏外坐标误判）
    private func isDividerMisplacedRightOfToggle(_ item: NSStatusItem) -> Bool {
        guard let toggleFrame = toggleItem.button?.window?.frame,
              let itemFrame = item.button?.window?.frame,
              toggleFrame.width > 0,
              itemFrame.width > 0,
              itemFrame.width < 200
        else {
            return false
        }
        return itemFrame.minX > toggleFrame.maxX - 2
    }

    public var activeScreen: NSScreen {
        toggleItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            onToggleHiddenRequested?()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu(relativeTo: sender)
            return
        }

        if isEditLayoutMode {
            onToggleEditLayoutRequested?()
            return
        }

        if event.modifierFlags.contains(.option), settings.enableAlwaysHiddenSection {
            onToggleAlwaysHiddenRequested?()
            return
        }

        onToggleHiddenRequested?()
    }

    private func showContextMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()

        let toggleTitle = isAnyExpanded ? "收起折叠区" : "展开折叠区"
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        if settings.enableAlwaysHiddenSection {
            let alwaysTitle = isAlwaysHiddenExpanded ? "隐藏永久隐藏区" : "显示永久隐藏区（Option+点击）"
            let alwaysMenuItem = NSMenuItem(title: alwaysTitle, action: #selector(menuToggleAlwaysHidden), keyEquivalent: "")
            alwaysMenuItem.target = self
            menu.addItem(alwaysMenuItem)
        }

        let editTitle = isEditLayoutMode ? "完成整理并收起" : "整理菜单栏图标（亮出界线）"
        let editMenuItem = NSMenuItem(title: editTitle, action: #selector(menuToggleEditLayout), keyEquivalent: "")
        editMenuItem.target = self
        menu.addItem(editMenuItem)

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

        let dockTitle = settings.showInDock ? "隐藏程序坞图标（后台运行）" : "显示程序坞图标（前台运行）"
        let dockItem = NSMenuItem(title: dockTitle, action: #selector(menuToggleDock), keyEquivalent: "")
        dockItem.target = self
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "打开 BarScale 主窗口…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 BarScale", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        toggleItem.menu = menu
        button.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func menuToggleHidden() { onToggleHiddenRequested?() }
    @objc private func menuToggleAlwaysHidden() { onToggleAlwaysHiddenRequested?() }
    @objc private func menuToggleEditLayout() { onToggleEditLayoutRequested?() }

    @objc private func menuSelectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = ExpandTriggerMode(rawValue: raw) {
            settings.expandTriggerMode = mode
        }
    }

    @objc private func menuToggleDock() { onToggleDockVisibilityRequested?() }
    @objc private func menuOpenSettings() { onOpenSettingsRequested?() }

    @objc private func menuQuit() {
        collapseAll()
        NSApp.terminate(nil)
    }
}

/// 零权限悬停监测覆盖层：使用原生 NSTrackingArea，穿透所有点击事件
private final class ToggleHoverOverlayView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }
}
