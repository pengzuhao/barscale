import Foundation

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
            return "左键点击菜单栏 BarScale 图标展开或收起折叠区，鼠标划过顶部不会误触发。"
        case .hover:
            return "鼠标悬停在 BarScale 图标上自动展开折叠区，移离菜单栏后自动收起。"
        case .clickAndHover:
            return "同时支持悬停自动展开与点击手动切换，兼顾顺手与可控。"
        }
    }

    public var supportsHover: Bool {
        self == .hover || self == .clickAndHover
    }

    public var supportsClick: Bool {
        self == .click || self == .clickAndHover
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
