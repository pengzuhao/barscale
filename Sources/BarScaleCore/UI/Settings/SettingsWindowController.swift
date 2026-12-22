import AppKit
import SwiftUI

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case layout = "布局整理"
    case hotkeys = "快捷键"
    case spacing = "间距压缩"
    case permissions = "权限状态"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .layout: return "square.grid.3x1.below.line.grid.1x2"
        case .hotkeys: return "command"
        case .spacing: return "arrow.left.and.right"
        case .permissions: return "checkmark.shield"
        }
    }
}

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var selectedTab: SettingsTab = .general
    @Published public var items: [MenuBarItemInfo] = []
    @Published public var images: [CGWindowID: NSImage] = [:]
    @Published public var isRefreshingLayout: Bool = false
    @Published public var layoutStatusMessage: String?
    @Published public var layoutErrorMessage: String?

    public let settings: SettingsStore
    public let permissions: PermissionManager
    public let spacing: MenuBarSpacingManager
    public let launchAtLogin: LaunchAtLoginManager

    public var onRefreshLayout: (() async -> Void)?
    public var onMoveItem: ((MenuBarItemInfo, MenuBarSection) async -> Result<Void, Error>)?

    public init(
        settings: SettingsStore,
        permissions: PermissionManager,
        spacing: MenuBarSpacingManager,
        launchAtLogin: LaunchAtLoginManager
    ) {
        self.settings = settings
        self.permissions = permissions
        self.spacing = spacing
        self.launchAtLogin = launchAtLogin
    }

    public func items(in section: MenuBarSection) -> [MenuBarItemInfo] {
        items.filter { $0.section == section }
    }

    public func triggerRefresh() {
        Task {
            isRefreshingLayout = true
            layoutErrorMessage = nil
            await onRefreshLayout?()
            isRefreshingLayout = false
        }
    }

    public func move(item: MenuBarItemInfo, to section: MenuBarSection) {
        guard item.section != section else { return }
        Task {
            layoutErrorMessage = nil
            layoutStatusMessage = "正在移动「\(item.displayTitle)」到\(section.displayName)…"
            if let result = await onMoveItem?(item, section) {
                switch result {
                case .success:
                    layoutStatusMessage = "已将「\(item.displayTitle)」移至\(section.displayName)。"
                    await onRefreshLayout?()
                case .failure(let error):
                    layoutStatusMessage = nil
                    layoutErrorMessage = error.localizedDescription
                }
            }
        }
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
        viewModel.permissions.refresh()
        viewModel.permissions.startPolling()
        viewModel.launchAtLogin.refresh()
        viewModel.spacing.reloadFromSystem()

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            if tab == .layout {
                viewModel.triggerRefresh()
            }
            return
        }

        let rootView = SettingsRootView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: rootView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "BarScale"
        win.minSize = NSSize(width: 660, height: 460)
        win.contentViewController = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)

        if tab == .layout {
            viewModel.triggerRefresh()
        }
    }

    public func windowWillClose(_ notification: Notification) {
        viewModel.permissions.stopPolling()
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
            .navigationSplitViewColumnWidth(min: 150, ideal: 168, max: 200)
        } detail: {
            Group {
                switch viewModel.selectedTab {
                case .general:
                    GeneralSettingsTab(
                        settings: viewModel.settings,
                        launchAtLogin: viewModel.launchAtLogin,
                        permissions: viewModel.permissions,
                        onOpenPermissions: { viewModel.selectedTab = .permissions }
                    )
                case .layout:
                    LayoutSettingsTab(viewModel: viewModel)
                case .hotkeys:
                    HotkeysSettingsTab(settings: viewModel.settings)
                case .spacing:
                    SpacingSettingsTab(spacing: viewModel.spacing)
                case .permissions:
                    PermissionsSettingsTab(permissions: viewModel.permissions)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: viewModel.selectedTab) { _, newTab in
            if newTab == .layout {
                viewModel.triggerRefresh()
            }
        }
    }
}

// MARK: - 1. 通用设置

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var launchAtLogin: LaunchAtLoginManager
    @ObservedObject var permissions: PermissionManager
    let onOpenPermissions: () -> Void

    var body: some View {
        Form {
            if !permissions.hasAccessibility || !permissions.hasScreenRecording {
                Section {
                    HStack {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text("授予「辅助功能」与「屏幕录制」权限后，可解锁完整第二行悬浮栏、点击代理与可视化拖拽整理。")
                            .font(.system(size: 12))
                        Spacer()
                        Button("查看权限") {
                            onOpenPermissions()
                        }
                    }
                }
            }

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
                        Text("移出区域后收起延迟")
                        Slider(value: $settings.hoverLeaveHideDelaySeconds, in: 0.15...1.5, step: 0.05)
                        Text(String(format: "%.2f 秒", settings.hoverLeaveHideDelaySeconds))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }

            Section("展示策略与外观") {
                Picker("折叠区展开方式", selection: $settings.expansionMode) {
                    ForEach(ExpansionMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Picker("折叠按钮图标样式", selection: $settings.toggleIconStyle) {
                    ForEach(ToggleIconStyle.allCases) { style in
                        Label(style.displayName, systemImage: style.symbolName(isExpanded: false))
                            .tag(style)
                    }
                }
            }

            Section("自动收起") {
                Toggle("点击其他区域自动收起", isOn: $settings.rehideOnOutsideClick)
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

// MARK: - 2. 布局整理（三栏可视化拖拽）

private struct LayoutSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("菜单栏三区布局整理")
                        .font(.headline)
                    Text("拖拽下方图标卡片到目标分区，或直接使用右侧快捷按钮跨区；日常也随时支持系统原生 ⌘+拖拽。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.triggerRefresh()
                } label: {
                    Label(viewModel.isRefreshingLayout ? "扫描中…" : "重新扫描", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isRefreshingLayout)
            }

            if let msg = viewModel.layoutStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let err = viewModel.layoutErrorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(MenuBarSection.allCases) { section in
                        SectionDropBox(
                            section: section,
                            items: viewModel.items(in: section),
                            images: viewModel.images,
                            onMoveItemID: { windowIDString in
                                guard let idNum = UInt32(windowIDString),
                                      let found = viewModel.items.first(where: { $0.windowID == CGWindowID(idNum) })
                                else { return }
                                viewModel.move(item: found, to: section)
                            },
                            onQuickMove: { item, target in
                                viewModel.move(item: item, to: target)
                            }
                        )
                    }
                }
            }
        }
        .padding(18)
    }
}

private struct SectionDropBox: View {
    let section: MenuBarSection
    let items: [MenuBarItemInfo]
    let images: [CGWindowID: NSImage]
    let onMoveItemID: (String) -> Void
    let onQuickMove: (MenuBarItemInfo, MenuBarSection) -> Void

    @State private var isTargeted: Bool = false

    private var subtitle: String {
        switch section {
        case .visible: return "始终在菜单栏右侧展示"
        case .hidden: return "默认折叠，点击按钮或快捷键展开（溢出时自动弹第二行悬浮栏）"
        case .alwaysHidden: return "深度收起，仅 Option+点击折叠按钮或快速搜索时可见"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(section.displayName)
                    .font(.system(size: 13, weight: .semibold))
                Text("(\(items.count))")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            if items.isEmpty {
                Text("拖放图标到此区域")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .foregroundStyle(Color.primary.opacity(0.15))
                    )
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        LayoutItemCard(
                            item: item,
                            image: images[item.windowID],
                            onQuickMove: { target in
                                onQuickMove(item, target)
                            }
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isTargeted ? 1.5 : 0.75)
        )
        .dropDestination(for: String.self) { droppedIDs, _ in
            guard let first = droppedIDs.first else { return false }
            onMoveItemID(first)
            return true
        } isTargeted: { hovering in
            isTargeted = hovering
        }
    }
}

private struct LayoutItemCard: View {
    let item: MenuBarItemInfo
    let image: NSImage?
    let onQuickMove: (MenuBarSection) -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed")
                    .frame(width: 20, height: 20)
            }

            Text(item.displayTitle)
                .font(.system(size: 12))
                .lineLimit(1)

            Spacer(minLength: 4)

            if item.isImmovableSystemItem {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .help("系统固定项，不可移动")
            } else {
                Menu {
                    ForEach(MenuBarSection.allCases) { target in
                        if target != item.section {
                            Button("移至\(target.displayName)") {
                                onQuickMove(target)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
        .draggable(item.isImmovableSystemItem ? "" : String(item.windowID))
    }
}

// MARK: - 3. 快捷键设置

private struct HotkeysSettingsTab: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("全局快捷键（点击按键框即可重新录制，按 Esc 取消）") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("展开 / 收起折叠区")
                        Text("在主菜单栏原地展开或唤出第二行悬浮栏")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.toggleHiddenHotkey)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("菜单栏图标快速搜索")
                        Text("按应用名称搜索任意分区图标并回车直接点击")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderButton(binding: $settings.quickSearchHotkey)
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
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 4. 系统菜单栏间距压缩

private struct SpacingSettingsTab: View {
    @ObservedObject var spacing: MenuBarSpacingManager

    var body: some View {
        Form {
            Section("快捷预设") {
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

// MARK: - 5. 权限状态

private struct PermissionsSettingsTab: View {
    @ObservedObject var permissions: PermissionManager

    var body: some View {
        Form {
            Section("系统权限与能力分级") {
                PermissionRow(
                    title: "辅助功能（Accessibility）",
                    description: "用于扫描全部菜单栏项、代理点击悬浮栏图标、设置页拖拽整理以及检测前台应用菜单左边界。",
                    granted: permissions.hasAccessibility,
                    onRequest: { permissions.requestAccessibilityPrompt() },
                    onOpenSettings: { permissions.openAccessibilitySettings() }
                )

                PermissionRow(
                    title: "屏幕录制（Screen Recording）",
                    description: "通过系统 ScreenCaptureKit 截取折叠区图标实时画面，用于第二行悬浮栏与快速搜索预览；绝不录屏或上传任何数据。",
                    granted: permissions.hasScreenRecording,
                    onRequest: { permissions.requestScreenRecordingPrompt() },
                    onOpenSettings: { permissions.openScreenRecordingSettings() }
                )
            }

            Section("无权限降级说明") {
                Text("即使暂未授予上述权限，BarScale 仍可立即使用三区分隔符折叠/原地展开、原生 ⌘+拖拽与菜单栏间距压缩功能。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PermissionRow: View {
    let title: String
    let description: String
    let granted: Bool
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(granted ? .green : .orange)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(granted ? "已授权" : "未授权")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(granted ? .green : .orange)
                }
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if !granted {
                HStack(spacing: 6) {
                    Button("请求授权") { onRequest() }
                    Button("系统设置") { onOpenSettings() }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
