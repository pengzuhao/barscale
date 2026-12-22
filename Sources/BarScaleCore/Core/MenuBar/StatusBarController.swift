import AppKit
import Combine
import Foundation

/// 管理菜单栏上的 3 个原生 NSStatusItem（零系统权限，100% 原生 AppKit）：
/// 从右到左依次为：toggleItem -> hiddenControlItem -> alwaysHiddenControlItem
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let collapsedSpacerLength: CGFloat = 10_000
    public static let expandedHiddenSpacerLength: CGFloat = 1
    public static let expandedAlwaysHiddenSpacerLength: CGFloat = 14
    public static let editModeDividerLength: CGFloat = 22

    public enum AutosaveName {
        public static let toggle = "BarScale.Toggle"
        public static let hiddenControl = "BarScale.HiddenControl"
        public static let alwaysHiddenControl = "BarScale.AlwaysHiddenControl"
    }

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isAlwaysHiddenExpanded: Bool = false
    @Published public private(set) var isEditLayoutMode: Bool = false

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isAlwaysHiddenExpanded || isEditLayoutMode
    }

    public private(set) var toggleItem: NSStatusItem!
    public private(set) var hiddenControlItem: NSStatusItem!
    public private(set) var alwaysHiddenControlItem: NSStatusItem!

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

    /// 重置 3 个分隔符的保存位置并按标准顺序重建（解决误拖乱序问题）
    public func resetControlItemPositions() {
        let defaults = UserDefaults.standard
        for name in [AutosaveName.toggle, AutosaveName.hiddenControl, AutosaveName.alwaysHiddenControl] {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
        }

        if let item = alwaysHiddenControlItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = hiddenControlItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = toggleItem { NSStatusBar.system.removeStatusItem(item) }

        createStatusItems()
        isEditLayoutMode = true
        isHiddenExpanded = true
        isAlwaysHiddenExpanded = true
        applyCurrentLengths()
        updateToggleIcon()
    }

    private func createStatusItems() {
        // 依次创建可保证初始顺序从右到左：toggleItem -> hiddenControlItem -> alwaysHiddenControlItem
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        hiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.expandedHiddenSpacerLength)
        alwaysHiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.expandedAlwaysHiddenSpacerLength)

        toggleItem.autosaveName = AutosaveName.toggle
        hiddenControlItem.autosaveName = AutosaveName.hiddenControl
        alwaysHiddenControlItem.autosaveName = AutosaveName.alwaysHiddenControl

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "BarScale：左键展开/收起，Option+左键切换永久隐藏区，右键打开菜单"
            installHoverTracker(on: button)
        }

        configureSpacer(hiddenControlItem, editSymbol: "line.vertical", tooltip: "折叠区分隔符：按住 ⌘ 将图标拖到它左侧即可收进折叠区")
        configureSpacer(alwaysHiddenControlItem, editSymbol: "eye.slash", tooltip: "永久隐藏分隔符：按住 ⌘ 将图标拖到它左侧即可永久隐藏")

        updateToggleIcon()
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

    private func configureSpacer(_ item: NSStatusItem, editSymbol: String, tooltip: String) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        button.toolTip = tooltip
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        let img = NSImage(systemSymbolName: editSymbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        img?.isTemplate = true
        button.image = img
    }

    private func bindSettings() {
        settings.$toggleIconStyle
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateToggleIcon()
            }
            .store(in: &cancellables)
    }

    public func updateToggleIcon() {
        guard let button = toggleItem.button else { return }
        let symbol = isEditLayoutMode
            ? "slider.horizontal.below.rectangle"
            : settings.toggleIconStyle.symbolName(isExpanded: isAnyExpanded)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BarScale")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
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
            isAlwaysHiddenExpanded = true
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
            hiddenControlItem.length = Self.editModeDividerLength
            alwaysHiddenControlItem.length = Self.editModeDividerLength
            hiddenControlItem.button?.alphaValue = 0.85
            alwaysHiddenControlItem.button?.alphaValue = 0.85
            return
        }

        hiddenControlItem.length = isHiddenExpanded
            ? Self.expandedHiddenSpacerLength
            : Self.collapsedSpacerLength

        alwaysHiddenControlItem.length = isAlwaysHiddenExpanded
            ? Self.expandedAlwaysHiddenSpacerLength
            : Self.collapsedSpacerLength

        hiddenControlItem.button?.alphaValue = 0.0
        alwaysHiddenControlItem.button?.alphaValue = isAlwaysHiddenExpanded ? 0.55 : 0.0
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

        if event.modifierFlags.contains(.option) {
            onToggleAlwaysHiddenRequested?()
            return
        }

        onToggleHiddenRequested?()
    }

    private func showContextMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()

        let toggleTitle = isAnyExpanded ? "收起菜单栏" : "展开折叠区"
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        let alwaysTitle = isAlwaysHiddenExpanded ? "隐藏永久隐藏区" : "显示永久隐藏区（Option+点击）"
        let alwaysMenuItem = NSMenuItem(title: alwaysTitle, action: #selector(menuToggleAlwaysHidden), keyEquivalent: "")
        alwaysMenuItem.target = self
        menu.addItem(alwaysMenuItem)

        let editTitle = isEditLayoutMode ? "完成布局编辑（收起分隔符）" : "编辑布局模式（亮出分隔符 ⌘+拖拽）"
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

/// 零权限悬停监测覆盖层：使用原生 NSTrackingArea，完全不拦截点击，且无需任何系统辅助功能权限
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
        // 穿透所有点击事件给底层的 NSStatusBarButton
        nil
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }
}
