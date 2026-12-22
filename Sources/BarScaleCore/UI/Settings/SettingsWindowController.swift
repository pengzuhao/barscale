import AppKit
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case sections = "分区与整理"
    case spacing = "间距压缩"
    case hotkeys = "快捷键"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .sections: return "menubar.rectangle"
        case .spacing: return "arrow.left.and.right"
        case .hotkeys: return "command"
        }
    }
}

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .general

    public let settings: SettingsStore
    public let statusBar: StatusBarController
    public let spacing: MenuBarSpacingManager
    public let launchAtLogin: LaunchAtLoginManager

    public var onToggleHidden: (() -> Void)?
    public var onToggleAlwaysHidden: (() -> Void)?
    public var onToggleOrganize: (() -> Void)?
    public var onResetDividers: (() -> Void)?

    public init(
        settings: SettingsStore,
        statusBar: StatusBarController,
        spacing: MenuBarSpacingManager,
        launchAtLogin: LaunchAtLoginManager
    ) {
        self.settings = settings
        self.statusBar = statusBar
        self.spacing = spacing
        self.launchAtLogin = launchAtLogin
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

    public func show(tab: SettingsTab = .general) {
        viewModel.selectedTab = tab
        viewModel.launchAtLogin.refresh()
        viewModel.spacing.reloadFromSystem()
        viewModel.statusBar.refreshLayoutHealth()

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsRootView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "BarScale"
        win.minSize = NSSize(width: 620, height: 420)
        win.contentViewController = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsRootView: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: $viewModel.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.symbolName)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 146, ideal: 162, max: 192)
        } detail: {
            Group {
                switch viewModel.selectedTab {
                case .general:
                    GeneralSettingsTab(
                        settings: viewModel.settings,
                        statusBar: viewModel.statusBar,
                        launchAtLogin: viewModel.launchAtLogin,
                        onToggleHidden: { viewModel.onToggleHidden?() },
                        onResetDividers: { viewModel.onResetDividers?() }
                    )
                case .sections:
                    SectionsSettingsTab(
                        settings: viewModel.settings,
                        statusBar: viewModel.statusBar,
                        onToggleHidden: { viewModel.onToggleHidden?() },
                        onToggleAlwaysHidden: { viewModel.onToggleAlwaysHidden?() },
                        onToggleOrganize: { viewModel.onToggleOrganize?() },
                        onResetDividers: { viewModel.onResetDividers?() }
                    )
                case .spacing:
                    SpacingSettingsTab(spacing: viewModel.spacing)
                case .hotkeys:
                    HotkeysSettingsTab(settings: viewModel.settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - 1. 通用设置

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var statusBar: StatusBarController
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    let onToggleHidden: () -> Void
    let onResetDividers: () -> Void

    var body: some View {
        Form {
            if let warning = statusBar.orderWarningMessage {
                Section {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(warning)
                            .font(.caption)
                        Spacer()
                        Button("重置界线") {
                            onResetDividers()
                        }
                        .controlSize(.small)
                    }
                }
            }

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

// MARK: - 2. 分区与整理（极简可视化，零长文说教）

private struct SectionsSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var statusBar: StatusBarController
    let onToggleHidden: () -> Void
    let onToggleAlwaysHidden: () -> Void
    let onToggleOrganize: () -> Void
    let onResetDividers: () -> Void

    var body: some View {
        Form {
            Section("菜单栏分区示意") {
                VStack(alignment: .leading, spacing: 12) {
                    MenuBarSchematicView(
                        showAlwaysHidden: settings.enableAlwaysHiddenSection,
                        isHiddenExpanded: statusBar.isHiddenExpanded,
                        isAlwaysExpanded: statusBar.isAlwaysHiddenExpanded,
                        isOrganizing: statusBar.isOrganizingMode
                    )

                    HStack(spacing: 8) {
                        Image(systemName: statusBar.layoutHealth.isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(statusBar.layoutHealth.isHealthy ? .green : .orange)
                        Text(statusSummaryText)
                            .font(.caption)
                            .foregroundStyle(statusBar.layoutHealth.isHealthy ? Color.secondary : Color.orange)
                    }

                    Text("按住 ⌘ 直接拖动顶部菜单栏里的「|」或「⋮」界线（或把图标拖到界线左侧）即可归类，无需任何系统权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button {
                            onToggleOrganize()
                        } label: {
                            Label(
                                statusBar.isOrganizingMode ? "完成整理并收起" : "展开界线以便整理",
                                systemImage: statusBar.isOrganizingMode ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle"
                            )
                        }
                        .buttonStyle(.borderedProminent)

                        Button(statusBar.isAnyExpanded ? "收起折叠区" : "展开折叠区") {
                            onToggleHidden()
                        }

                        if settings.enableAlwaysHiddenSection {
                            Button(statusBar.isAlwaysHiddenExpanded ? "隐藏永久区" : "查看永久区") {
                                onToggleAlwaysHidden()
                            }
                        }

                        Spacer()

                        Button("重置界线位置") {
                            onResetDividers()
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("分区配置") {
                Toggle("启用「永久隐藏区」（⋮ 左侧，按住 Option 点击主按钮展开）", isOn: $settings.enableAlwaysHiddenSection)
                Text("关闭后仅保留「折叠区 | 常驻区」两段模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var statusSummaryText: String {
        if let warning = statusBar.orderWarningMessage {
            return warning
        }
        if statusBar.isOrganizingMode {
            return "整理模式已开启：顶部菜单栏已暂停自动收起，可直接按住 ⌘ 拖动「|」与「⋮」。"
        }
        if statusBar.isAlwaysHiddenExpanded {
            return "当前状态：已展开折叠区与永久隐藏区（界线顺序正常）。"
        }
        if statusBar.isHiddenExpanded {
            return "当前状态：已展开折叠区（界线顺序正常）。"
        }
        return "当前状态：折叠区已收起（界线顺序正常，点击或悬停「<」即可展开）。"
    }
}

private struct MenuBarSchematicView: View {
    let showAlwaysHidden: Bool
    let isHiddenExpanded: Bool
    let isAlwaysExpanded: Bool
    let isOrganizing: Bool

    var body: some View {
        HStack(spacing: 6) {
            if showAlwaysHidden {
                ZonePill(
                    title: "永久隐藏区",
                    subtitle: "Option+点击",
                    tint: .gray,
                    active: isAlwaysExpanded || isOrganizing
                )

                DividerGlyph(symbol: "⋮", highlighted: isOrganizing || isAlwaysExpanded)
            }

            ZonePill(
                title: "折叠区",
                subtitle: "点击 / Hover",
                tint: .accentColor,
                active: isHiddenExpanded || isOrganizing
            )

            DividerGlyph(symbol: "|", highlighted: isOrganizing || isHiddenExpanded)

            ZonePill(
                title: "常驻区",
                subtitle: "始终显示",
                tint: .green,
                active: true
            )

            Image(systemName: isOrganizing ? "checkmark.circle.fill" : (isHiddenExpanded ? "chevron.right" : "chevron.left"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOrganizing ? Color.accentColor : Color.primary)
                .frame(width: 24, height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25), lineWidth: 1))
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
}

private struct ZonePill: View {
    let title: String
    let subtitle: String
    let tint: Color
    let active: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(tint.opacity(active ? 0.16 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(tint.opacity(active ? 0.45 : 0.15), lineWidth: 1)
        )
    }
}

private struct DividerGlyph: View {
    let symbol: String
    let highlighted: Bool

    var body: some View {
        Text(symbol)
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            .foregroundStyle(highlighted ? Color.primary : Color.secondary)
            .frame(width: 18, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(highlighted ? Color.accentColor.opacity(0.14) : Color.clear)
            )
    }
}

// MARK: - 3. 系统菜单栏间距压缩

private struct SpacingSettingsTab: View {
    @ObservedObject var spacing: MenuBarSpacingManager

    var body: some View {
        Form {
            Section("快捷预设（零权限释放刘海屏空间）") {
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
                        Text("开启 / 关闭整理模式")
                        Text("展开「|」与「⋮」界线并暂停自动收起，便于 ⌘+拖动")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleEditLayoutHotkey)
                }
            }
        }
        .formStyle(.grouped)
    }
}
