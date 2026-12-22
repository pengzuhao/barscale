import AppKit
import Combine
import Foundation

/// 管理菜单栏原生 NSStatusItem（零权限，专为 macOS 15 – 27 MenuBarAgent 设计）：
/// 经实测 macOS 27 对单个 NSStatusItem 有 ~50% 屏宽硬上限（超限即被踢出布局），
/// 因此在 toggleItem (`<`) 与 hiddenControlItem (`|`) 之间严格紧邻串联 6 块二进制占位项 `[520, 520, 520, 260, 130, 64]` + `24`：
/// - 单块最大 520pt，绝不触发任意显示器（MacBook 刘海屏 / 1080p / 2K / 4K）的 50% 踢出上限；
/// - 折叠态 0ms 瞬时填满 20pt ~ 2040pt 任意剩余菜单栏宽度（余隙 < 20pt），彻底隐藏界线左侧全部图标；
/// - 展开态占位块全部归零（length = 0），界线显示为克制细竖线 `|`；
/// - 编辑态界线显示清晰文字 `◀ 拖到左边折叠 |`。
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let hiddenFillerLengths: [CGFloat] = [520, 520, 520, 260, 130, 64]
    public static let alwaysHiddenFillerLengths: [CGFloat] = [520, 520, 260, 130, 64]
    public static let expandedDividerLength: CGFloat = 12
    public static let collapsedDividerLength: CGFloat = 24

    public enum AutosaveName {
        public static let toggle = "BarScale.V2.Toggle"
        public static let hiddenControl = "BarScale.V2.Divider"
        public static let alwaysHiddenControl = "BarScale.V2.AlwaysDivider"

        public static func hiddenFiller(_ index: Int) -> String {
            "BarScale.V2.Spacer.\(index)"
        }

        public static func alwaysHiddenFiller(_ index: Int) -> String {
            "BarScale.V2.AlwaysSpacer.\(index)"
        }
    }

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isAlwaysHiddenExpanded: Bool = false
    @Published public private(set) var isEditLayoutMode: Bool = false

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isAlwaysHiddenExpanded || isEditLayoutMode
    }

    public private(set) var toggleItem: NSStatusItem!
    private var hiddenFillerItems: [NSStatusItem] = []
    public private(set) var hiddenControlItem: NSStatusItem!

    private var alwaysHiddenFillerItems: [NSStatusItem] = []
    public private(set) var alwaysHiddenControlItem: NSStatusItem?

    public var onToggleHiddenRequested: (() -> Void)?
    public var onToggleAlwaysHiddenRequested: (() -> Void)?
    public var onToggleEditLayoutRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onToggleDockVisibilityRequested: (() -> Void)?
    public var onHoverEnteredToggle: (() -> Void)?
    public var onHoverExitedToggle: (() -> Void)?

    private let settings: SettingsStore
    private var hoverOverlayView: ToggleHoverOverlayView?
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore) {
        self.settings = settings
        super.init()

        createStatusItems()
        bindSettings()
        applyCurrentLengths()
    }

    public func shutdown() {
        // 占位块随进程退出由系统自动回收
    }

    /// 重置 BarScale 全部项的位置并按标准顺序重建，进入编辑模式方便立刻摆放
    public func resetControlItemPositions() {
        let defaults = UserDefaults.standard
        var names = [AutosaveName.toggle, AutosaveName.hiddenControl, AutosaveName.alwaysHiddenControl]
        names += Self.hiddenFillerLengths.indices.map { AutosaveName.hiddenFiller($0) }
        names += Self.alwaysHiddenFillerLengths.indices.map { AutosaveName.alwaysHiddenFiller($0) }

        for name in names {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
        }

        removeAllStatusItems()
        createStatusItems()

        isEditLayoutMode = true
        isHiddenExpanded = true
        isAlwaysHiddenExpanded = settings.enableAlwaysHiddenSection
        applyCurrentLengths()
        updateToggleIcon()
    }

    private func removeAllStatusItems() {
        if let item = alwaysHiddenControlItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysHiddenControlItem = nil
        }
        for item in alwaysHiddenFillerItems {
            NSStatusBar.system.removeStatusItem(item)
        }
        alwaysHiddenFillerItems.removeAll()

        if let item = hiddenControlItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        for item in hiddenFillerItems {
            NSStatusBar.system.removeStatusItem(item)
        }
        hiddenFillerItems.removeAll()

        if let item = toggleItem {
            NSStatusBar.system.removeStatusItem(item)
        }
    }

    private func createStatusItems() {
        // 严格按从右到左创建顺序，确保全部占位块紧贴在 toggleItem 与 hiddenControlItem 之间：
        // [用户拖到左侧的折叠图标]  [hiddenControlItem: ◀ 拖到左边折叠 |]  [hiddenFiller 5..0]  [toggleItem: <]  [常驻图标]
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggleItem.autosaveName = AutosaveName.toggle

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "BarScale：左键展开/收起折叠区，右键打开菜单"
            installHoverTracker(on: button)
        }

        hiddenFillerItems = Self.hiddenFillerLengths.indices.map { idx in
            let item = NSStatusBar.system.statusItem(withLength: 0)
            item.autosaveName = AutosaveName.hiddenFiller(idx)
            configureInvisibleFiller(item)
            return item
        }

        hiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
        hiddenControlItem.autosaveName = AutosaveName.hiddenControl
        configureDividerButton(
            hiddenControlItem,
            tooltip: "BarScale 折叠界线：按住 ⌘ 将想收起的图标拖到此界线左侧"
        )

        syncAlwaysHiddenItemPresence()
        updateToggleIcon()
    }

    private func syncAlwaysHiddenItemPresence() {
        if settings.enableAlwaysHiddenSection {
            if alwaysHiddenControlItem == nil {
                alwaysHiddenFillerItems = Self.alwaysHiddenFillerLengths.indices.map { idx in
                    let item = NSStatusBar.system.statusItem(withLength: 0)
                    item.autosaveName = AutosaveName.alwaysHiddenFiller(idx)
                    configureInvisibleFiller(item)
                    return item
                }
                let item = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
                item.autosaveName = AutosaveName.alwaysHiddenControl
                configureDividerButton(
                    item,
                    tooltip: "BarScale 永久隐藏界线：按住 ⌘ 将几乎不用的图标拖到此界线左侧"
                )
                alwaysHiddenControlItem = item
            }
        } else {
            if let existing = alwaysHiddenControlItem {
                NSStatusBar.system.removeStatusItem(existing)
                alwaysHiddenControlItem = nil
            }
            for item in alwaysHiddenFillerItems {
                NSStatusBar.system.removeStatusItem(item)
            }
            alwaysHiddenFillerItems.removeAll()
            isAlwaysHiddenExpanded = false
        }
    }

    private func configureInvisibleFiller(_ item: NSStatusItem) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        button.image = nil
        button.alphaValue = 0.0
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

    private func configureDividerButton(_ item: NSStatusItem, tooltip: String) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.toolTip = tooltip
        button.imagePosition = .imageOnly
        button.image = Self.makeVerticalDividerImage()
        button.title = ""
    }

    private static func makeVerticalDividerImage() -> NSImage {
        let size = NSSize(width: 8, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let bar = NSRect(x: 3, y: 2, width: 2, height: rect.height - 4)
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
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
            : "BarScale：左键展开/收起折叠区，右键打开菜单"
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
        if enabled {
            isHiddenExpanded = true
            isAlwaysHiddenExpanded = settings.enableAlwaysHiddenSection
        } else {
            isHiddenExpanded = false
            isAlwaysHiddenExpanded = false
        }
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

    public func applyCurrentLengths() {
        if isEditLayoutMode {
            for filler in hiddenFillerItems { filler.length = 0 }
            hiddenControlItem.length = NSStatusItem.variableLength
            if let btn = hiddenControlItem.button {
                btn.isEnabled = true
                btn.image = nil
                btn.title = " ◀ 拖到左边折叠 | "
                btn.alphaValue = 1.0
            }

            for filler in alwaysHiddenFillerItems { filler.length = 0 }
            if let alwaysItem = alwaysHiddenControlItem {
                alwaysItem.length = NSStatusItem.variableLength
                if let btn = alwaysItem.button {
                    btn.isEnabled = true
                    btn.image = nil
                    btn.title = " ◀ 永久隐藏 | "
                    btn.alphaValue = 1.0
                }
            }
            return
        }

        // 折叠区：0ms 瞬时切换
        for (idx, filler) in hiddenFillerItems.enumerated() {
            filler.length = isHiddenExpanded ? 0 : Self.hiddenFillerLengths[idx]
        }

        if let btn = hiddenControlItem.button {
            btn.isEnabled = false
            btn.title = ""
            btn.image = Self.makeVerticalDividerImage()
            btn.alphaValue = isHiddenExpanded ? 0.55 : 0.0
        }
        hiddenControlItem.length = isHiddenExpanded
            ? Self.expandedDividerLength
            : Self.collapsedDividerLength

        // 永久隐藏区
        for (idx, filler) in alwaysHiddenFillerItems.enumerated() {
            filler.length = isAlwaysHiddenExpanded ? 0 : Self.alwaysHiddenFillerLengths[idx]
        }
        if let alwaysItem = alwaysHiddenControlItem {
            if let btn = alwaysItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage()
                btn.alphaValue = isAlwaysHiddenExpanded ? 0.55 : 0.0
            }
            alwaysItem.length = isAlwaysHiddenExpanded
                ? Self.expandedDividerLength
                : Self.collapsedDividerLength
        }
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

        let editTitle = isEditLayoutMode ? "完成整理并收起" : "整理菜单栏图标（亮出「◀ 拖到左边折叠 |」）"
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
