import AppKit
import Combine
import Foundation

/// BarScale 主应用协调器（零系统隐私权限，支持前台显示 Dock / 后台仅菜单栏无缝切换）
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = SettingsStore.shared
    private let spacingManager = MenuBarSpacingManager.shared
    private let launchAtLogin = LaunchAtLoginManager.shared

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
                self?.settingsController.show(tab: .general)
            },
            onToggleDockVisibility: { [weak self] in
                self?.settings.showInDock.toggle()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        statusBar = StatusBarController(settings: settings)
        hotkeyManager = HotkeyManager(settings: settings)
        triggerManager = TriggerManager(settings: settings, statusBar: statusBar)

        let settingsVM = SettingsViewModel(
            settings: settings,
            statusBar: statusBar,
            spacing: spacingManager,
            launchAtLogin: launchAtLogin
        )
        settingsController = SettingsWindowController(viewModel: settingsVM)

        wireCallbacks(settingsVM: settingsVM)
        bindActivationPolicy()

        applyActivationPolicy(showInDock: settings.showInDock, activate: settings.showInDock)
        if settings.showInDock {
            settingsController.show(tab: .general)
        }
    }

    /// 关闭主窗口时不退出应用，继续在顶部菜单栏安静运行
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// 前台模式下点击程序坞（Dock）图标时重新唤起主窗口
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            settingsController.show(tab: .general)
        }
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        triggerManager?.shutdown()
        hotkeyManager?.shutdown()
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
        statusBar.onToggleHiddenRequested = { [weak self] in
            self?.toggleHiddenSection(viaHover: false)
        }

        statusBar.onToggleAlwaysHiddenRequested = { [weak self] in
            self?.toggleAlwaysHiddenSection()
        }

        statusBar.onToggleOrganizeRequested = { [weak self] in
            self?.toggleOrganizingMode()
        }

        statusBar.onResetDividersRequested = { [weak self] in
            self?.resetDividers()
        }

        statusBar.onOpenSettingsRequested = { [weak self] in
            self?.settingsController.show(tab: .general)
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
            self?.expandHiddenSection(viaHover: true)
        }

        triggerManager.onAutoRehideTriggered = { [weak self] in
            self?.collapseAll()
        }

        hotkeyManager.onActionTriggered = { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleHidden:
                self.toggleHiddenSection(viaHover: false)
            case .toggleAlwaysHidden:
                self.toggleAlwaysHiddenSection()
            case .toggleEditLayout:
                self.toggleOrganizingMode()
            }
        }

        settingsVM.onToggleHidden = { [weak self] in
            self?.toggleHiddenSection(viaHover: false)
        }

        settingsVM.onToggleAlwaysHidden = { [weak self] in
            self?.toggleAlwaysHiddenSection()
        }

        settingsVM.onToggleOrganize = { [weak self] in
            self?.toggleOrganizingMode()
        }

        settingsVM.onResetDividers = { [weak self] in
            self?.resetDividers()
        }
    }

    private func toggleHiddenSection(viaHover: Bool) {
        if statusBar.isAnyExpanded {
            collapseAll()
        } else {
            expandHiddenSection(viaHover: viaHover)
        }
    }

    private func expandHiddenSection(viaHover: Bool) {
        statusBar.setHiddenExpanded(true)
        triggerManager.notifyExpanded(viaHover: viaHover)
    }

    private func toggleAlwaysHiddenSection() {
        if statusBar.isAlwaysHiddenExpanded {
            collapseAll()
        } else {
            statusBar.setAlwaysHiddenExpanded(true)
            triggerManager.notifyExpanded(viaHover: false)
        }
    }

    private func toggleOrganizingMode() {
        if statusBar.isOrganizingMode {
            collapseAll()
        } else {
            statusBar.setOrganizingMode(true)
            triggerManager.notifyExpanded(viaHover: false)
        }
    }

    private func resetDividers() {
        statusBar.resetControlItemPositions()
        triggerManager.notifyExpanded(viaHover: false)
    }

    private func collapseAll() {
        statusBar.collapseAll()
        triggerManager.notifyCollapsed()
    }
}
