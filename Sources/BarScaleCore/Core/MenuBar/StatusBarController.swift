import AppKit
import Combine
import Foundation

/// 管理菜单栏原生 NSStatusItem（零权限，极简 2 区：折叠区 | 常驻区）：
/// - 仅保留 3 个紧邻的项：toggleItem (`<`/`>`) + 1 个隐形辅助块 + dividerItem (`|` / `◀ 拖到左边折叠 |`)
/// - 展开态：辅助块 length=0，界线为紧凑细竖线 `|`，无多余空白缝，绝无中间断层
/// - 折叠态：辅助块与界线按当前屏幕宽度动态设为 `floor(screenWidth * 0.47)`（严格低于 macOS 27 单项 50% 屏宽踢出上限，两块合计覆盖 94% 屏宽），0ms 瞬时收起界线左侧所有图标
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let expandedDividerLength: CGFloat = 10

    public enum AutosaveName {
        public static let toggle = "BarScale.V3.Toggle"
        public static let overflowHelper = "BarScale.V3.Overflow"
        public static let divider = "BarScale.V3.Divider"
    }

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isEditLayoutMode: Bool = false

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isEditLayoutMode
    }

    public private(set) var toggleItem: NSStatusItem!
    private var overflowHelperItem: NSStatusItem!
    public private(set) var dividerItem: NSStatusItem!

    public var onToggleHiddenRequested: (() -> Void)?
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

    /// 重置 BarScale 项的位置并按标准顺序重建，进入编辑模式方便立刻摆放
    public func resetControlItemPositions() {
        let defaults = UserDefaults.standard
        for name in [AutosaveName.toggle, AutosaveName.overflowHelper, AutosaveName.divider] {
            defaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
        }

        if let item = dividerItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = overflowHelperItem { NSStatusBar.system.removeStatusItem(item) }
        if let item = toggleItem { NSStatusBar.system.removeStatusItem(item) }

        createStatusItems()
        isEditLayoutMode = true
        isHiddenExpanded = true
        applyCurrentLengths()
        updateToggleIcon()
    }

    private func createStatusItems() {
        // 从右到左依次创建，确保严格紧邻：[折叠图标] [dividerItem] [overflowHelperItem] [toggleItem] [常驻图标]
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        toggleItem.autosaveName = AutosaveName.toggle
        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            installHoverTracker(on: button)
        }

        overflowHelperItem = NSStatusBar.system.statusItem(withLength: 0)
        overflowHelperItem.autosaveName = AutosaveName.overflowHelper
        if let button = overflowHelperItem.button {
            button.isEnabled = false
            button.title = ""
            button.image = nil
            button.alphaValue = 0.0
        }

        dividerItem = NSStatusBar.system.statusItem(withLength: Self.expandedDividerLength)
        dividerItem.autosaveName = AutosaveName.divider
        if let button = dividerItem.button {
            button.isEnabled = false
            button.title = ""
            button.imagePosition = .imageOnly
            button.image = Self.makeVerticalDividerImage()
            button.toolTip = "BarScale 折叠界线：按住 ⌘ 将想收起的图标拖到此界线左侧"
        }

        updateToggleIcon()
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isAnyExpanded else { return }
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
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func setEditLayoutMode(_ enabled: Bool) {
        isEditLayoutMode = enabled
        isHiddenExpanded = enabled
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func collapseAll() {
        isEditLayoutMode = false
        isHiddenExpanded = false
        applyCurrentLengths()
        updateToggleIcon()
    }

    /// 计算适配当前屏幕宽度的单块折叠长度（严格 < 50% 屏宽以避免 macOS 27 MenuBarAgent 踢出单项，两块合计覆盖 94% 屏宽）
    nonisolated public static func collapseBlockLength(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        max(420, floor(screenWidth * 0.47))
    }

    public func applyCurrentLengths() {
        if isEditLayoutMode {
            overflowHelperItem.length = 0
            dividerItem.length = NSStatusItem.variableLength
            if let btn = dividerItem.button {
                btn.isEnabled = true
                btn.image = nil
                btn.title = " ◀ 拖到左边折叠 | "
                btn.alphaValue = 1.0
            }
            return
        }

        if isHiddenExpanded {
            overflowHelperItem.length = 0
            dividerItem.length = Self.expandedDividerLength
            if let btn = dividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage()
                btn.alphaValue = 0.55
            }
        } else {
            let blockWidth = Self.collapseBlockLength(forScreenWidth: activeScreen.frame.width)
            overflowHelperItem.length = blockWidth
            dividerItem.length = blockWidth
            if let btn = dividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = nil
                btn.alphaValue = 0.0
            }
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

        onToggleHiddenRequested?()
    }

    private func showContextMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()

        let toggleTitle = isAnyExpanded ? "收起折叠区" : "展开折叠区"
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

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
