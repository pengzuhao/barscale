import AppKit
import Combine
import Foundation

/// 管理菜单栏上的 3 个原生 NSStatusItem：
/// 从右到左依次为：toggleItem -> hiddenControlItem -> alwaysHiddenControlItem
@MainActor
public final class StatusBarController: NSObject {
    public static let collapsedSpacerLength: CGFloat = 10_000
    public static let expandedHiddenSpacerLength: CGFloat = 1
    public static let expandedAlwaysHiddenSpacerLength: CGFloat = 14
    /// 布局拖拽重排期间临时给两个分隔符的宽跑道宽度，确保折叠区中缝落点绝不越界
    public static let arrangementRunwaySpacerLength: CGFloat = 28

    public enum AutosaveName {
        public static let toggle = "BarScale.Toggle"
        public static let hiddenControl = "BarScale.HiddenControl"
        public static let alwaysHiddenControl = "BarScale.AlwaysHiddenControl"
    }

    public private(set) var isHiddenInlineExpanded: Bool = false
    public private(set) var isFloatingExpanded: Bool = false
    public private(set) var isAlwaysHiddenExpanded: Bool = false

    public var isAnyExpanded: Bool {
        isHiddenInlineExpanded || isFloatingExpanded || isAlwaysHiddenExpanded
    }

    public let toggleItem: NSStatusItem
    public let hiddenControlItem: NSStatusItem
    public let alwaysHiddenControlItem: NSStatusItem

    public var onToggleHiddenRequested: (() -> Void)?
    public var onToggleAlwaysHiddenRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onOpenQuickSearchRequested: (() -> Void)?
    public var onCollapseAllRequested: (() -> Void)?
    public var onToggleDockVisibilityRequested: (() -> Void)?

    private let settings: SettingsStore
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore) {
        self.settings = settings

        // 按创建顺序：macOS 默认把后创建的图标放在左侧，因此依次创建可保证初始顺序从右到左正确
        self.toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.hiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.collapsedSpacerLength)
        self.alwaysHiddenControlItem = NSStatusBar.system.statusItem(withLength: Self.collapsedSpacerLength)

        super.init()

        configureItems()
        bindSettings()
        applyCurrentLengths()
    }

    private func configureItems() {
        toggleItem.autosaveName = AutosaveName.toggle
        hiddenControlItem.autosaveName = AutosaveName.hiddenControl
        alwaysHiddenControlItem.autosaveName = AutosaveName.alwaysHiddenControl

        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "BarScale：左键展开/收起，Option+左键切换永久隐藏区，右键打开菜单"
        }

        configureSpacerItem(hiddenControlItem, symbolName: nil)
        configureSpacerItem(alwaysHiddenControlItem, symbolName: "poweron")

        updateToggleIcon()
    }

    private func configureSpacerItem(_ item: NSStatusItem, symbolName: String?) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        if let symbolName {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .light)
            let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "BarScale Divider")?
                .withSymbolConfiguration(config)
            img?.isTemplate = true
            button.image = img
        } else {
            button.image = nil
        }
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
        let symbol = settings.toggleIconStyle.symbolName(isExpanded: isAnyExpanded)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BarScale")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
    }

    public func setHiddenInlineExpanded(_ expanded: Bool) {
        isHiddenInlineExpanded = expanded
        if expanded {
            isFloatingExpanded = false
        } else {
            isAlwaysHiddenExpanded = false
        }
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func setFloatingExpanded(_ expanded: Bool) {
        isFloatingExpanded = expanded
        if expanded {
            isHiddenInlineExpanded = false
        }
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func setAlwaysHiddenExpanded(_ expanded: Bool) {
        isAlwaysHiddenExpanded = expanded
        if expanded {
            isHiddenInlineExpanded = true
            isFloatingExpanded = false
        }
        applyCurrentLengths()
        updateToggleIcon()
    }

    public func collapseAll() {
        isHiddenInlineExpanded = false
        isFloatingExpanded = false
        isAlwaysHiddenExpanded = false
        applyCurrentLengths()
        updateToggleIcon()
    }

    /// 供布局编辑或临时提位时精确放开/恢复分隔符
    public func setTemporaryReveal(hidden: Bool, alwaysHidden: Bool) {
        hiddenControlItem.length = hidden ? Self.expandedHiddenSpacerLength : Self.collapsedSpacerLength
        alwaysHiddenControlItem.length = alwaysHidden ? Self.expandedAlwaysHiddenSpacerLength : Self.collapsedSpacerLength
        updateSpacerVisuals(alwaysHiddenVisible: alwaysHidden)
    }

    /// 布局重排专用：把两个分隔符临时展开到宽跑道（28pt），让折叠区与永久隐藏区之间有清晰落点
    public func setArrangementRunwayReveal() {
        hiddenControlItem.length = Self.arrangementRunwaySpacerLength
        alwaysHiddenControlItem.length = Self.arrangementRunwaySpacerLength
        updateSpacerVisuals(alwaysHiddenVisible: true)
    }

    public func applyCurrentLengths() {
        hiddenControlItem.length = isHiddenInlineExpanded
            ? Self.expandedHiddenSpacerLength
            : Self.collapsedSpacerLength

        alwaysHiddenControlItem.length = isAlwaysHiddenExpanded
            ? Self.expandedAlwaysHiddenSpacerLength
            : Self.collapsedSpacerLength

        updateSpacerVisuals(alwaysHiddenVisible: isAlwaysHiddenExpanded)
    }

    private func updateSpacerVisuals(alwaysHiddenVisible: Bool) {
        hiddenControlItem.button?.alphaValue = 0.0
        alwaysHiddenControlItem.button?.alphaValue = alwaysHiddenVisible ? 0.45 : 0.0
    }

    /// 返回当前三个控制项的窗口号，用于 Scanner 排除自身项（安全防溢出转换，兼容 macOS 27 占位窗口号）
    public var ownWindowIDs: Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        for item in [toggleItem, hiddenControlItem, alwaysHiddenControlItem] {
            if let num = item.button?.window?.windowNumber,
               num > 0,
               let validID = CGWindowID(exactly: num) {
                ids.insert(validID)
            }
        }
        return ids
    }

    /// 获取控制项在 CG 全局坐标系（左上角原点）的矩形
    public func currentControlBounds() -> ControlItemBounds? {
        guard let toggleWindow = toggleItem.button?.window else { return nil }
        let toggleCG = Self.appKitToCG(toggleWindow.frame)
        let hiddenCG = hiddenControlItem.button?.window.map { Self.appKitToCG($0.frame) }
        let alwaysCG = alwaysHiddenControlItem.button?.window.map { Self.appKitToCG($0.frame) }
        return ControlItemBounds(
            toggleFrame: toggleCG,
            hiddenControlFrame: hiddenCG,
            alwaysHiddenControlFrame: alwaysCG
        )
    }

    /// 当前按钮所在屏幕
    public var activeScreen: NSScreen {
        toggleItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    public static func appKitToCG(_ rect: CGRect) -> CGRect {
        // CGWindowList 使用主显示器左上角为原点，Y 向下递增；AppKit 以主显示器左下角为原点，Y 向上递增
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
        let cgY = primaryHeight - rect.maxY
        return CGRect(x: rect.minX, y: cgY, width: rect.width, height: rect.height)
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

        menu.addItem(.separator())

        // 触发方式快捷子菜单（点击 / 悬停 / 点击 + 悬停）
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

        // 前台/后台程序坞图标切换
        let dockTitle = settings.showInDock ? "隐藏程序坞图标（后台运行）" : "显示程序坞图标（前台运行）"
        let dockItem = NSMenuItem(title: dockTitle, action: #selector(menuToggleDock), keyEquivalent: "")
        dockItem.target = self
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let searchItem = NSMenuItem(title: "快速搜索图标…", action: #selector(menuQuickSearch), keyEquivalent: "k")
        searchItem.target = self
        menu.addItem(searchItem)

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

    @objc private func menuToggleHidden() {
        onToggleHiddenRequested?()
    }

    @objc private func menuToggleAlwaysHidden() {
        onToggleAlwaysHiddenRequested?()
    }

    @objc private func menuSelectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = ExpandTriggerMode(rawValue: raw) {
            settings.expandTriggerMode = mode
        }
    }

    @objc private func menuToggleDock() {
        onToggleDockVisibilityRequested?()
    }

    @objc private func menuQuickSearch() {
        onOpenQuickSearchRequested?()
    }

    @objc private func menuOpenSettings() {
        onOpenSettingsRequested?()
    }

    @objc private func menuQuit() {
        collapseAll()
        NSApp.terminate(nil)
    }
}
