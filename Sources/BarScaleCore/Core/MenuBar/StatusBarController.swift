import AppKit
import Combine
import Foundation

/// 管理菜单栏原生 NSStatusItem（零权限，默认 2 个直观控制项：主按钮 `<` + 折叠界线 `|`；可选开启第 3 个永久隐藏界线）
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let collapsedSpacerLength: CGFloat = 10_000
    public static let expandedDividerLength: CGFloat = 12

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

    /// 重置分隔符保存位置并按标准顺序重建，进入编辑模式方便立刻摆放
    public func resetControlItemPositions() {
        let defaults = UserDefaults.standard
        for name in [AutosaveName.toggle, AutosaveName.hiddenControl, AutosaveName.alwaysHiddenControl] {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
        }

        if let item = alwaysHiddenControlItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysHiddenControlItem = nil
        }
        if let item = hiddenControlItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = toggleItem { NSStatusBar.system.removeStatusItem(item) }

        createStatusItems()
        isEditLayoutMode = true
        isHiddenExpanded = true
        isAlwaysHiddenExpanded = settings.enableAlwaysHiddenSection
        applyCurrentLengths()
        updateToggleIcon()
    }

    private func createStatusItems() {
        // 按顺序创建：右为 toggleItem，紧邻其左为 hiddenControlItem
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        hiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)

        toggleItem.autosaveName = AutosaveName.toggle
        hiddenControlItem.autosaveName = AutosaveName.hiddenControl

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "BarScale：左键展开/收起折叠区，右键打开菜单"
            installHoverTracker(on: button)
        }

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
            isAlwaysHiddenExpanded = false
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

    private func configureDividerButton(_ item: NSStatusItem, tooltip: String) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.toolTip = tooltip
        button.imagePosition = .imageOnly
        button.image = Self.makeVerticalDividerImage()
        button.title = ""
    }

    /// 自绘高清晰度模板竖线（绝不依赖可能缺失的 SF Symbol，自动适配深浅色菜单栏）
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
            // 编辑模式：直接在顶部菜单栏显示清晰文字标签，抬头一眼看懂往哪拖
            hiddenControlItem.length = NSStatusItem.variableLength
            if let btn = hiddenControlItem.button {
                btn.image = nil
                btn.title = " ◀ 拖到左边折叠 | "
                btn.alphaValue = 1.0
            }

            if let alwaysItem = alwaysHiddenControlItem {
                alwaysItem.length = NSStatusItem.variableLength
                if let btn = alwaysItem.button {
                    btn.image = nil
                    btn.title = " ◀ 永久隐藏 | "
                    btn.alphaValue = 1.0
                }
            }
            return
        }

        // 非编辑模式：折叠时撑宽隐藏左侧图标；展开时显示克制的细竖线 `|`
        if let btn = hiddenControlItem.button {
            btn.title = ""
            btn.image = Self.makeVerticalDividerImage()
            btn.alphaValue = isHiddenExpanded ? 0.55 : 0.0
        }
        hiddenControlItem.length = isHiddenExpanded
            ? Self.expandedDividerLength
            : Self.collapsedSpacerLength

        if let alwaysItem = alwaysHiddenControlItem {
            if let btn = alwaysItem.button {
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage()
                btn.alphaValue = isAlwaysHiddenExpanded ? 0.55 : 0.0
            }
            alwaysItem.length = isAlwaysHiddenExpanded
                ? Self.expandedDividerLength
                : Self.collapsedSpacerLength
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
