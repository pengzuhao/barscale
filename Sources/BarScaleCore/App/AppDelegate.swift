import AppKit
import Combine
import Foundation

/// BarScale 主应用协调器：
/// - 驱动 macOS 27 原生菜单栏显隐引擎 + 双源授权发现（辅助功能 + 完全磁盘访问）
/// - 支持前台显示程序坞 / 后台仅菜单栏无缝切换
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = SettingsStore.shared
    private let permissions = PermissionManager.shared
    private let spacingManager = MenuBarSpacingManager.shared
    private let launchAtLogin = LaunchAtLoginManager.shared

    private var discovery: MenuBarAppDiscovery!
    private var statusBar: StatusBarController!
    private var hotkeyManager: HotkeyManager!
    private var triggerManager: TriggerManager!
    private var settingsController: SettingsWindowController!
    private var cancellables: Set<AnyCancellable> = []

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") == nil {
            NSApp.applicationIconImage = AppIconRenderer.makeApplicationIcon()
        }

        MainMenuBuilder.installMainMenu(
            onOpenSettings: { [weak self] in
                self?.settingsController.show(tab: .layout)
            },
            onToggleDockVisibility: { [weak self] in
                self?.settings.showInDock.toggle()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        discovery = MenuBarAppDiscovery(permissions: permissions)
        statusBar = StatusBarController(settings: settings)
        hotkeyManager = HotkeyManager(settings: settings)
        triggerManager = TriggerManager(settings: settings, statusBar: statusBar)

        let settingsVM = SettingsViewModel(
            settings: settings,
            permissions: permissions,
            discovery: discovery,
            statusBar: statusBar,
            spacing: spacingManager,
            launchAtLogin: launchAtLogin
        )
        settingsController = SettingsWindowController(viewModel: settingsVM)

        wireCallbacks(settingsVM: settingsVM)
        bindActivationPolicy()

        applyActivationPolicy(showInDock: settings.showInDock, activate: settings.showInDock)
        if settings.showInDock {
            settingsController.show(tab: .layout)
        }
    }

    /// 关闭主窗口时不退出应用，继续在顶部菜单栏安静运行
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// 前台模式下点击程序坞（Dock）图标时重新唤起主窗口
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            settingsController.show(tab: .layout)
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        cancellables.removeAll()
        permissions.stopLiveMonitoring()
        triggerManager?.shutdown()
        hotkeyManager?.shutdown()
        discovery?.shutdown()
        statusBar?.shutdown()
    }

    private func bindActivationPolicy() {
        settings.$showInDock
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] showInDock in
                self?.applyActivationPolicy(showInDock: showInDock, activate: showInDock)
            }
            .store(in: &cancellables)
    }

    private func applyActivationPolicy(showInDock: Bool, activate: Bool) {
        let targetPolicy: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
        if showInDock {
            if NSApp.applicationIconImage == nil {
                NSApp.applicationIconImage = AppIconRenderer.makeApplicationIcon()
            }
            if activate {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func wireCallbacks(settingsVM: SettingsViewModel) {
        discovery.onAppsChanged = { [weak self] _ in
            self?.statusBar.refreshVisibilityPolicy()
        }

        statusBar.onToggleHiddenRequested = { [weak self] in
            self?.toggleHiddenSection(source: .click)
        }

        statusBar.onToggleAlwaysHiddenRequested = { [weak self] in
            self?.toggleAlwaysHiddenSection(source: .click)
        }

        statusBar.onOpenMainWindowRequested = { [weak self] in
            self?.settingsController.show(tab: .layout)
        }

        statusBar.onToggleDockVisibilityRequested = { [weak self] in
            self?.settings.showInDock.toggle()
        }

        statusBar.onApplySpacingPresetRequested = { [weak self] preset in
            guard let self else { return }
            self.spacingManager.applyPreset(preset)
            self.spacingManager.refreshSystemMenuBar()
        }

        triggerManager.onHoverExpandTriggered = { [weak self] in
            self?.expandHiddenSection(source: .hover)
        }

        triggerManager.onAutoRehideTriggered = { [weak self] in
            self?.collapseAll()
        }

        hotkeyManager.onActionTriggered = { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleHidden:
                self.toggleHiddenSection(source: .hotkey)
            case .toggleAlwaysHidden:
                self.toggleAlwaysHiddenSection(source: .hotkey)
            case .openMainWindow:
                self.settingsController.show(tab: .layout)
            }
        }

        settingsVM.onToggleHidden = { [weak self] in
            self?.toggleHiddenSection(source: .click)
        }

        settingsVM.onToggleAlwaysHidden = { [weak self] in
            self?.toggleAlwaysHiddenSection(source: .click)
        }
    }

    private func toggleHiddenSection(source: ExpandSource) {
        if statusBar.isAnyExpanded {
            collapseAll()
        } else {
            expandHiddenSection(source: source)
        }
    }

    private func expandHiddenSection(source: ExpandSource) {
        statusBar.setHiddenExpanded(true)
        triggerManager.notifyExpanded(source: source)
    }

    private func toggleAlwaysHiddenSection(source: ExpandSource) {
        if statusBar.isAlwaysHiddenExpanded {
            collapseAll()
        } else {
            statusBar.setAlwaysHiddenExpanded(true)
            triggerManager.notifyExpanded(source: source)
        }
    }

    private func collapseAll() {
        statusBar.collapseAll()
        triggerManager.notifyCollapsed()
    }
}
