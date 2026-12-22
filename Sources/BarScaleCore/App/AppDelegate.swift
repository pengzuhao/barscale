import AppKit
import Combine
import Foundation

/// BarScale 主应用协调器：支持前台（程序坞可见）/ 后台（仅菜单栏常驻）无缝切换
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = SettingsStore.shared
    private let permissions = PermissionManager.shared
    private let spacingManager = MenuBarSpacingManager.shared
    private let launchAtLogin = LaunchAtLoginManager.shared

    private var statusBar: StatusBarController!
    private var scanner: MenuBarScanner!
    private var captureEngine: IconCaptureEngine!
    private var floatingBar: FloatingBarPanelController!
    private var clickProxy: ClickProxy!
    private var arrangementEngine: ArrangementEngine!
    private var hotkeyManager: HotkeyManager!
    private var triggerManager: TriggerManager!
    private var quickSearch: QuickSearchPanelController!
    private var settingsController: SettingsWindowController!
    /// 真实展开态下测得的各图标分区缓存（解决 macOS 27 折叠态分隔符坐标钳位问题）
    private var sectionCache: [String: MenuBarSection] = [:]
    private var cancellables: Set<AnyCancellable> = []

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        BarScaleLogger.reset()
        permissions.refresh()

        if Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") == nil {
            NSApp.applicationIconImage = AppIconRenderer.makeApplicationIcon()
        }

        MainMenuBuilder.installMainMenu(
            onOpenSettings: { [weak self] in
                self?.collapseAll()
                self?.settingsController.show(tab: .general)
            },
            onToggleDockVisibility: { [weak self] in
                self?.settings.showInDock.toggle()
            },
            onQuit: { [weak self] in
                self?.collapseAll()
                NSApp.terminate(nil)
            }
        )

        statusBar = StatusBarController(settings: settings)
        scanner = MenuBarScanner()
        captureEngine = IconCaptureEngine()
        floatingBar = FloatingBarPanelController()
        clickProxy = ClickProxy(scanner: scanner, statusBar: statusBar)
        arrangementEngine = ArrangementEngine()
        hotkeyManager = HotkeyManager(settings: settings)
        triggerManager = TriggerManager(
            settings: settings,
            statusBar: statusBar,
            floatingBar: floatingBar
        )
        quickSearch = QuickSearchPanelController()

        let settingsVM = SettingsViewModel(
            settings: settings,
            permissions: permissions,
            spacing: spacingManager,
            launchAtLogin: launchAtLogin
        )
        settingsController = SettingsWindowController(viewModel: settingsVM)

        wireCallbacks(settingsVM: settingsVM)
        bindActivationPolicy()

        // 按用户偏好决定启动时是否显示程序坞图标；前台模式下首次打开展示主管理窗口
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
        statusBar?.collapseAll()
        floatingBar?.hide()
        quickSearch?.hide()
        triggerManager?.shutdown()
        hotkeyManager?.shutdown()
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
            Task { @MainActor in
                await self?.toggleHiddenSection(viaHover: false)
            }
        }

        statusBar.onToggleAlwaysHiddenRequested = { [weak self] in
            Task { @MainActor in
                await self?.toggleAlwaysHiddenSection()
            }
        }

        statusBar.onOpenSettingsRequested = { [weak self] in
            self?.collapseAll()
            self?.settingsController.show(tab: .general)
        }

        statusBar.onOpenQuickSearchRequested = { [weak self] in
            Task { @MainActor in
                await self?.openQuickSearch()
            }
        }

        statusBar.onCollapseAllRequested = { [weak self] in
            self?.collapseAll()
        }

        statusBar.onToggleDockVisibilityRequested = { [weak self] in
            self?.settings.showInDock.toggle()
        }

        floatingBar.onItemClicked = { [weak self] item, modifiers, isRightClick in
            Task { @MainActor in
                guard let self else { return }
                self.floatingBar.hide()
                self.statusBar.setFloatingExpanded(false)
                await self.clickProxy.clickItem(item, modifiers: modifiers, isRightClick: isRightClick)
            }
        }

        floatingBar.onOpenPermissions = { [weak self] in
            self?.collapseAll()
            self?.settingsController.show(tab: .permissions)
        }

        floatingBar.onOpenSettings = { [weak self] in
            self?.collapseAll()
            self?.settingsController.show(tab: .layout)
        }

        triggerManager.onHoverExpandTriggered = { [weak self] in
            Task { @MainActor in
                await self?.expandHiddenSection(viaHover: true)
            }
        }

        triggerManager.onAutoRehideTriggered = { [weak self] in
            self?.collapseAll()
        }

        hotkeyManager.onActionTriggered = { [weak self] action in
            Task { @MainActor in
                guard let self else { return }
                switch action {
                case .toggleHidden:
                    await self.toggleHiddenSection(viaHover: false)
                case .quickSearch:
                    await self.openQuickSearch()
                case .toggleAlwaysHidden:
                    await self.toggleAlwaysHiddenSection()
                }
            }
        }

        quickSearch.onSelectItem = { [weak self] item in
            Task { @MainActor in
                guard let self else { return }
                self.quickSearch.hide()
                await self.clickProxy.clickItem(item)
            }
        }

        settingsVM.onRefreshLayout = { [weak self] in
            guard let self else { return }
            await self.refreshLayoutForSettings(settingsVM)
        }

        settingsVM.onMoveItem = { [weak self] item, targetSection in
            guard let self else { return .success(()) }
            do {
                try await self.arrangementEngine.moveItem(
                    item,
                    to: targetSection,
                    statusBar: self.statusBar,
                    scanner: self.scanner
                )
                return .success(())
            } catch {
                return .failure(error)
            }
        }
    }

    // MARK: - Core Expand / Collapse Flow

    private func toggleHiddenSection(viaHover: Bool) async {
        if statusBar.isAnyExpanded {
            collapseAll()
        } else {
            await expandHiddenSection(viaHover: viaHover)
        }
    }

    private func expandHiddenSection(viaHover: Bool) async {
        permissions.refresh()
        clickProxy.finishTemporaryRevealIfNeeded()

        let screen = statusBar.activeScreen
        let screenCG = StatusBarController.appKitToCG(screen.frame)
        if sectionCache.isEmpty && permissions.hasAccessibility {
            await seedSectionCacheIfNeeded(on: screen)
        }
        let controls = statusBar.currentControlBounds()
        let allItems = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG,
            cachedSections: sectionCache
        )
        let hiddenItems = allItems.filter { $0.section == .hidden }

        let hiddenTotalWidth = hiddenItems.reduce(CGFloat(0)) { $0 + $1.frame.width }
        let toggleMinX = controls?.toggleFrame.minX ?? (screenCG.maxX - 180)
        let metrics = MenuBarScreenMetrics.current(
            for: screen,
            toggleMinX: toggleMinX,
            frontmostAppMenuMaxX: scanner.frontmostAppMenuMaxX()
        )

        let useFloating = MenuBarGeometry.shouldUseFloatingBar(
            mode: settings.expansionMode,
            metrics: metrics,
            hiddenItemsTotalWidth: hiddenTotalWidth,
            hasScreenRecordingPermission: permissions.hasScreenRecording
        )

        if useFloating {
            await showFloatingBar(for: .hidden, preScannedItems: hiddenItems, on: screen, viaHover: viaHover)
        } else {
            floatingBar.hide()
            statusBar.setHiddenInlineExpanded(true)
            triggerManager.notifyExpanded(viaHover: viaHover)
        }
    }

    private func toggleAlwaysHiddenSection() async {
        if statusBar.isAlwaysHiddenExpanded {
            collapseAll()
            return
        }

        permissions.refresh()
        clickProxy.finishTemporaryRevealIfNeeded()

        let screen = statusBar.activeScreen
        let screenCG = StatusBarController.appKitToCG(screen.frame)
        if sectionCache.isEmpty && permissions.hasAccessibility {
            await seedSectionCacheIfNeeded(on: screen)
        }
        let controls = statusBar.currentControlBounds()
        let allItems = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG,
            cachedSections: sectionCache
        )
        let alwaysItems = allItems.filter { $0.section == .alwaysHidden }

        if settings.expansionMode == .alwaysFloating || (settings.expansionMode == .auto && permissions.hasScreenRecording && !alwaysItems.isEmpty) {
            await showFloatingBar(for: .alwaysHidden, preScannedItems: alwaysItems, on: screen, viaHover: false)
        } else {
            floatingBar.hide()
            statusBar.setAlwaysHiddenExpanded(true)
            triggerManager.notifyExpanded(viaHover: false)
        }
    }

    private func showFloatingBar(
        for section: MenuBarSection,
        preScannedItems: [MenuBarItemInfo],
        on screen: NSScreen,
        viaHover: Bool
    ) async {
        guard let toggleFrameAppKit = statusBar.toggleItem.button?.window?.frame else {
            statusBar.setHiddenInlineExpanded(true)
            return
        }

        var initialImages: [CGWindowID: NSImage] = [:]
        for item in preScannedItems {
            initialImages[item.windowID] = captureEngine.fallbackImage(for: item)
        }

        statusBar.setFloatingExpanded(true)
        floatingBar.show(
            items: preScannedItems,
            images: initialImages,
            section: section,
            hasScreenRecording: permissions.hasScreenRecording,
            anchorToggleFrameAppKit: toggleFrameAppKit,
            screen: screen
        )
        triggerManager.notifyExpanded(viaHover: viaHover)

        let scale = screen.backingScaleFactor
        let captured = await captureEngine.captureImages(for: preScannedItems, scaleFactor: scale)
        if floatingBar.isVisible {
            floatingBar.updateImages(captured)
            floatingBar.startPeriodicRefresh { [weak self] in
                guard let self, self.floatingBar.isVisible else { return }
                let updated = await self.captureEngine.captureImages(for: preScannedItems, scaleFactor: scale)
                self.floatingBar.updateImages(updated)
            }
        }
    }

    private func collapseAll() {
        floatingBar.hide()
        clickProxy.finishTemporaryRevealIfNeeded()
        statusBar.collapseAll()
        triggerManager.notifyCollapsed()
    }

    // MARK: - Quick Search & Settings Refresh

    private func openQuickSearch() async {
        if quickSearch.isVisible {
            quickSearch.hide()
            return
        }

        permissions.refresh()
        let screen = statusBar.activeScreen
        let screenCG = StatusBarController.appKitToCG(screen.frame)
        if sectionCache.isEmpty && permissions.hasAccessibility {
            await seedSectionCacheIfNeeded(on: screen)
        }
        let controls = statusBar.currentControlBounds()
        let items = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG,
            cachedSections: sectionCache
        )

        var initialImages: [CGWindowID: NSImage] = [:]
        for item in items {
            initialImages[item.windowID] = captureEngine.fallbackImage(for: item)
        }

        quickSearch.show(items: items, images: initialImages, on: screen)

        let captured = await captureEngine.captureImages(for: items, scaleFactor: screen.backingScaleFactor)
        if quickSearch.isVisible {
            quickSearch.updateImages(captured)
        }
    }

    /// 在展开宽跑道下做一次真实扫描，同时刷新分区缓存与在屏图标清晰截图，再恢复当前折叠态
    private func seedSectionCacheIfNeeded(on screen: NSScreen) async {
        guard !arrangementEngine.isBusy else { return }
        let screenCG = StatusBarController.appKitToCG(screen.frame)
        statusBar.setArrangementRunwayReveal()
        try? await Task.sleep(for: .milliseconds(150))

        let controls = statusBar.currentControlBounds()
        let items = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG
        )
        for item in items {
            sectionCache[item.stableKey] = item.section
        }
        _ = await captureEngine.captureImages(for: items, scaleFactor: screen.backingScaleFactor)
        statusBar.applyCurrentLengths()
    }

    private func refreshLayoutForSettings(_ settingsVM: SettingsViewModel) async {
        permissions.refresh()
        let screen = statusBar.activeScreen
        let screenCG = StatusBarController.appKitToCG(screen.frame)

        // 布局扫描期间瞬时展开宽跑道，拿到 macOS 27 下未经钳位的真实分隔符坐标与清晰图标截图
        let shouldTemporarilyReveal = !arrangementEngine.isBusy && !statusBar.isAlwaysHiddenExpanded
        if shouldTemporarilyReveal {
            statusBar.setArrangementRunwayReveal()
            try? await Task.sleep(for: .milliseconds(160))
        }

        let controls = statusBar.currentControlBounds()
        let items = scanner.scanItems(
            controls: controls,
            excludingWindowIDs: statusBar.ownWindowIDs,
            activeScreenFrameCG: screenCG,
            cachedSections: sectionCache
        )
        if controls?.hasValidExpandedSpacers == true {
            var nextCache: [String: MenuBarSection] = [:]
            for item in items {
                nextCache[item.stableKey] = item.section
            }
            sectionCache = nextCache
        }

        BarScaleLogger.log(
            "refreshLayout: ax=\(permissions.hasAccessibility) sr=\(permissions.hasScreenRecording) " +
            "screenCG=\(screenCG) validSpacers=\(controls?.hasValidExpandedSpacers ?? false) " +
            "controls=\(String(describing: controls)) " +
            "items=\(items.map { "\($0.ownerName)[\($0.section.rawValue)@\(Int($0.frame.midX))]" }.joined(separator: ", "))"
        )
        settingsVM.items = items

        let scale = screen.backingScaleFactor
        let captured = await captureEngine.captureImages(for: items, scaleFactor: scale)
        settingsVM.images = captured

        if shouldTemporarilyReveal {
            statusBar.applyCurrentLengths()
        }
    }
}
