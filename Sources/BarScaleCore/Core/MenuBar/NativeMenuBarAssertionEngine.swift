import Foundation
import ObjectiveC

/// macOS 27+ 系统原生菜单栏显隐引擎：
/// 动态加载 `/System/Library/PrivateFrameworks/MenuBarClientCore.framework` 中的
/// `MBAssessmentModeAssertion` / `MBAssessmentModeConfiguration`，由 `MenuBarAgent` 原生隐藏与重排菜单栏图标。
///
/// 优势：
/// - 彻底告别 `NSStatusItem.length` 空白占位块投机方案，零空白缝隙、零遮挡前台应用菜单、零 `<<` 溢出；
/// - 基于系统 Assertion 机制，应用退出或异常崩溃时 macOS 自动恢复 100% 菜单栏图标；
/// - 运行时动态探测框架可用性，macOS 15–26 无此框架时优雅软降级，不崩溃。
@MainActor
public final class NativeMenuBarAssertionEngine {
    nonisolated private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"

    private typealias ConfigInitFn = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> AnyObject?
    private typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, @escaping @convention(block) (NSError?) -> Void) -> Void

    nonisolated(unsafe) private static let loadedHandle: UnsafeMutableRawPointer? = dlopen(frameworkPath, RTLD_LAZY)

    /// 当前 macOS 是否具备系统原生 `MenuBarClientCore` 显隐引擎
    nonisolated public static var isSupported: Bool {
        guard loadedHandle != nil else { return false }
        return NSClassFromString("MBAssessmentModeAssertion") != nil
            && NSClassFromString("MBAssessmentModeConfiguration") != nil
    }

    /// 放行所有系统内置状态模块（时钟、控制中心、电池、Wi-Fi、蓝牙、声音、聚焦等）
    private static let allSystemItemIdentifiers: NSArray = (0...64).map { NSNumber(value: $0) } as NSArray

    private var activeAssertion: NSObject?
    private var lastAppliedBundleSet: Set<String>?
    private var generation: UInt64 = 0

    public init() {}

    /// 仅在顶部菜单栏显示 `allowedBundleIdentifiers` 列表中的应用图标，其余应用图标由 `MenuBarAgent` 原生隐藏。
    /// 传入 `nil` 表示解除限制、恢复显示全部图标。
    public func applyAllowedBundles(_ allowedBundleIdentifiers: Set<String>?) {
        guard Self.isSupported else { return }

        // 状态未变化时直接跳过，避免无谓重排闪烁
        if allowedBundleIdentifiers == lastAppliedBundleSet {
            return
        }

        generation &+= 1
        let expectedGen = generation

        guard let allowedSet = allowedBundleIdentifiers else {
            restoreAll()
            return
        }

        guard let assertionCls = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              let configCls = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type
        else {
            return
        }

        let initSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        let activateSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        guard let initIMP = class_getMethodImplementation(configCls, initSel),
              let activateIMP = class_getMethodImplementation(assertionCls, activateSel)
        else {
            return
        }

        let initFn = unsafeBitCast(initIMP, to: ConfigInitFn.self)
        let activateFn = unsafeBitCast(activateIMP, to: ActivateFn.self)

        guard let allocRaw = configCls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject else {
            return
        }

        let sortedBundles = allowedSet.sorted() as NSArray
        guard let config = initFn(allocRaw, initSel, Self.allSystemItemIdentifiers, sortedBundles) else {
            return
        }

        let nextAssertion = assertionCls.init()
        let previousAssertion = activeAssertion
        lastAppliedBundleSet = allowedSet

        // 先激活新 Assertion，再释放旧 Assertion，实现平滑无闪烁切换
        activateFn(nextAssertion, activateSel, config) { [weak self] error in
            Task { @MainActor in
                guard let self else {
                    nextAssertion.perform(NSSelectorFromString("invalidate"))
                    return
                }
                if self.generation != expectedGen || error != nil {
                    nextAssertion.perform(NSSelectorFromString("invalidate"))
                    return
                }
                self.activeAssertion = nextAssertion
                previousAssertion?.perform(NSSelectorFromString("invalidate"))
            }
        }
    }

    /// 立即解除全部隐藏，恢复系统完整菜单栏
    public func restoreAll() {
        generation &+= 1
        lastAppliedBundleSet = nil
        if let existing = activeAssertion {
            existing.perform(NSSelectorFromString("invalidate"))
            activeAssertion = nil
        }
    }
}
