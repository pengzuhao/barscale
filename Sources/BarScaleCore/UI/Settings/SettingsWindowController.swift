import AppKit
import Combine
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case layout = "图标布局"
    case general = "通用"
    case spacing = "间距压缩"
    case hotkeys = "快捷键"
    case permissions = "权限状态"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .layout: return "square.grid.2x2"
        case .general: return "slider.horizontal.3"
        case .spacing: return "arrow.left.and.right"
        case .hotkeys: return "command"
        case .permissions: return "checkmark.shield"
        }
    }
}

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .layout

    public let settings: SettingsStore
    public let permissions: PermissionManager
    public let discovery: MenuBarAppDiscovery
    public let statusBar: StatusBarController
    public let spacing: MenuBarSpacingManager
    public let launchAtLogin: LaunchAtLoginManager

    public var onToggleHidden: (() -> Void)?
    public var onToggleAlwaysHidden: (() -> Void)?

    private var cancellables: Set<AnyCancellable> = []

    public init(
        settings: SettingsStore,
        permissions: PermissionManager,
        discovery: MenuBarAppDiscovery,
        statusBar: StatusBarController,
        spacing: MenuBarSpacingManager,
        launchAtLogin: LaunchAtLoginManager
    ) {
        self.settings = settings
        self.permissions = permissions
        self.discovery = discovery
        self.statusBar = statusBar
        self.spacing = spacing
        self.launchAtLogin = launchAtLogin

        // 任一授权状态变为已授权时自动重扫菜单栏应用
        Publishers.CombineLatest(
            permissions.$isAccessibilityGranted.removeDuplicates(),
            permissions.$isFullDiskAccessGranted.removeDuplicates()
        )
        .dropFirst()
        .receive(on: RunLoop.main)
        .sink { [weak self] _, _ in
            self?.discovery.scanNow()
        }
        .store(in: &cancellables)
    }
}

@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    public let viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        super.init()
    }

    public func show(tab: SettingsTab = .layout) {
        viewModel.selectedTab = tab
        viewModel.launchAtLogin.refresh()
        viewModel.spacing.reloadFromSystem()
        viewModel.permissions.startLiveMonitoring()
        viewModel.discovery.scanNow()

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsRootView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "BarScale"
        win.minSize = NSSize(width: 700, height: 480)
        win.contentViewController = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        viewModel.permissions.stopLiveMonitoring()
    }
}

private struct SettingsRootView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $viewModel.selectedTab) { tab in
                HStack {
                    Label(tab.rawValue, systemImage: tab.symbolName)
                    if tab == .permissions && !viewModel.permissions.hasDiscoveryPermission {
                        Spacer()
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 152, ideal: 168, max: 196)
        } detail: {
            Group {
                switch viewModel.selectedTab {
                case .layout:
                    LayoutBoardTab(
                        settings: viewModel.settings,
                        permissions: viewModel.permissions,
                        discovery: viewModel.discovery,
                        statusBar: viewModel.statusBar,
                        onOpenPermissions: { viewModel.selectedTab = .permissions },
                        onToggleHidden: { viewModel.onToggleHidden?() },
                        onToggleAlwaysHidden: { viewModel.onToggleAlwaysHidden?() }
                    )
                case .general:
                    GeneralSettingsTab(
                        settings: viewModel.settings,
                        statusBar: viewModel.statusBar,
                        launchAtLogin: viewModel.launchAtLogin,
                        onToggleHidden: { viewModel.onToggleHidden?() }
                    )
                case .spacing:
                    SpacingSettingsTab(spacing: viewModel.spacing)
                case .hotkeys:
                    HotkeysSettingsTab(settings: viewModel.settings)
                case .permissions:
                    PermissionsSettingsTab(
                        permissions: viewModel.permissions,
                        discovery: viewModel.discovery
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - 1. 图标三区布局（拖拽 + 一键归类，实时生效）

private struct LayoutBoardTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var discovery: MenuBarAppDiscovery
    @ObservedObject var statusBar: StatusBarController
    let onOpenPermissions: () -> Void
    let onToggleHidden: () -> Void
    let onToggleAlwaysHidden: () -> Void

    @State private var searchText: String = ""
    @State private var statusBanner: String?

    private var filteredApps: [MenuBarAppEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return discovery.apps }
        return discovery.apps.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
        }
    }

    private func apps(in section: MenuBarSection) -> [MenuBarAppEntry] {
        filteredApps.filter { settings.section(for: $0) == section }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar

                if !permissions.hasDiscoveryPermission {
                    permissionCallout
                }

                if !permissions.isNativeEngineSupported {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text("当前系统版本未检测到 macOS 27 原生 MenuBarClientCore 引擎，原生按应用显隐仅在 macOS 27+ 上生效。")
                            .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                }

                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(MenuBarSection.allCases) { section in
                    SectionDropBoard(
                        section: section,
                        entries: apps(in: section),
                        discovery: discovery,
                        onMove: { bundleID, targetSection in
                            moveApp(bundleID: bundleID, to: targetSection)
                        }
                    )
                }
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("菜单栏三区图标管理")
                        .font(.headline)
                    Text("拖拽卡片或直接点击卡片右侧「常驻 / 折叠 / 隐藏」即可实时在顶部菜单栏生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    discovery.scanNow()
                    statusBanner = "已刷新：共识别 \(discovery.apps.count) 个运行中菜单栏应用。"
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }

                Button(statusBar.isAnyExpanded ? "收起折叠区" : "展开预览") {
                    onToggleHidden()
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索应用名称或 Bundle ID…", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.22), lineWidth: 1))

                Button("查看永久隐藏区") {
                    onToggleAlwaysHidden()
                }
                .controlSize(.small)

                Button("全部恢复常驻") {
                    settings.resetAllAssignmentsToAlwaysVisible()
                    statusBanner = "已将全部应用恢复至常驻区。"
                }
                .controlSize(.small)
                .disabled(settings.sectionAssignments.isEmpty)
            }
        }
    }

    private var permissionCallout: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("需要授予系统权限以扫描菜单栏中的运行中应用")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("请开启「完全磁盘访问权限」或「\(permissions.accessibilityPaneDisplayName)」，授权后自动识别全部图标。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("前往授权") {
                onOpenPermissions()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.32), lineWidth: 1))
    }

    private func moveApp(bundleID: String, to target: MenuBarSection) {
        if let entry = discovery.apps.first(where: { $0.bundleIdentifier == bundleID || $0.managedBundleIdentifiers.contains(bundleID) }) {
            settings.setSection(target, for: entry.managedBundleIdentifiers)
            statusBanner = "已将「\(entry.displayName)」移至\(target.displayName)（顶部菜单栏已实时同步）。"
        } else {
            settings.setSection(target, for: bundleID)
            statusBanner = "已将「\(bundleID)」移至\(target.displayName)（顶部菜单栏已实时同步）。"
        }
    }
}

private struct SectionDropBoard: View {
    let section: MenuBarSection
    let entries: [MenuBarAppEntry]
    let discovery: MenuBarAppDiscovery
    let onMove: (String, MenuBarSection) -> Void

    @State private var isTargeted: Bool = false

    private var accentTint: Color {
        switch section {
        case .alwaysVisible: return .green
        case .hidden: return .accentColor
        case .alwaysHidden: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(accentTint)
                    .frame(width: 8, height: 8)
                Text(section.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Text("(\(entries.count))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(section.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if entries.isEmpty {
                Text("拖拽任意应用行到此处，或点击右侧「\(section.shortLabel)」按钮")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(isTargeted ? accentTint : Color.secondary.opacity(0.25))
                    )
            } else {
                LazyVStack(spacing: 4) {
                    ForEach(entries) { entry in
                        AppItemRow(
                            entry: entry,
                            currentSection: section,
                            icon: discovery.icon(for: entry),
                            onSelectSection: { target in
                                onMove(entry.bundleIdentifier, target)
                            }
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isTargeted ? accentTint.opacity(0.08) : Color(nsColor: .controlBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isTargeted ? accentTint : Color.secondary.opacity(0.18), lineWidth: isTargeted ? 1.5 : 1)
        )
        .dropDestination(for: String.self) { items, _ in
            guard let bundleID = items.first else { return false }
            onMove(bundleID, section)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }
}

private struct AppItemRow: View {
    let entry: MenuBarAppEntry
    let currentSection: MenuBarSection
    let icon: NSImage
    let onSelectSection: (MenuBarSection) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)

            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5))

            Text(entry.displayName)
                .font(.system(size: 13, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)

            Text(entry.bundleIdentifier)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 12)

            HStack(spacing: 3) {
                ForEach(MenuBarSection.allCases) { sec in
                    let selected = sec == currentSection
                    Button(sec.shortLabel) {
                        if !selected {
                            onSelectSection(sec)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                    )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.14), lineWidth: 1))
        .draggable(entry.bundleIdentifier)
    }
}

// MARK: - 2. 通用设置

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var statusBar: StatusBarController
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    let onToggleHidden: () -> Void

    var body: some View {
        Form {
            Section("折叠图标触发方式") {
                Picker("展开方式", selection: $settings.expandTriggerMode) {
                    ForEach(ExpandTriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(settings.expandTriggerMode.detailDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if settings.expandTriggerMode.supportsHover {
                    HStack {
                        Text("悬停触发延迟")
                        Slider(value: $settings.hoverDelaySeconds, in: 0.05...0.8, step: 0.05)
                        Text(String(format: "%.2f 秒", settings.hoverDelaySeconds))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }

                    HStack {
                        Text("移出菜单栏收起延迟")
                        Slider(value: $settings.hoverLeaveHideDelaySeconds, in: 0.15...1.5, step: 0.05)
                        Text(String(format: "%.2f 秒", settings.hoverLeaveHideDelaySeconds))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }

            Section("运行模式与程序坞") {
                Toggle("在程序坞（Dock）显示图标（前台模式）", isOn: $settings.showInDock)
                Text(
                    settings.showInDock
                    ? "前台运行：程序坞显示图标，关闭此窗口后仍在顶部菜单栏常驻。"
                    : "后台运行：隐藏程序坞图标，仅保留顶部菜单栏入口，右键图标可随时切回。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Toggle("登录时自动启动 BarScale", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))

                if let err = launchAtLogin.lastError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("外观与自动收起") {
                HStack {
                    Picker("主按钮样式", selection: $settings.toggleIconStyle) {
                        ForEach(ToggleIconStyle.allCases) { style in
                            Label(style.displayName, systemImage: style.symbolName(isExpanded: false))
                                .tag(style)
                        }
                    }
                    Spacer()
                    Button(statusBar.isAnyExpanded ? "立即收起" : "立即展开") {
                        onToggleHidden()
                    }
                    .controlSize(.small)
                }

                Toggle("点击菜单栏以外区域自动收起", isOn: $settings.rehideOnOutsideClick)
                Toggle("切换前台应用时自动收起", isOn: $settings.rehideOnAppSwitch)
                Toggle("空闲超时自动收起", isOn: $settings.autoRehideEnabled)
                if settings.autoRehideEnabled {
                    HStack {
                        Text("空闲等待时间")
                        Slider(value: $settings.autoRehideDelaySeconds, in: 2...20, step: 1)
                        Text("\(Int(settings.autoRehideDelaySeconds)) 秒")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 3. 系统菜单栏间距压缩

private struct SpacingSettingsTab: View {
    @ObservedObject var spacing: MenuBarSpacingManager

    var body: some View {
        Form {
            Section("快捷预设（释放刘海屏空间）") {
                HStack(spacing: 8) {
                    Button("超紧凑（2pt）") {
                        spacing.applyPreset(.ultraCompact)
                    }
                    Button("紧凑（4pt · 推荐）") {
                        spacing.applyPreset(.compact)
                    }
                    Button("均衡（8pt）") {
                        spacing.applyPreset(.balanced)
                    }
                    Button("恢复系统默认") {
                        spacing.resetToSystemDefault()
                    }
                }
            }

            Section("自定义间距（单位 pt）") {
                HStack {
                    Text("图标间距 (NSStatusItemSpacing)")
                    Slider(value: $spacing.spacingValue, in: 0...24, step: 1)
                    Text("\(Int(spacing.spacingValue))")
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                HStack {
                    Text("选中内边距 (NSStatusItemSelectionPadding)")
                    Slider(value: $spacing.paddingValue, in: 0...20, step: 1)
                    Text("\(Int(spacing.paddingValue))")
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    Button("应用自定义间距") {
                        spacing.applyCurrentValues()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("刷新系统菜单栏") {
                        spacing.refreshSystemMenuBar()
                    }
                }

                if let msg = spacing.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 4. 快捷键设置

private struct HotkeysSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("全局快捷键（点击按键框即可重新录制，按 Esc 取消）") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("展开 / 收起折叠区")
                        Text("一键展开或收起折叠区图标")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleHiddenHotkey)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("展开 / 收起永久隐藏区")
                        Text("等效于按住 Option 点击菜单栏「<」图标")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleAlwaysHiddenHotkey)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("打开 BarScale 主窗口")
                        Text("快速唤起三区图标管理面板")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.openMainWindowHotkey)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 5. 权限与引擎状态

private struct PermissionsSettingsTab: View {
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var discovery: MenuBarAppDiscovery

    var body: some View {
        Form {
            if permissions.isNativeEngineSupported && permissions.isFullDiskAccessGranted {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                        Text("核心权限已就绪：已具备系统原生显隐引擎与菜单栏全量应用识别能力，可直接使用全部核心功能。")
                            .font(.caption)
                    }
                }
            }

            Section("系统原生显隐引擎") {
                PermissionRow(
                    title: "macOS 27 原生 MenuBarAgent 显隐引擎",
                    description: permissions.isNativeEngineSupported
                        ? "已就绪：直接由系统原生隐藏与重排菜单栏图标，零空白缝隙、零遮挡应用菜单，退出应用自动恢复全部图标。"
                        : "当前系统未提供 MenuBarClientCore 框架（需 macOS 27+）。",
                    status: permissions.isNativeEngineSupported ? .granted("已就绪") : .warning("不可用"),
                    primaryActionTitle: nil,
                    primaryAction: nil,
                    secondaryActionTitle: nil,
                    secondaryAction: nil
                )
            }

            Section("核心权限（推荐）") {
                PermissionRow(
                    title: "完全磁盘访问权限",
                    description: "用于读取 macOS 系统菜单栏注册表（com.apple.MenuBar.plist 与 ControlCenter），精准识别全部运行中菜单栏应用与真实排序。",
                    status: permissions.isFullDiskAccessGranted ? .granted("已授权") : .warning("未授权"),
                    primaryActionTitle: permissions.isFullDiskAccessGranted ? "前往系统设置" : "清除旧缓存并前往设置",
                    primaryAction: {
                        if permissions.isFullDiskAccessGranted {
                            permissions.openFullDiskAccessSettings()
                        } else {
                            permissions.resetAndOpenFullDiskAccessSettings()
                        }
                    },
                    secondaryActionTitle: "重新检测",
                    secondaryAction: {
                        permissions.refresh()
                        discovery.scanNow()
                    }
                )
            }

            Section("可选增强权限") {
                PermissionRow(
                    title: permissions.accessibilityPaneDisplayName,
                    description: "用于通过 AXExtrasMenuBar 实时补充扫描尚未写入系统注册表的新启动应用。已开启「完全磁盘访问权限」时本项为可选，不影响折叠与 Hover。",
                    status: permissions.isAccessibilityGranted
                        ? .granted("已授权")
                        : (permissions.isFullDiskAccessGranted ? .optional("未开启（可选）") : .warning("未授权")),
                    primaryActionTitle: permissions.isAccessibilityGranted ? "打开系统设置" : "清除旧缓存并授权",
                    primaryAction: {
                        if permissions.isAccessibilityGranted {
                            permissions.openAccessibilitySettings()
                        } else {
                            permissions.resetAndRequestAccessibilityAuthorization()
                        }
                    },
                    secondaryActionTitle: "重新检测",
                    secondaryAction: {
                        permissions.refresh()
                        discovery.scanNow()
                    }
                )

                if let msg = permissions.lastActionMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("说明") {
                Text("新版已使用固定 Bundle ID 签名策略（designated => identifier \"com.barscale.app\"），后续升级不再因二进制哈希变化导致旧授权失效；若此前旧版曾残留失效记录，点击上方「清除旧缓存并授权」即可一键重置并重新生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private enum PermissionBadgeStatus {
    case granted(String)
    case optional(String)
    case warning(String)

    var label: String {
        switch self {
        case .granted(let s), .optional(let s), .warning(let s): return s
        }
    }

    var color: Color {
        switch self {
        case .granted: return .green
        case .optional: return .secondary
        case .warning: return .orange
        }
    }

    var iconName: String {
        switch self {
        case .granted: return "checkmark.circle.fill"
        case .optional: return "info.circle.fill"
        case .warning: return "exclamationmark.circle.fill"
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let description: String
    let status: PermissionBadgeStatus
    let primaryActionTitle: String?
    let primaryAction: (() -> Void)?
    let secondaryActionTitle: String?
    let secondaryAction: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: status.iconName)
                .font(.title3)
                .foregroundStyle(status.color)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(status.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(status.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(status.color.opacity(0.14)))
                }

                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let primaryActionTitle, let primaryAction {
                    Button(primaryActionTitle, action: primaryAction)
                        .controlSize(.small)
                }
                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
