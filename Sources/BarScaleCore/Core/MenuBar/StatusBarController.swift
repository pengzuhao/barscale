import AppKit
import Combine
import Foundation

/// 管理菜单栏原生 NSStatusItem（零系统隐私权限，三区：常驻区 | 折叠区 | 永久隐藏区）：
///
/// 布局（从左到右）：
/// `[永久隐藏区图标]  ⋮  [折叠区图标]  |  [常驻区图标]  <`
///
/// 核心机制：
/// - 展开时辅助占位项直接 `isVisible = false`（0.0pt 零缝隙），主界线仅保留极简原生符号 `|`（12pt）与 `⋮`（12pt），绝不在菜单栏塞入大段文字或干扰前台软件菜单；
/// - 折叠时按系统版本与所有屏幕最小宽度自适应计算安全块宽：
///   - macOS 15：单块 `10_000pt` 原生瞬时折叠；
///   - macOS 26/27+：单块 `floor(minScreenWidth * 0.46)`（严格低于所有已连显示器 50% 屏宽上限，彻底避免 `MenuBarAgent` 踢出与跨屏失效），并在辅助块未错位时协同覆盖超宽屏短菜单场景；
/// - 内置实时顺序健康校验与多屏投影命中区域计算，支持零权限精准 Hover 与防错位保护。
@MainActor
public final class StatusBarController: NSObject, ObservableObject {
    public static let expandedDividerLength: CGFloat = 12
    public static let organizingDividerLength: CGFloat = 14
    nonisolated public static let legacyCollapseLength: CGFloat = 10_000

    public enum AutosaveName {
        public static let toggle = "BarScale.V6.Toggle"
        public static let hiddenDivider = "BarScale.V6.HiddenDivider"
        public static let hiddenOverflow = "BarScale.V6.HiddenOverflow"
        public static let alwaysDivider = "BarScale.V6.AlwaysDivider"
        public static let alwaysOverflow = "BarScale.V6.AlwaysOverflow"
    }

    /// 首次启动与一键重置的默认距右缘位置（pt）：
    /// - `<` 主按钮停靠在电池/控制中心左侧（即使 14" 刘海屏有 20 个图标也永远清晰可见）
    /// - `|` 折叠界线默认位于 `<` 左侧 ~190pt（开箱即保留右侧常用图标、折叠左侧多余图标）
    /// - `⋮` 永久隐藏界线默认位于 `|` 更左侧，严格单调递进：toggle < hiddenDivider < hiddenOverflow < alwaysDivider < alwaysOverflow
    public enum DefaultPreferredPosition {
        nonisolated public static let toggle: Double = 240
        nonisolated public static let hiddenDivider: Double = 430
        nonisolated public static let hiddenOverflow: Double = 431
        nonisolated public static let alwaysDivider: Double = 620
        nonisolated public static let alwaysOverflow: Double = 621
    }

    @Published public private(set) var isHiddenExpanded: Bool = false
    @Published public private(set) var isAlwaysHiddenExpanded: Bool = false
    @Published public private(set) var isOrganizingMode: Bool = false
    @Published public private(set) var layoutHealth: MenuBarLayoutHealth = .healthy

    public var isAnyExpanded: Bool {
        isHiddenExpanded || isAlwaysHiddenExpanded || isOrganizingMode
    }

    public var orderWarningMessage: String? {
        layoutHealth.warningMessage
    }

    public private(set) var toggleItem: NSStatusItem!
    public private(set) var hiddenDividerItem: NSStatusItem!
    private var hiddenOverflowItem: NSStatusItem!

    public private(set) var alwaysDividerItem: NSStatusItem?
    private var alwaysOverflowItem: NSStatusItem?

    public var onToggleHiddenRequested: (() -> Void)?
    public var onToggleAlwaysHiddenRequested: (() -> Void)?
    public var onToggleOrganizeRequested: (() -> Void)?
    public var onResetDividersRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onToggleDockVisibilityRequested: (() -> Void)?
    public var onApplySpacingPresetRequested: ((MenuBarSpacingConfiguration) -> Void)?

    private let settings: SettingsStore
    private var screenObserver: NSObjectProtocol?
    private var appSwitchObserver: NSObjectProtocol?
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore) {
        self.settings = settings
        super.init()

        createStatusItems()
        bindSettings()
        observeSystemEvents()

        // 延迟一帧让 MenuBarAgent 完成初始位置注册后再执行首次收起，确保辅助块严格记住在界线左侧
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.applyCurrentState()
        }
    }

    public func shutdown() {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        if let obs = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appSwitchObserver = nil
        }
        removeAllStatusItems()
    }

    /// 重置全部 BarScale 项的位置并按标准右侧停靠顺序重建，立即展开界线方便 ⌘+拖动
    public func resetControlItemPositions() {
        seedDefaultPreferredPositions(forceOverwrite: true)

        removeAllStatusItems()
        createStatusItems()

        isOrganizingMode = true
        isHiddenExpanded = true
        isAlwaysHiddenExpanded = settings.enableAlwaysHiddenSection
        layoutHealth = .healthy

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.applyCurrentState()
        }
    }

    /// 首次运行（或显式重置）写入默认 Preferred Position，确保 `<` 停靠在菜单栏右侧不被刘海遮挡
    private func seedDefaultPreferredPositions(forceOverwrite: Bool) {
        let defaults = UserDefaults.standard
        let entries: [(String, Double)] = [
            (AutosaveName.toggle, DefaultPreferredPosition.toggle),
            (AutosaveName.hiddenDivider, DefaultPreferredPosition.hiddenDivider),
            (AutosaveName.hiddenOverflow, DefaultPreferredPosition.hiddenOverflow),
            (AutosaveName.alwaysDivider, DefaultPreferredPosition.alwaysDivider),
            (AutosaveName.alwaysOverflow, DefaultPreferredPosition.alwaysOverflow)
        ]
        for (name, pos) in entries {
            let posKey = "NSStatusItem Preferred Position \(name)"
            let visKey = "NSStatusItem Visible \(name)"
            if forceOverwrite || defaults.object(forKey: posKey) == nil {
                defaults.set(pos, forKey: posKey)
            }
            if forceOverwrite {
                defaults.removeObject(forKey: visKey)
            }
        }
    }

    private func removeAllStatusItems() {
        if let item = alwaysOverflowItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysOverflowItem = nil
        }
        if let item = alwaysDividerItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysDividerItem = nil
        }
        if let item = hiddenOverflowItem {
            NSStatusBar.system.removeStatusItem(item)
            hiddenOverflowItem = nil
        }
        if let item = hiddenDividerItem {
            NSStatusBar.system.removeStatusItem(item)
            hiddenDividerItem = nil
        }
        if let item = toggleItem {
            NSStatusBar.system.removeStatusItem(item)
            toggleItem = nil
        }
    }

    private func createStatusItems() {
        seedDefaultPreferredPositions(forceOverwrite: false)

        // 从右到左依次创建并显式 isVisible = true，保证 MenuBarAgent 注册严格顺序：
        // [alwaysOverflow] [alwaysDivider ⋮] [hiddenOverflow] [hiddenDivider |] [toggle <]
        toggleItem = makeStatusItem(length: NSStatusItem.squareLength, autosaveName: AutosaveName.toggle)
        if let button = toggleItem.button {
            button.target = self
            button.action = #selector(handleToggleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        hiddenDividerItem = makeStatusItem(length: Self.expandedDividerLength, autosaveName: AutosaveName.hiddenDivider)
        configureDividerButton(
            hiddenDividerItem,
            image: Self.makeVerticalDividerImage(),
            tooltip: "折叠界线「|」：按住 ⌘ 拖动此界线，界线左侧图标将自动折叠"
        )

        hiddenOverflowItem = makeStatusItem(length: 1, autosaveName: AutosaveName.hiddenOverflow)
        configureInvisibleHelper(hiddenOverflowItem)

        syncAlwaysHiddenItemPresence()
        updateToggleIcon()
    }

    private func makeStatusItem(length: CGFloat, autosaveName: String) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: length)
        item.autosaveName = autosaveName
        item.isVisible = true
        return item
    }

    private func syncAlwaysHiddenItemPresence() {
        if settings.enableAlwaysHiddenSection {
            if alwaysDividerItem == nil {
                let divider = makeStatusItem(length: Self.expandedDividerLength, autosaveName: AutosaveName.alwaysDivider)
                configureDividerButton(
                    divider,
                    image: Self.makeAlwaysHiddenDividerImage(),
                    tooltip: "永久隐藏界线「⋮」：按住 ⌘ 拖动此界线，界线左侧图标仅在 Option+点击主按钮时显示"
                )
                alwaysDividerItem = divider
            }
            if alwaysOverflowItem == nil {
                let helper = makeStatusItem(length: 1, autosaveName: AutosaveName.alwaysOverflow)
                configureInvisibleHelper(helper)
                alwaysOverflowItem = helper
            }
        } else {
            if let existing = alwaysOverflowItem {
                NSStatusBar.system.removeStatusItem(existing)
                alwaysOverflowItem = nil
            }
            if let existing = alwaysDividerItem {
                NSStatusBar.system.removeStatusItem(existing)
                alwaysDividerItem = nil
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

    private func configureDividerButton(_ item: NSStatusItem, image: NSImage, tooltip: String) {
        guard let button = item.button else { return }
        button.isEnabled = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = image
        button.toolTip = tooltip
    }

    private func observeSystemEvents() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isOrganizingMode else { return }
                self.applyCurrentState()
            }
        }

        // 前台应用切换后，菜单栏宽度可能变化（如 Finder 短菜单 ↔ IDE 长菜单），重新核对折叠状态
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isAnyExpanded else { return }
                self.applyCurrentState()
            }
        }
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    self?.applyCurrentState()
                }
            }
            .store(in: &cancellables)
    }

    /// 极简竖线界线 `|`（12pt 宽，零文字污染）
    private static func makeVerticalDividerImage(bold: Bool = false) -> NSImage {
        let size = NSSize(width: 8, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let width: CGFloat = bold ? 2.4 : 1.6
            let bar = NSRect(x: (rect.width - width) / 2, y: 2, width: width, height: rect.height - 4)
            NSBezierPath(roundedRect: bar, xRadius: width / 2, yRadius: width / 2).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 极简三点竖线界线 `⋮`（12pt 宽，一眼区分永久隐藏区）
    private static func makeAlwaysHiddenDividerImage(bold: Bool = false) -> NSImage {
        let size = NSSize(width: 8, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let dotSize: CGFloat = bold ? 2.8 : 2.2
            let x = (rect.width - dotSize) / 2
            for y in [3.0, 7.0, 11.0] as [CGFloat] {
                let dot = NSRect(x: x, y: y - dotSize / 2 + 1, width: dotSize, height: dotSize)
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    public func updateToggleIcon() {
        guard let button = toggleItem?.button else { return }
        let symbol = isOrganizingMode
            ? "checkmark.circle.fill"
            : settings.toggleIconStyle.symbolName(isExpanded: isAnyExpanded)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BarScale")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
        button.toolTip = isOrganizingMode
            ? "整理模式：按住 ⌘ 拖动「|」或「⋮」界线后，点击此处完成并收起"
            : "BarScale：点击或悬停展开折叠区，Option+点击显示永久隐藏区，右键打开菜单"
    }

    public func setHiddenExpanded(_ expanded: Bool) {
        isOrganizingMode = false
        isHiddenExpanded = expanded
        if !expanded {
            isAlwaysHiddenExpanded = false
        }
        applyCurrentState()
    }

    public func setAlwaysHiddenExpanded(_ expanded: Bool) {
        guard settings.enableAlwaysHiddenSection else {
            setHiddenExpanded(expanded)
            return
        }
        isOrganizingMode = false
        isAlwaysHiddenExpanded = expanded
        if expanded {
            isHiddenExpanded = true
        }
        applyCurrentState()
    }

    public func setOrganizingMode(_ enabled: Bool) {
        isOrganizingMode = enabled
        isHiddenExpanded = enabled
        isAlwaysHiddenExpanded = enabled && settings.enableAlwaysHiddenSection
        applyCurrentState()
    }

    public func collapseAll() {
        isOrganizingMode = false
        isHiddenExpanded = false
        isAlwaysHiddenExpanded = false
        applyCurrentState()
    }

    /// 刷新实时健康校验（例如用户刚完成 ⌘+拖动）
    public func refreshLayoutHealth() {
        layoutHealth = evaluateLayoutHealth()
    }

    /// 根据所有已连接屏幕宽度与系统版本计算单块安全折叠宽度：
    /// - macOS 15（major < 26）：直接使用 `10_000pt`
    /// - macOS 26/27+：严格取所有已连接屏幕最小宽度的 46%（严格 < 50% 上限），兼顾刘海屏与外接屏
    nonisolated public static func collapseBlockLength(
        forScreenWidths widths: [CGFloat],
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> CGFloat {
        if macOSMajorVersion < 26 {
            return legacyCollapseLength
        }
        let minWidth = widths.filter { $0 > 0 }.min() ?? 1440
        return max(420, floor(minWidth * 0.46))
    }

    /// 是否需要 macOS 26/27+ 辅助占位块协同覆盖超宽屏短菜单场景
    nonisolated public static func usesSplitOverflowHelper(
        macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> Bool {
        macOSMajorVersion >= 26
    }

    public func applyCurrentState() {
        guard toggleItem != nil, hiddenDividerItem != nil, hiddenOverflowItem != nil else { return }

        updateToggleIcon()

        let screenWidths = NSScreen.screens.map(\.frame.width)
        let blockWidth = Self.collapseBlockLength(forScreenWidths: screenWidths)
        let useOverflowHelper = Self.usesSplitOverflowHelper()

        // 1. 整理模式：同时展示清晰的 `|` 与 `⋮`，隐藏辅助占位块（0px 缝隙）
        if isOrganizingMode {
            hiddenOverflowItem.isVisible = false
            hiddenDividerItem.isVisible = true
            hiddenDividerItem.length = Self.organizingDividerLength
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage(bold: true)
                btn.alphaValue = 1.0
            }

            if let alwaysOverflow = alwaysOverflowItem, let alwaysDivider = alwaysDividerItem {
                alwaysOverflow.isVisible = false
                alwaysDivider.isVisible = true
                alwaysDivider.length = Self.organizingDividerLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = false
                    btn.title = ""
                    btn.image = Self.makeAlwaysHiddenDividerImage(bold: true)
                    btn.alphaValue = 1.0
                }
            }

            layoutHealth = evaluateLayoutHealth()
            return
        }

        // 2. 折叠区控制
        if isHiddenExpanded {
            hiddenOverflowItem.isVisible = false
            hiddenDividerItem.isVisible = true
            hiddenDividerItem.length = Self.expandedDividerLength
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage(bold: false)
                btn.alphaValue = 0.55
            }
        } else if isItemMisplacedRightOf(hiddenDividerItem, reference: toggleItem) {
            // 保护：绝不让 `|` 在 `<` 右侧时展开大宽把 `<` 自己吞掉
            layoutHealth = .hiddenDividerRightOfToggle
            hiddenOverflowItem.isVisible = false
            hiddenDividerItem.isVisible = true
            hiddenDividerItem.length = Self.expandedDividerLength
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = Self.makeVerticalDividerImage(bold: true)
                btn.alphaValue = 0.85
            }
            return
        } else {
            hiddenDividerItem.isVisible = true
            hiddenDividerItem.length = blockWidth
            if let btn = hiddenDividerItem.button {
                btn.isEnabled = false
                btn.title = ""
                btn.image = nil
                btn.alphaValue = 0.0
            }

            // 仅当辅助块仍在 `|` 左侧（未被用户单独拖开）且在 macOS 26+ 时启用协同覆盖
            if useOverflowHelper && !isItemMisplacedRightOf(hiddenOverflowItem, reference: hiddenDividerItem) {
                hiddenOverflowItem.length = blockWidth
                hiddenOverflowItem.isVisible = true
            } else {
                hiddenOverflowItem.isVisible = false
            }
        }

        // 3. 永久隐藏区控制
        if let alwaysOverflow = alwaysOverflowItem, let alwaysDivider = alwaysDividerItem {
            if isAlwaysHiddenExpanded {
                alwaysOverflow.isVisible = false
                alwaysDivider.isVisible = true
                alwaysDivider.length = Self.expandedDividerLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = false
                    btn.title = ""
                    btn.image = Self.makeAlwaysHiddenDividerImage(bold: false)
                    btn.alphaValue = 0.55
                }
            } else if isHiddenExpanded {
                if isItemMisplacedRightOf(alwaysDivider, reference: toggleItem) ||
                   isItemMisplacedRightOf(alwaysDivider, reference: hiddenDividerItem) {
                    layoutHealth = .alwaysDividerRightOfHidden
                    alwaysOverflow.isVisible = false
                    alwaysDivider.isVisible = true
                    alwaysDivider.length = Self.expandedDividerLength
                    if let btn = alwaysDivider.button {
                        btn.isEnabled = false
                        btn.title = ""
                        btn.image = Self.makeAlwaysHiddenDividerImage(bold: true)
                        btn.alphaValue = 0.85
                    }
                    return
                } else {
                    alwaysDivider.isVisible = true
                    alwaysDivider.length = blockWidth
                    if let btn = alwaysDivider.button {
                        btn.isEnabled = false
                        btn.title = ""
                        btn.image = nil
                        btn.alphaValue = 0.0
                    }
                    if useOverflowHelper && !isItemMisplacedRightOf(alwaysOverflow, reference: alwaysDivider) {
                        alwaysOverflow.length = blockWidth
                        alwaysOverflow.isVisible = true
                    } else {
                        alwaysOverflow.isVisible = false
                    }
                }
            } else {
                // 折叠区已整体收起时，永久隐藏界线恢复紧凑宽度并隐藏辅助块，避免叠加干扰
                alwaysOverflow.isVisible = false
                alwaysDivider.isVisible = true
                alwaysDivider.length = Self.expandedDividerLength
                if let btn = alwaysDivider.button {
                    btn.isEnabled = false
                    btn.title = ""
                    btn.image = nil
                    btn.alphaValue = 0.0
                }
            }
        }

        layoutHealth = evaluateLayoutHealth()
    }

    private func evaluateLayoutHealth() -> MenuBarLayoutHealth {
        guard toggleItem != nil, hiddenDividerItem != nil else { return .healthy }
        if isItemMisplacedRightOf(hiddenDividerItem, reference: toggleItem) {
            return .hiddenDividerRightOfToggle
        }
        if let alwaysDivider = alwaysDividerItem,
           isItemMisplacedRightOf(alwaysDivider, reference: hiddenDividerItem) ||
           isItemMisplacedRightOf(alwaysDivider, reference: toggleItem) {
            return .alwaysDividerRightOfHidden
        }
        return .healthy
    }

    /// 仅在两个 item 当前均为窄宽且可见时判断相对左右顺序，避免屏外或展开大宽坐标误判
    private func isItemMisplacedRightOf(_ candidate: NSStatusItem, reference: NSStatusItem) -> Bool {
        guard candidate.isVisible,
              reference.isVisible,
              let refWin = reference.button?.window,
              let candWin = candidate.button?.window,
              refWin.occlusionState.contains(.visible),
              candWin.occlusionState.contains(.visible)
        else {
            return false
        }
        let refFrame = refWin.frame
        let candFrame = candWin.frame
        guard refFrame.width > 0, refFrame.width < 120,
              candFrame.width > 0, candFrame.width < 120
        else {
            return false
        }
        return candFrame.minX > refFrame.maxX - 2
    }

    // MARK: - 多屏精准坐标与 Hover 命中检测（零权限）

    /// 计算 `<` 主按钮在所有已连接显示器顶部菜单栏上的投影命中区域（含水平容错边）
    public func toggleHitRectsOnAllScreens(horizontalPadding: CGFloat = 8) -> [NSRect] {
        guard let win = toggleItem?.button?.window,
              let hostScreen = win.screen ?? NSScreen.main ?? NSScreen.screens.first
        else {
            return []
        }
        return Self.projectedToggleHitRects(
            toggleFrame: win.frame,
            hostScreenFrame: hostScreen.frame,
            allScreens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) },
            horizontalPadding: horizontalPadding
        )
    }

    nonisolated public static func projectedToggleHitRects(
        toggleFrame: NSRect,
        hostScreenFrame: NSRect,
        allScreens: [(frame: NSRect, visibleFrame: NSRect)],
        horizontalPadding: CGFloat = 8
    ) -> [NSRect] {
        guard toggleFrame.width > 0, hostScreenFrame.width > 0 else { return [] }
        let rightOffset = hostScreenFrame.maxX - toggleFrame.maxX
        let width = max(22, toggleFrame.width)

        return allScreens.map { screen in
            let mbh = menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame)
            let x = screen.frame.maxX - rightOffset - width - horizontalPadding
            return NSRect(
                x: x,
                y: screen.frame.maxY - mbh - 2,
                width: width + horizontalPadding * 2,
                height: mbh + 2
            )
        }
    }

    public func isCursorOverToggle(_ mouseLocation: NSPoint) -> Bool {
        toggleHitRectsOnAllScreens().contains { $0.contains(mouseLocation) }
    }

    public func isCursorInAnyMenuBarStrip(_ mouseLocation: NSPoint, verticalGrace: CGFloat = 10) -> Bool {
        Self.isPointInAnyMenuBarStrip(
            mouseLocation,
            allScreens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) },
            verticalGrace: verticalGrace
        )
    }

    nonisolated public static func isPointInAnyMenuBarStrip(
        _ point: NSPoint,
        allScreens: [(frame: NSRect, visibleFrame: NSRect)],
        verticalGrace: CGFloat = 10
    ) -> Bool {
        for screen in allScreens {
            guard point.x >= screen.frame.minX && point.x <= screen.frame.maxX else { continue }
            let mbh = menuBarHeight(frame: screen.frame, visibleFrame: screen.visibleFrame)
            if point.y >= screen.frame.maxY - mbh - verticalGrace && point.y <= screen.frame.maxY + 2 {
                return true
            }
        }
        return false
    }

    /// 计算任意显示器的真实菜单栏高度（兼容副屏 visibleFrame.maxY == frame.maxY 的情况）
    nonisolated public static func menuBarHeight(frame: NSRect, visibleFrame: NSRect) -> CGFloat {
        let inferred = frame.maxY - visibleFrame.maxY
        return max(34, inferred)
    }

    // MARK: - 点击与右键菜单

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            onToggleHiddenRequested?()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu(relativeTo: sender)
            return
        }

        if isOrganizingMode {
            onToggleOrganizeRequested?()
            return
        }

        if event.modifierFlags.contains(.option), settings.enableAlwaysHiddenSection {
            onToggleAlwaysHiddenRequested?()
            return
        }

        // 若界线错位导致无法收起，点击时主动弹出右键菜单提示一键修复，绝不静默失灵
        if !isAnyExpanded && evaluateLayoutHealth() == .hiddenDividerRightOfToggle {
            layoutHealth = .hiddenDividerRightOfToggle
            showContextMenu(relativeTo: sender)
            return
        }

        onToggleHiddenRequested?()
    }

    private func showContextMenu(relativeTo button: NSStatusBarButton) {
        let menu = NSMenu()

        if !layoutHealth.isHealthy {
            let fixItem = NSMenuItem(
                title: "⚠️ 修复界线顺序（一键重置位置）",
                action: #selector(menuResetDividers),
                keyEquivalent: ""
            )
            fixItem.target = self
            menu.addItem(fixItem)
            menu.addItem(.separator())
        }

        let toggleTitle = isAnyExpanded ? "收起折叠区" : "展开折叠区"
        let toggleMenuItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleHidden), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        if settings.enableAlwaysHiddenSection {
            let alwaysTitle = isAlwaysHiddenExpanded ? "收起永久隐藏区" : "显示永久隐藏区（Option+点击）"
            let alwaysMenuItem = NSMenuItem(title: alwaysTitle, action: #selector(menuToggleAlwaysHidden), keyEquivalent: "")
            alwaysMenuItem.target = self
            menu.addItem(alwaysMenuItem)
        }

        let organizeTitle = isOrganizingMode ? "完成整理并收起" : "展开界线以便 ⌘+拖动整理"
        let organizeMenuItem = NSMenuItem(title: organizeTitle, action: #selector(menuToggleOrganize), keyEquivalent: "")
        organizeMenuItem.target = self
        menu.addItem(organizeMenuItem)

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

        let spacingParent = NSMenuItem(title: "菜单栏图标间距", action: nil, keyEquivalent: "")
        let spacingSubmenu = NSMenu()
        let presets: [(String, Int)] = [
            ("超紧凑（2pt · 容纳最多）", 0),
            ("紧凑（4pt · 推荐刘海屏）", 1),
            ("均衡（8pt）", 2),
            ("恢复系统默认", 3)
        ]
        for (title, tag) in presets {
            let item = NSMenuItem(title: title, action: #selector(menuApplySpacingPreset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            spacingSubmenu.addItem(item)
        }
        spacingParent.submenu = spacingSubmenu
        menu.addItem(spacingParent)

        let dockTitle = settings.showInDock ? "隐藏程序坞图标（后台运行）" : "显示程序坞图标（前台运行）"
        let dockItem = NSMenuItem(title: dockTitle, action: #selector(menuToggleDock), keyEquivalent: "")
        dockItem.target = self
        menu.addItem(dockItem)

        menu.addItem(.separator())

        let resetItem = NSMenuItem(title: "重置界线位置", action: #selector(menuResetDividers), keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let settingsItem = NSMenuItem(title: "打开 BarScale 设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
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
    @objc private func menuToggleOrganize() { onToggleOrganizeRequested?() }
    @objc private func menuResetDividers() { onResetDividersRequested?() }

    @objc private func menuSelectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = ExpandTriggerMode(rawValue: raw) {
            settings.expandTriggerMode = mode
        }
    }

    @objc private func menuApplySpacingPreset(_ sender: NSMenuItem) {
        let preset: MenuBarSpacingConfiguration
        switch sender.tag {
        case 0: preset = .ultraCompact
        case 1: preset = .compact
        case 2: preset = .balanced
        default: preset = .systemDefault
        }
        onApplySpacingPresetRequested?(preset)
    }

    @objc private func menuToggleDock() { onToggleDockVisibilityRequested?() }
    @objc private func menuOpenSettings() { onOpenSettingsRequested?() }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
