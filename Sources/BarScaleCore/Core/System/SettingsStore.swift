import Combine
import Foundation

@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults

    private enum Keys {
        static let showInDock = "barscale.showInDock"
        static let expandTriggerMode = "barscale.expandTriggerMode"
        static let toggleIconStyle = "barscale.toggleIconStyle"
        static let hoverDelaySeconds = "barscale.hoverDelaySeconds"
        static let hoverLeaveHideDelaySeconds = "barscale.hoverLeaveHideDelaySeconds"
        static let autoRehideEnabled = "barscale.autoRehideEnabled"
        static let autoRehideDelaySeconds = "barscale.autoRehideDelaySeconds"
        static let rehideOnOutsideClick = "barscale.rehideOnOutsideClick"
        static let rehideOnAppSwitch = "barscale.rehideOnAppSwitch"
        static let sectionAssignments = "barscale.sectionAssignments"
        static let toggleHiddenHotkey = "barscale.hotkey.toggleHidden"
        static let toggleAlwaysHiddenHotkey = "barscale.hotkey.toggleAlwaysHidden"
        static let openMainWindowHotkey = "barscale.hotkey.openMainWindow"
    }

    /// true = 前台模式（显示程序坞 Dock 图标）；false = 后台模式（隐藏程序坞图标，仅菜单栏常驻）
    @Published public var showInDock: Bool {
        didSet { defaults.set(showInDock, forKey: Keys.showInDock) }
    }

    /// 折叠图标展开触发方式：仅点击 / 悬停 / 点击 + 悬停
    @Published public var expandTriggerMode: ExpandTriggerMode {
        didSet { defaults.set(expandTriggerMode.rawValue, forKey: Keys.expandTriggerMode) }
    }

    @Published public var toggleIconStyle: ToggleIconStyle {
        didSet { defaults.set(toggleIconStyle.rawValue, forKey: Keys.toggleIconStyle) }
    }

    @Published public var hoverDelaySeconds: Double {
        didSet {
            let clamped = Self.clampHoverDelay(hoverDelaySeconds)
            if hoverDelaySeconds != clamped {
                hoverDelaySeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.hoverDelaySeconds)
        }
    }

    @Published public var hoverLeaveHideDelaySeconds: Double {
        didSet {
            let clamped = Self.clampHoverLeaveDelay(hoverLeaveHideDelaySeconds)
            if hoverLeaveHideDelaySeconds != clamped {
                hoverLeaveHideDelaySeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.hoverLeaveHideDelaySeconds)
        }
    }

    @Published public var autoRehideEnabled: Bool {
        didSet { defaults.set(autoRehideEnabled, forKey: Keys.autoRehideEnabled) }
    }

    @Published public var autoRehideDelaySeconds: Double {
        didSet {
            let clamped = Self.clampAutoRehideDelay(autoRehideDelaySeconds)
            if autoRehideDelaySeconds != clamped {
                autoRehideDelaySeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.autoRehideDelaySeconds)
        }
    }

    @Published public var rehideOnOutsideClick: Bool {
        didSet { defaults.set(rehideOnOutsideClick, forKey: Keys.rehideOnOutsideClick) }
    }

    @Published public var rehideOnAppSwitch: Bool {
        didSet { defaults.set(rehideOnAppSwitch, forKey: Keys.rehideOnAppSwitch) }
    }

    /// 每个应用（按 bundleIdentifier）所属分区；未记录的应用默认在 `.alwaysVisible`（常驻区）
    @Published public var sectionAssignments: [String: MenuBarSection] {
        didSet { Self.saveCodable(sectionAssignments, forKey: Keys.sectionAssignments, in: defaults) }
    }

    /// 默认 ⇧⌘B (keyCode 11 = B, cmd+shift = 0x0300)
    @Published public var toggleHiddenHotkey: HotkeyBinding {
        didSet { Self.saveCodable(toggleHiddenHotkey, forKey: Keys.toggleHiddenHotkey, in: defaults) }
    }

    /// 默认 ⌥⇧⌘B（展开/收起永久隐藏区）
    @Published public var toggleAlwaysHiddenHotkey: HotkeyBinding {
        didSet { Self.saveCodable(toggleAlwaysHiddenHotkey, forKey: Keys.toggleAlwaysHiddenHotkey, in: defaults) }
    }

    /// 打开主窗口快捷键（默认关闭，按需开启）
    @Published public var openMainWindowHotkey: HotkeyBinding {
        didSet { Self.saveCodable(openMainWindowHotkey, forKey: Keys.openMainWindowHotkey, in: defaults) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        self.showInDock = defaults.object(forKey: Keys.showInDock) as? Bool ?? true

        if let raw = defaults.string(forKey: Keys.expandTriggerMode),
           let mode = ExpandTriggerMode(rawValue: raw) {
            self.expandTriggerMode = mode
        } else {
            self.expandTriggerMode = .clickAndHover
        }

        if let raw = defaults.string(forKey: Keys.toggleIconStyle),
           let style = ToggleIconStyle(rawValue: raw) {
            self.toggleIconStyle = style
        } else {
            self.toggleIconStyle = .chevron
        }

        self.hoverDelaySeconds = Self.clampHoverDelay(defaults.object(forKey: Keys.hoverDelaySeconds) as? Double ?? 0.15)
        self.hoverLeaveHideDelaySeconds = Self.clampHoverLeaveDelay(defaults.object(forKey: Keys.hoverLeaveHideDelaySeconds) as? Double ?? 0.45)
        self.autoRehideEnabled = defaults.object(forKey: Keys.autoRehideEnabled) as? Bool ?? true
        self.autoRehideDelaySeconds = Self.clampAutoRehideDelay(defaults.object(forKey: Keys.autoRehideDelaySeconds) as? Double ?? 6.0)
        self.rehideOnOutsideClick = defaults.object(forKey: Keys.rehideOnOutsideClick) as? Bool ?? true
        self.rehideOnAppSwitch = defaults.object(forKey: Keys.rehideOnAppSwitch) as? Bool ?? true

        self.sectionAssignments = Self.loadCodable(forKey: Keys.sectionAssignments, in: defaults) ?? [:]

        self.toggleHiddenHotkey = Self.loadCodable(forKey: Keys.toggleHiddenHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: true)
        self.toggleAlwaysHiddenHotkey = Self.loadCodable(forKey: Keys.toggleAlwaysHiddenHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 11, carbonModifiers: 0x0B00, isEnabled: true)
        self.openMainWindowHotkey = Self.loadCodable(forKey: Keys.openMainWindowHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 14, carbonModifiers: 0x0300, isEnabled: false)
    }

    nonisolated public static func clampHoverDelay(_ value: Double) -> Double {
        guard value.isFinite else { return 0.15 }
        return min(max(value, 0.05), 2.0)
    }

    nonisolated public static func clampHoverLeaveDelay(_ value: Double) -> Double {
        guard value.isFinite else { return 0.45 }
        return min(max(value, 0.15), 5.0)
    }

    nonisolated public static func clampAutoRehideDelay(_ value: Double) -> Double {
        guard value.isFinite else { return 6.0 }
        return min(max(value, 1.5), 60.0)
    }

    public func section(for bundleIdentifier: String) -> MenuBarSection {
        sectionAssignments[bundleIdentifier] ?? .alwaysVisible
    }

    public func section(for entry: MenuBarAppEntry) -> MenuBarSection {
        for bid in entry.managedBundleIdentifiers {
            if let assigned = sectionAssignments[bid] {
                return assigned
            }
        }
        return .alwaysVisible
    }

    public func setSection(_ section: MenuBarSection, for bundleIdentifier: String) {
        setSection(section, for: [bundleIdentifier])
    }

    public func setSection(_ section: MenuBarSection, for bundleIdentifiers: [String]) {
        var updated = sectionAssignments
        for bid in bundleIdentifiers {
            if section == .alwaysVisible {
                updated.removeValue(forKey: bid)
            } else {
                updated[bid] = section
            }
        }
        sectionAssignments = updated
    }

    public func bundleIdentifiers(in section: MenuBarSection) -> Set<String> {
        Set(sectionAssignments.compactMap { $0.value == section ? $0.key : nil })
    }

    public func resetAllAssignmentsToAlwaysVisible() {
        sectionAssignments.removeAll()
    }

    private static func saveCodable<T: Encodable>(_ value: T, forKey key: String, in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(forKey key: String, in defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
