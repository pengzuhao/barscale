import AppKit
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case layout = "布局整理"
    case spacing = "间距压缩"
    case hotkeys = "快捷键"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .layout: return "menubar.rectangle"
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

    public var onToggleEditLayout: (() -> Void)?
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

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsRootView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "BarScale"
        win.minSize = NSSize(width: 640, height: 440)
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
                        launchAtLogin: viewModel.launchAtLogin
                    )
                case .layout:
                    LayoutGuideTab(
                        statusBar: viewModel.statusBar,
                        onToggleEditLayout: { viewModel.onToggleEditLayout?() },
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
    @ObservedObject var launchAtLogin: LaunchAtLoginManager

    var body: some View {
        Form {
            Section("运行模式与程序坞") {
                Toggle("在程序坞（Dock）显示图标（前台模式）", isOn: $settings.showInDock)
                Text(
                    settings.showInDock
                    ? "当前为前台应用模式：程序坞显示 BarScale 图标，支持 ⌘Tab 切换与点击程序坞唤起主窗口；关闭窗口后仍留在菜单栏后台运行。"
                    : "当前为后台常驻模式：已隐藏程序坞图标，仅保留顶部菜单栏入口，随时可右键菜单栏图标切回前台显示。"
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

            Section("折叠图标触发方式") {
                Picker("触发显示折叠图标", selection: $settings.expandTriggerMode) {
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
                        Text("悬停展开防误触延迟")
                        Slider(value: $settings.hoverDelaySeconds, in: 0.05...0.8, step: 0.05)
                        Text(String(format: "%.2f 秒", settings.hoverDelaySeconds))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }

                    HStack {
                        Text("移出菜单栏后收起延迟")
                        Slider(value: $settings.hoverLeaveHideDelaySeconds, in: 0.15...1.5, step: 0.05)
                        Text(String(format: "%.2f 秒", settings.hoverLeaveHideDelaySeconds))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }

            Section("外观与自动收起") {
                Picker("折叠按钮图标样式", selection: $settings.toggleIconStyle) {
                    ForEach(ToggleIconStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.symbolName(isExpanded: false))
                            .tag(style)
                    }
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

// MARK: - 2. 布局整理（零权限原生编辑模式）

private struct LayoutGuideTab: View {
    @ObservedObject var statusBar: StatusBarController
    let onToggleEditLayout: () -> Void
    let onResetDividers: () -> Void

    var body: some View {
        Form {
            Section("零权限原生菜单栏布局整理") {
                VStack(alignment: .leading, spacing: 12) {
                    Text("无需授予任何系统隐私权限：开启「编辑布局模式」后，顶部菜单栏会亮出两个清晰的分隔符标记并暂停自动收起，按住 ⌘ 直接在顶部菜单栏拖动任意图标即可自由归类。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)

                    // 顶部菜单栏三区直观示意条
                    HStack(spacing: 8) {
                        ZoneBadge(title: "永久隐藏区", subtitle: "Option+点击展开", tint: .secondary)
                        DividerPill(symbol: "eye.slash", label: "隐藏界线")
                        ZoneBadge(title: "折叠区", subtitle: "点击 / Hover 展开", tint: .accentColor)
                        DividerPill(symbol: "line.vertical", label: "折叠界线")
                        DividerPill(symbol: "chevron.left", label: "主按钮")
                        ZoneBadge(title: "常驻区", subtitle: "始终显示", tint: .green)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
                    )

                    HStack(spacing: 12) {
                        Button {
                            onToggleEditLayout()
                        } label: {
                            Label(
                                statusBar.isEditLayoutMode ? "完成编辑并收起菜单栏" : "开启编辑布局模式（亮出分隔符）",
                                systemImage: statusBar.isEditLayoutMode ? "checkmark.circle.fill" : "slider.horizontal.below.rectangle"
                            )
                        }
                        .buttonStyle(.borderedProminent)

                        Button("重置分隔符默认顺序") {
                            onResetDividers()
                        }
                    }

                    if statusBar.isEditLayoutMode {
                        Text("编辑模式已开启：请看屏幕顶部菜单栏，按住 ⌘ 将图标拖到「|」左侧放入折叠区，或拖到「禁止眼睛」左侧放入永久隐藏区；整理完点击上方按钮或主按钮即可收起。")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("小技巧") {
                Label("图标过多被刘海遮挡时，可先切到左侧「间距压缩」选「紧凑」，系统菜单栏即可多容纳约 40% 的图标。", systemImage: "lightbulb")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("如果不小心按住 ⌘ 把 BarScale 自己的分隔符拖乱了，点击上方「重置分隔符默认顺序」即可一键恢复。", systemImage: "arrow.counterclockwise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ZoneBadge: View {
    let title: String
    let subtitle: String
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(tint.opacity(0.09))
        )
    }
}

private struct DividerPill: View {
    let symbol: String
    let label: String

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
    }
}

// MARK: - 3. 系统菜单栏间距压缩

private struct SpacingSettingsTab: View {
    @ObservedObject var spacing: MenuBarSpacingManager

    var body: some View {
        Form {
            Section("快捷预设（零权限释放刘海屏空间）") {
                HStack(spacing: 10) {
                    Button("紧凑（多放 ~40% 图标）") {
                        spacing.applyPreset(.compact)
                    }
                    Button("均衡") {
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
                        Text("等效于按住 Option 点击 BarScale 按钮")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleAlwaysHiddenHotkey)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启 / 关闭编辑布局模式")
                        Text("亮出分隔符以便在菜单栏直接 ⌘+拖拽整理")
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
