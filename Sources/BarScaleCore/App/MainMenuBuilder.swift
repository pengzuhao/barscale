import AppKit

/// 在前台模式（显示程序坞图标）下提供标准 macOS 应用主菜单，确保 ⌘, / ⌘W / ⌘Q / 复制粘贴正常工作
@MainActor
public enum MainMenuBuilder {
    public static func installMainMenu(
        onOpenSettings: @escaping () -> Void,
        onToggleDockVisibility: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        let mainMenu = NSMenu()
        let actionBridge = MainMenuActionBridge.shared
        actionBridge.onOpenSettings = onOpenSettings
        actionBridge.onToggleDockVisibility = onToggleDockVisibility
        actionBridge.onQuit = onQuit

        // 1. BarScale 应用菜单
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "BarScale")
        appMenu.addItem(withTitle: "关于 BarScale", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(MainMenuActionBridge.openSettings), keyEquivalent: ",")
        settingsItem.target = actionBridge
        appMenu.addItem(settingsItem)

        let dockItem = NSMenuItem(title: "切换程序坞图标显示/隐藏", action: #selector(MainMenuActionBridge.toggleDockVisibility), keyEquivalent: "d")
        dockItem.keyEquivalentModifierMask = [.command, .shift]
        dockItem.target = actionBridge
        appMenu.addItem(dockItem)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 BarScale", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 BarScale", action: #selector(MainMenuActionBridge.quitApp), keyEquivalent: "q")
        quitItem.target = actionBridge
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. 编辑菜单（保证搜索框与设置页支持 ⌘C/⌘V/⌘A/⌘Z）
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. 窗口菜单
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}

@MainActor
private final class MainMenuActionBridge: NSObject {
    static let shared = MainMenuActionBridge()
    var onOpenSettings: (() -> Void)?
    var onToggleDockVisibility: (() -> Void)?
    var onQuit: (() -> Void)?

    @objc func openSettings() { onOpenSettings?() }
    @objc func toggleDockVisibility() { onToggleDockVisibility?() }
    @objc func quitApp() { onQuit?() }
}
