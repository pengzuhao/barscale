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

    public var onToggleHidden: (() -> Void)?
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
                        settings: viewModel.settings,
                        statusBar: viewModel.statusBar,
                        onToggleHidden: { viewModel.onToggleHidden?() },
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

// MARK: - 2. 布局整理（一眼看懂的三步法）

private struct LayoutGuideTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var statusBar: StatusBarController
    let onToggleHidden: () -> Void
    let onToggleEditLayout: () -> Void
    let onResetDividers: () -> Void

    var body: some View {
        Form {
            Section("3 步整理顶部菜单栏（完全不需要任何系统权限）") {
                VStack(alignment: .leading, spacing: 14) {
                    StepRow(
                        number: "1",
                        title: "点下方按钮，抬头看屏幕最顶部菜单栏",
                        detail: "顶部菜单栏会亮出「◀ 折叠区 |」与「◀ 永久隐藏 |」两条清晰界线。"
                    )
                    StepRow(
                        number: "2",
                        title: "按住键盘 ⌘ Command 键，拖动其他应用图标到对应界线左侧",
                        detail: "放到「◀ 折叠区 |」左边日常可点击/悬停展开；放到「◀ 永久隐藏 |」左边平时完全隐藏，仅按住 Option 点击「<」才显示。"
                    )
                    StepRow(
                        number: "3",
                        title: "点「完成并收起」即可生效",
                        detail: "平时点击或鼠标悬停在菜单栏的「<」图标上，就能随时展开或收起折叠区。"
                    )

                    // 模拟顶部菜单栏直观示意图
                    HStack(spacing: 5) {
                        if settings.enableAlwaysHiddenSection {
                            Text("后台图标")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))

                            Text("◀ 永久隐藏 |")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1))
                        }

                        Text("折叠图标")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.12)))

                        Text("◀ 折叠区 |")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 1))

                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 4)

                        Text("常驻图标")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.green.opacity(0.12)))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))

                    HStack(spacing: 10) {
                        Button {
                            onToggleEditLayout()
                        } label: {
                            Label(
                                statusBar.isEditLayoutMode ? "完成整理并收起" : "开始整理（亮出界线）",
                                systemImage: statusBar.isEditLayoutMode ? "checkmark.circle.fill" : "menubar.arrow.up.rectangle"
                            )
                        }
                        .buttonStyle(.borderedProminent)

                        Button(statusBar.isAnyExpanded ? "测试收起" : "测试展开") {
                            onToggleHidden()
                        }

                        Button("重置界线位置") {
                            onResetDividers()
                        }
                    }

                    if let warning = statusBar.orderWarningMessage {
                        Text(warning)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if statusBar.isEditLayoutMode {
                        Text("已亮出界线：直接看屏幕顶部菜单栏，按住 ⌘ 将图标拖到「◀ 折叠区 |」或「◀ 永久隐藏 |」左侧，整理完点击上方按钮或菜单栏「✓」即可收起。")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("分区选项") {
                Toggle("启用「永久隐藏区」（按住 Option 点击主按钮才展开）", isOn: $settings.enableAlwaysHiddenSection)
                Text("关闭后仅保留「折叠区 | 常驻区」两区模式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct StepRow: View {
    let number: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
                        Text("等效于按住 Option 点击菜单栏 BarScale 图标")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleAlwaysHiddenHotkey)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启 / 关闭编辑布局模式")
                        Text("亮出「◀ 折叠区 |」与「◀ 永久隐藏 |」以便直接 ⌘+拖拽整理")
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
