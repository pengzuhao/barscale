import AppKit
import Foundation

public struct MenuBarSpacingConfiguration: Equatable, Sendable {
    public var itemSpacing: Int?
    public var selectionPadding: Int?

    public init(itemSpacing: Int? = nil, selectionPadding: Int? = nil) {
        self.itemSpacing = itemSpacing
        self.selectionPadding = selectionPadding
    }

    public static let ultraCompact = MenuBarSpacingConfiguration(itemSpacing: 2, selectionPadding: 2)
    public static let compact = MenuBarSpacingConfiguration(itemSpacing: 4, selectionPadding: 4)
    public static let balanced = MenuBarSpacingConfiguration(itemSpacing: 8, selectionPadding: 6)
    public static let systemDefault = MenuBarSpacingConfiguration(itemSpacing: nil, selectionPadding: nil)
}

/// 管理 macOS 当前主机全局域菜单栏间距参数：
/// `NSStatusItemSpacing` 与 `NSStatusItemSelectionPadding`
@MainActor
public final class MenuBarSpacingManager: ObservableObject {
    public static let shared = MenuBarSpacingManager()

    private static let spacingKey = "NSStatusItemSpacing" as CFString
    private static let paddingKey = "NSStatusItemSelectionPadding" as CFString

    @Published public var spacingValue: Double = 10
    @Published public var paddingValue: Double = 8
    @Published public private(set) var isUsingSystemDefault: Bool = true
    @Published public private(set) var statusMessage: String?

    public init() {
        reloadFromSystem()
    }

    public func reloadFromSystem() {
        applyLoadedConfiguration(Self.readCurrentConfiguration())
    }

    public func applyLoadedConfiguration(_ current: MenuBarSpacingConfiguration) {
        if let spacing = current.itemSpacing, let padding = current.selectionPadding {
            spacingValue = Double(Self.clampSpacing(spacing))
            paddingValue = Double(Self.clampPadding(padding))
            isUsingSystemDefault = false
        } else if let spacing = current.itemSpacing {
            spacingValue = Double(Self.clampSpacing(spacing))
            paddingValue = Double(Self.clampPadding(max(2, spacing - 2)))
            isUsingSystemDefault = false
        } else if let padding = current.selectionPadding {
            spacingValue = 12
            paddingValue = Double(Self.clampPadding(padding))
            isUsingSystemDefault = false
        } else {
            spacingValue = 12
            paddingValue = 8
            isUsingSystemDefault = true
        }
    }

    public func applyCurrentValues() {
        let spacing = Self.clampSpacing(Int(spacingValue.rounded()))
        let padding = Self.clampPadding(Int(paddingValue.rounded()))
        let synced = Self.writeConfiguration(MenuBarSpacingConfiguration(itemSpacing: spacing, selectionPadding: padding))
        isUsingSystemDefault = false
        statusMessage = synced
            ? "已写入间距=\(spacing)pt、内边距=\(padding)pt。点击下方「刷新系统菜单栏」可对系统图标立即生效，第三方应用重开后生效。"
            : "已写入间距=\(spacing)pt、内边距=\(padding)pt（CFPreferences 同步返回 false，请稍后重试）。"
    }

    public func applyPreset(_ preset: MenuBarSpacingConfiguration) {
        if let spacing = preset.itemSpacing, let padding = preset.selectionPadding {
            spacingValue = Double(spacing)
            paddingValue = Double(padding)
            applyCurrentValues()
        } else {
            resetToSystemDefault()
        }
    }

    public func resetToSystemDefault() {
        Self.writeConfiguration(.systemDefault)
        isUsingSystemDefault = true
        spacingValue = 12
        paddingValue = 8
        statusMessage = "已恢复 macOS 系统默认菜单栏间距，刷新系统菜单栏或重新登录后生效。"
    }

    /// 温和终止 ControlCenter / SystemUIServer，由 launchd 自动拉起以立即刷新系统菜单栏间距
    public func refreshSystemMenuBar() {
        let bundleIDs = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver"
        ]
        for bid in bundleIDs {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bid)
            for app in apps {
                app.terminate()
            }
        }
        statusMessage = "已通知系统菜单栏刷新（ControlCenter / SystemUIServer 将在 1 秒内自动重建）。"
    }

    nonisolated public static func clampSpacing(_ value: Int) -> Int {
        min(max(value, 0), 24)
    }

    nonisolated public static func clampPadding(_ value: Int) -> Int {
        min(max(value, 0), 20)
    }

    public static func readCurrentConfiguration() -> MenuBarSpacingConfiguration {
        func readInt(_ key: CFString) -> Int? {
            guard let raw = CFPreferencesCopyValue(
                key,
                kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesCurrentHost
            ) else { return nil }
            if let num = raw as? NSNumber { return num.intValue }
            if let str = raw as? String { return Int(str) }
            return nil
        }

        return MenuBarSpacingConfiguration(
            itemSpacing: readInt(spacingKey),
            selectionPadding: readInt(paddingKey)
        )
    }

    @discardableResult
    public static func writeConfiguration(_ config: MenuBarSpacingConfiguration) -> Bool {
        let spacingCF: CFPropertyList? = config.itemSpacing.map { NSNumber(value: clampSpacing($0)) }
        let paddingCF: CFPropertyList? = config.selectionPadding.map { NSNumber(value: clampPadding($0)) }

        CFPreferencesSetValue(
            spacingKey,
            spacingCF,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        CFPreferencesSetValue(
            paddingKey,
            paddingCF,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        return CFPreferencesSynchronize(
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
    }
}
