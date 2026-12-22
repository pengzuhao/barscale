import Combine
import Foundation

@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults

    private enum Keys {
        static let showInDock = "barscale.showInDock"
        static let expandTriggerMode = "barscale.expandTriggerMode"
        static let expansionMode = "barscale.expansionMode"
        static let toggleIconStyle = "barscale.toggleIconStyle"
        static let hoverDelaySeconds = "barscale.hoverDelaySeconds"
        static let hoverLeaveHideDelaySeconds = "barscale.hoverLeaveHideDelaySeconds"
        static let autoRehideEnabled = "barscale.autoRehideEnabled"
        static let autoRehideDelaySeconds = "barscale.autoRehideDelaySeconds"
        static let rehideOnOutsideClick = "barscale.rehideOnOutsideClick"
        static let rehideOnAppSwitch = "barscale.rehideOnAppSwitch"
        static let toggleHiddenHotkey = "barscale.hotkey.toggleHidden"
        static let quickSearchHotkey = "barscale.hotkey.quickSearch"
        static let toggleAlwaysHiddenHotkey = "barscale.hotkey.toggleAlwaysHidden"
    }

    /// true = 前台模式（显示程序坞 Dock 图标）；false = 后台模式（隐藏程序坞图标，仅菜单栏运行）
    @Published public var showInDock: Bool {
        didSet { defaults.set(showInDock, forKey: Keys.showInDock) }
    }

    /// 折叠图标展开触发方式：仅点击 / 悬停 / 点击 + 悬停
    @Published public var expandTriggerMode: ExpandTriggerMode {
        didSet { defaults.set(expandTriggerMode.rawValue, forKey: Keys.expandTriggerMode) }
    }

    @Published public var expansionMode: ExpansionMode {
        didSet { defaults.set(expansionMode.rawValue, forKey: Keys.expansionMode) }
    }

    @Published public var toggleIconStyle: ToggleIconStyle {
        didSet { defaults.set(toggleIconStyle.rawValue, forKey: Keys.toggleIconStyle) }
    }

    @Published public var hoverDelaySeconds: Double {
        didSet { defaults.set(hoverDelaySeconds, forKey: Keys.hoverDelaySeconds) }
    }

    @Published public var hoverLeaveHideDelaySeconds: Double {
        didSet { defaults.set(hoverLeaveHideDelaySeconds, forKey: Keys.hoverLeaveHideDelaySeconds) }
    }

    @Published public var autoRehideEnabled: Bool {
        didSet { defaults.set(autoRehideEnabled, forKey: Keys.autoRehideEnabled) }
    }

    @Published public var autoRehideDelaySeconds: Double {
        didSet { defaults.set(autoRehideDelaySeconds, forKey: Keys.autoRehideDelaySeconds) }
    }

    @Published public var rehideOnOutsideClick: Bool {
        didSet { defaults.set(rehideOnOutsideClick, forKey: Keys.rehideOnOutsideClick) }
    }

    @Published public var rehideOnAppSwitch: Bool {
        didSet { defaults.set(rehideOnAppSwitch, forKey: Keys.rehideOnAppSwitch) }
    }

    /// 默认 ⇧⌘B (keyCode 11 = B, cmd+shift = 0x0300)
    @Published public var toggleHiddenHotkey: HotkeyBinding {
        didSet { Self.saveCodable(toggleHiddenHotkey, forKey: Keys.toggleHiddenHotkey, in: defaults) }
    }

    /// 默认 ⇧⌘K (keyCode 40 = K, cmd+shift = 0x0300)
    @Published public var quickSearchHotkey: HotkeyBinding {
        didSet { Self.saveCodable(quickSearchHotkey, forKey: Keys.quickSearchHotkey, in: defaults) }
    }

    /// 默认 ⌥⇧⌘B（默认关闭，按需启用）
    @Published public var toggleAlwaysHiddenHotkey: HotkeyBinding {
        didSet { Self.saveCodable(toggleAlwaysHiddenHotkey, forKey: Keys.toggleAlwaysHiddenHotkey, in: defaults) }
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

        if let raw = defaults.string(forKey: Keys.expansionMode),
           let mode = ExpansionMode(rawValue: raw) {
            self.expansionMode = mode
        } else {
            self.expansionMode = .auto
        }

        if let raw = defaults.string(forKey: Keys.toggleIconStyle),
           let style = ToggleIconStyle(rawValue: raw) {
            self.toggleIconStyle = style
        } else {
            self.toggleIconStyle = .chevron
        }

        self.hoverDelaySeconds = defaults.object(forKey: Keys.hoverDelaySeconds) as? Double ?? 0.20
        self.hoverLeaveHideDelaySeconds = defaults.object(forKey: Keys.hoverLeaveHideDelaySeconds) as? Double ?? 0.45
        self.autoRehideEnabled = defaults.object(forKey: Keys.autoRehideEnabled) as? Bool ?? true
        self.autoRehideDelaySeconds = defaults.object(forKey: Keys.autoRehideDelaySeconds) as? Double ?? 5.0
        self.rehideOnOutsideClick = defaults.object(forKey: Keys.rehideOnOutsideClick) as? Bool ?? true
        self.rehideOnAppSwitch = defaults.object(forKey: Keys.rehideOnAppSwitch) as? Bool ?? true

        self.toggleHiddenHotkey = Self.loadCodable(forKey: Keys.toggleHiddenHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 11, carbonModifiers: 0x0300, isEnabled: true)
        self.quickSearchHotkey = Self.loadCodable(forKey: Keys.quickSearchHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 40, carbonModifiers: 0x0300, isEnabled: true)
        self.toggleAlwaysHiddenHotkey = Self.loadCodable(forKey: Keys.toggleAlwaysHiddenHotkey, in: defaults)
            ?? HotkeyBinding(keyCode: 11, carbonModifiers: 0x0B00, isEnabled: false)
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
