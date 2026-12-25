import AppKit
import ApplicationServices
import Combine
import Foundation

/// 统一管理系统授权状态与引导：
/// - 完全磁盘访问权限（核心推荐）：读取 macOS 27 `com.apple.MenuBar.plist` 与 `group.com.apple.controlcenter.plist`
/// - 辅助功能 / 设备控制和数据访问（可选增强）：通过 AXExtrasMenuBar 实时补充扫描尚未写入系统注册表的新启动应用
/// - 内置 `tccutil reset Accessibility` 一键清理旧版本残余 CDHash 授权记录，根治「开关已开但检测未通过」
@MainActor
public final class PermissionManager: ObservableObject {
    public static let shared = PermissionManager()

    @Published public private(set) var isAccessibilityGranted: Bool = false
    @Published public private(set) var isFullDiskAccessGranted: Bool = false
    @Published public private(set) var isNativeEngineSupported: Bool = false
    @Published public private(set) var lastActionMessage: String?

    private var pollTimer: Timer?

    /// 至少已具备一项菜单栏扫描来源（完全磁盘访问权限即可独立完成全部核心功能）
    public var hasDiscoveryPermission: Bool {
        isFullDiskAccessGranted || isAccessibilityGranted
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

    /// 校验传递给 `/usr/bin/tccutil` 的 Bundle ID，防止异常字符或 `-` 参数注入
    nonisolated public static func isValidBundleIdentifier(_ bundleID: String) -> Bool {
        guard !bundleID.isEmpty, bundleID.count <= 255, !bundleID.hasPrefix("-") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return bundleID.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// 彻底清除旧版本残余的 TCC 辅助功能缓存（cdhash 不匹配根源），再重新拉起授权弹窗（异步执行，不阻塞主线程）
    public func resetAndRequestAccessibilityAuthorization() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.barscale.app"
        guard Self.isValidBundleIdentifier(bundleID) else {
            lastActionMessage = "无效的 Bundle Identifier，已跳过 tccutil 重置。"
            requestAccessibilityAuthorization()
            return
        }
        Task { @MainActor [weak self] in
            let outcome = await Self.runTCCReset(service: "Accessibility", bundleID: bundleID)
            guard let self else { return }
            switch outcome {
            case .success(let status):
                self.lastActionMessage = status == 0
                    ? "已清除旧版授权缓存，请在系统设置中重新打开 BarScale 开关。"
                    : "清除旧授权返回状态 \(status)，请手动在系统设置中删除并重新添加 BarScale。"
            case .failure(let error):
                self.lastActionMessage = "执行 tccutil 失败：\(error.localizedDescription)"
            }
            self.requestAccessibilityAuthorization()
        }
    }

    /// 彻底清除旧版本残余的完全磁盘访问权限 TCC 缓存，再打开系统设置重新开启（异步执行，不阻塞主线程）
    public func resetAndOpenFullDiskAccessSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.barscale.app"
        guard Self.isValidBundleIdentifier(bundleID) else {
            lastActionMessage = "无效的 Bundle Identifier，已跳过 tccutil 重置。"
            openFullDiskAccessSettings()
            refresh()
            return
        }
        Task { @MainActor [weak self] in
            let outcome = await Self.runTCCReset(service: "SystemPolicyAllFiles", bundleID: bundleID)
            guard let self else { return }
            switch outcome {
            case .success(let status):
                self.lastActionMessage = status == 0
                    ? "已清除旧版完全磁盘访问缓存，请在系统设置中重新添加或打开 BarScale（本次采用固定 Bundle ID 签名，后续升级不再失效）。"
                    : "清除返回状态 \(status)，请在「完全磁盘访问权限」列表中选中 BarScale 点「-」删除后重新添加。"
            case .failure(let error):
                self.lastActionMessage = "执行 tccutil 失败：\(error.localizedDescription)"
            }
            self.openFullDiskAccessSettings()
            self.refresh()
        }
    }

    nonisolated private static func runTCCReset(service: String, bundleID: String) async -> Result<Int32, Error> {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                return .success(process.terminationStatus)
            } catch {
                return .failure(error)
            }
        }.value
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

    /// 探测能否读取 macOS 27 菜单栏容器配置以判断完全磁盘访问权限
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
