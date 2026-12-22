import AppKit
import CoreGraphics
import Foundation

/// 菜单栏三区分组
public enum MenuBarSection: String, CaseIterable, Codable, Sendable, Identifiable {
    case visible
    case hidden
    case alwaysHidden

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .visible: return "常驻区"
        case .hidden: return "折叠区"
        case .alwaysHidden: return "永久隐藏区"
        }
    }

    public var shortLabel: String {
        switch self {
        case .visible: return "常驻"
        case .hidden: return "折叠"
        case .alwaysHidden: return "隐藏"
        }
    }
}

/// 展开折叠图标的触发方式
public enum ExpandTriggerMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case click
    case hover
    case clickAndHover

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .click: return "仅点击"
        case .hover: return "悬停（Hover）"
        case .clickAndHover: return "点击 + 悬停"
        }
    }

    public var detailDescription: String {
        switch self {
        case .click:
            return "左键点击菜单栏 BarScale 图标展开或收起折叠区，鼠标划过不会误触发。"
        case .hover:
            return "鼠标悬停在 BarScale 图标上自动显示折叠图标，移出菜单栏与悬浮栏后自动收起。"
        case .clickAndHover:
            return "同时支持悬停自动显示与点击手动切换，兼顾顺手与可控。"
        }
    }

    public var supportsHover: Bool {
        self == .hover || self == .clickAndHover
    }

    public var supportsClick: Bool {
        self == .click || self == .clickAndHover
    }
}

/// 展开展示策略
public enum ExpansionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto
    case alwaysFloating
    case alwaysInline

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "智能自适应（溢出自动弹悬浮栏）"
        case .alwaysFloating: return "始终使用第二行悬浮栏"
        case .alwaysInline: return "始终在主菜单栏原地展开"
        }
    }
}

/// 折叠按钮极简图标样式
public enum ToggleIconStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case chevron
    case dot
    case slash
    case bar

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chevron: return "双箭头"
        case .dot: return "圆点"
        case .slash: return "斜杠"
        case .bar: return "竖线"
        }
    }

    public func symbolName(isExpanded: Bool) -> String {
        switch self {
        case .chevron:
            return isExpanded ? "chevron.right" : "chevron.left"
        case .dot:
            return isExpanded ? "circle.fill" : "circle.dotted"
        case .slash:
            return isExpanded ? "line.diagonal" : "line.3.horizontal.decrease"
        case .bar:
            return isExpanded ? "sidebar.right" : "sidebar.left"
        }
    }
}

/// 全局快捷键绑定定义（Carbon keyCode + modifiers）
public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    public var isEnabled: Bool

    public init(keyCode: UInt32, carbonModifiers: UInt32, isEnabled: Bool = true) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.isEnabled = isEnabled
    }

    public var displayString: String {
        guard isEnabled else { return "未启用" }
        var parts = ""
        if carbonModifiers & UInt32(0x1000) != 0 { parts += "⌃" } // controlKey
        if carbonModifiers & UInt32(0x0800) != 0 { parts += "⌥" } // optionKey
        if carbonModifiers & UInt32(0x0200) != 0 { parts += "⇧" } // shiftKey
        if carbonModifiers & UInt32(0x0100) != 0 { parts += "⌘" } // cmdKey
        parts += KeyCodeMapper.label(for: keyCode)
        return parts
    }
}

/// 扫描发现的单个菜单栏图标信息
public struct MenuBarItemInfo: Identifiable, Hashable, Sendable {
    public let windowID: CGWindowID
    public let ownerPID: pid_t
    public let ownerName: String
    public let bundleIdentifier: String?
    public let title: String
    public let frame: CGRect
    public let section: MenuBarSection
    public let isImmovableSystemItem: Bool

    public var id: CGWindowID { windowID }

    /// 跨刷新周期用于图像缓存与匹配的稳定键
    public var stableKey: String {
        let base = bundleIdentifier ?? ownerName
        return title.isEmpty ? base : "\(base)::\(title)"
    }

    /// 跨拖拽/刷新周期识别是否为同一个菜单栏图标（不依赖 AX 合成 windowID）
    public var hasRealWindowID: Bool {
        windowID < 0xF000_0000
    }

    /// SwiftUI 拖拽载荷（携带 PID + stableKey + windowID，避免合成 ID 错配）
    public var dragPayload: String {
        "\(ownerPID)\t\(windowID)\t\(stableKey)"
    }

    public func matchesIdentity(of other: MenuBarItemInfo) -> Bool {
        if hasRealWindowID && other.hasRealWindowID {
            return windowID == other.windowID
        }
        return ownerPID == other.ownerPID && stableKey == other.stableKey
    }

    public var displayTitle: String {
        if title.isEmpty || title == ownerName || title.hasPrefix("Item-") {
            return ownerName
        }
        return "\(ownerName) — \(title)"
    }

    public init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        ownerName: String,
        bundleIdentifier: String?,
        title: String,
        frame: CGRect,
        section: MenuBarSection,
        isImmovableSystemItem: Bool = false
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.bundleIdentifier = bundleIdentifier
        self.title = title
        self.frame = frame
        self.section = section
        self.isImmovableSystemItem = isImmovableSystemItem
    }
}

/// 3 个 BarScale 控制项在全局屏幕坐标系（左上角原点，与 CGWindowList 一致）中的水平边界
public struct ControlItemBounds: Equatable, Sendable {
    public let toggleFrame: CGRect
    public let hiddenControlFrame: CGRect?
    public let alwaysHiddenControlFrame: CGRect?

    public init(
        toggleFrame: CGRect,
        hiddenControlFrame: CGRect?,
        alwaysHiddenControlFrame: CGRect?
    ) {
        self.toggleFrame = toggleFrame
        self.hiddenControlFrame = hiddenControlFrame
        self.alwaysHiddenControlFrame = alwaysHiddenControlFrame
    }

    /// 判断两个分隔符当前是否处于有效展开状态（macOS 27 折叠态会把 10000pt 分隔符钳位成相同的屏外占位框）
    public var hasValidExpandedSpacers: Bool {
        guard let h = hiddenControlFrame, let a = alwaysHiddenControlFrame else { return false }
        return h.width > 0 && h.width < 1000
            && a.width > 0 && a.width < 1000
            && toggleFrame.midX > h.midX
            && h.midX > a.midX
    }
}

/// 按键码到可读字符的映射
public enum KeyCodeMapper {
    public static func label(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "⎋"
        default: return "Key(\(keyCode))"
        }
    }
}
