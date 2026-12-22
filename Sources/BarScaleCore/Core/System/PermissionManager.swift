import AppKit
import ApplicationServices
import Combine
import Foundation

/// 统一管理系统授权状态与引导：
/// - 辅助功能 / 设备控制和数据访问（Accessibility）：用于实时通过 AXExtrasMenuBar 扫描所有运行中菜单栏图标
/// - 完全磁盘访问权限（Full Disk Access）：用于读取 macOS 27 `com.apple.MenuBar.plist` 与 `group.com.apple.controlcenter.plist`
/// - macOS 27 原生菜单栏引擎可用性检测
@MainActor
public final class PermissionManager: ObservableObject {
    public static let shared = PermissionManager()

    @Published public private(set) var isAccessibilityGranted: Bool = false
    @Published public private(set) var isFullDiskAccessGranted: Bool = false
    @Published public private(set) var isNativeEngineSupported: Bool = false

    private var pollTimer: Timer?

    /// 至少已具备一项菜单栏扫描来源（辅助功能或完全磁盘访问）
    public var hasDiscoveryPermission: Bool {
        isAccessibilityGranted || isFullDiskAccessGranted
    }

    /// macOS 27 将「辅助功能」高权限项纳入「设备控制和数据访问」，文案按系统版本精准匹配
    public var accessibilityPaneDisplayName: String {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
            return "设备控制和数据访问（辅助功能）"
        }
        return "辅助功能（Accessibility）"
    }

    public init() {
        isNativeEngineSupported = NativeMenuBarAssertionEngine.isSupported
        refresh()
    }

    public func refresh() {
        let ax = AXIsProcessTrusted()
        let fda = Self.checkFullDiskAccess()
        if isAccessibilityGranted != ax {
            isAccessibilityGranted = ax
        }
        if isFullDiskAccessGranted != fda {
            isFullDiskAccessGranted = fda
        }
    }

    /// 仅在设置窗口打开期间轻量轮询（1.2s），用户切换系统开关后 UI 即刻变绿
    public func startLiveMonitoring() {
        refresh()
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stopLiveMonitoring() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// 弹出系统辅助功能授权提示，并打开对应设置页
    public func requestAccessibilityAuthorization() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openAccessibilitySettings()
        refresh()
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 探测能否读取 macOS 27 菜单栏容器配置（或 Safari/TCC 受保护路径）以判断完全磁盘访问权限
    nonisolated public static func checkFullDiskAccess() -> Bool {
        let home = NSHomeDirectory()
        let candidates = [
            home + "/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist",
            home + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist",
            home + "/Library/Safari/Bookmarks.plist"
        ]
        for path in candidates {
            if FileManager.default.isReadableFile(atPath: path),
               let handle = FileHandle(forReadingAtPath: path) {
                try? handle.close()
                return true
            }
        }
        return false
    }
}
