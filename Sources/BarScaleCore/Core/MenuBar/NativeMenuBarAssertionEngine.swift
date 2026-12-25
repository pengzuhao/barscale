import Foundation
import ObjectiveC

/// 抽象系统原生断言后端，既隔离 Objective-C 私有框架调用，又支持无头单元测试验证并发竞争与失败恢复。
@MainActor
public protocol MenuBarAssertionBackend: AnyObject {
    var isAvailable: Bool { get }
    func activate(allowedBundles: [String], completion: @escaping @MainActor (AnyObject?, Error?) -> Void)
    func invalidate(_ token: AnyObject)
}

@MainActor
private final class LiveMenuBarClientCoreBackend: MenuBarAssertionBackend {
    private typealias AllocFn = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
    private typealias ConfigInitFn = @convention(c) (Unmanaged<AnyObject>, Selector, NSArray, NSArray) -> Unmanaged<AnyObject>?
    private typealias ActivateFn = @convention(c) (AnyObject, Selector, AnyObject, @escaping @convention(block) (NSError?) -> Void) -> Void

    /// 放行所有系统内置状态模块（时钟、控制中心、电池、Wi-Fi、蓝牙、声音、聚焦等）
    private static let allSystemItemIdentifiers: NSArray = (0...64).map { NSNumber(value: $0) } as NSArray

    var isAvailable: Bool {
        NativeMenuBarAssertionEngine.isSupported
    }

    func activate(allowedBundles: [String], completion: @escaping @MainActor (AnyObject?, Error?) -> Void) {
        guard let assertionCls = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              let configCls = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type
        else {
            completion(nil, NSError(domain: "BarScale.Assertion", code: 1, userInfo: [NSLocalizedDescriptionKey: "MenuBarClientCore classes unavailable"]))
            return
        }

        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        let activateSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")

        // 使用 class_getClassMethod / class_getInstanceMethod 严格验证方法存在性，
        // 避免 class_getMethodImplementation 对未知选择器返回 _objc_msgForward 导致崩溃。
        guard let allocMethod = class_getClassMethod(configCls, allocSel),
              let initMethod = class_getInstanceMethod(configCls, initSel),
              let activateMethod = class_getInstanceMethod(assertionCls, activateSel)
        else {
            completion(nil, NSError(domain: "BarScale.Assertion", code: 2, userInfo: [NSLocalizedDescriptionKey: "MenuBarClientCore selectors mismatch"]))
            return
        }

        let allocFn = unsafeBitCast(method_getImplementation(allocMethod), to: AllocFn.self)
        let initFn = unsafeBitCast(method_getImplementation(initMethod), to: ConfigInitFn.self)
        let activateFn = unsafeBitCast(method_getImplementation(activateMethod), to: ActivateFn.self)

        guard let allocated = allocFn(configCls, allocSel) else {
            completion(nil, NSError(domain: "BarScale.Assertion", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate MBAssessmentModeConfiguration"]))
            return
        }

        let sortedBundles = allowedBundles as NSArray
        guard let configUnmanaged = initFn(allocated, initSel, Self.allSystemItemIdentifiers, sortedBundles) else {
            completion(nil, NSError(domain: "BarScale.Assertion", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to initialize MBAssessmentModeConfiguration"]))
            return
        }
        let config = configUnmanaged.takeRetainedValue()
        let nextAssertion = assertionCls.init()

        activateFn(nextAssertion, activateSel, config) { error in
            Task { @MainActor in
                completion(nextAssertion, error)
            }
        }
    }

    func invalidate(_ token: AnyObject) {
        guard let obj = token as? NSObject else { return }
        let sel = NSSelectorFromString("invalidate")
        if obj.responds(to: sel) {
            _ = obj.perform(sel)
        }
    }
}

/// macOS 27+ 系统原生菜单栏显隐引擎：
/// 动态加载 `/System/Library/PrivateFrameworks/MenuBarClientCore.framework` 中的
/// `MBAssessmentModeAssertion` / `MBAssessmentModeConfiguration`，由 `MenuBarAgent` 原生隐藏与重排菜单栏图标。
///
/// 优势：
/// - 彻底告别 `NSStatusItem.length` 空白占位块投机方案，零空白缝隙、零遮挡前台应用菜单、零 `<<` 溢出；
/// - 基于系统 Assertion 机制，应用退出或异常崩溃时 macOS 自动恢复 100% 菜单栏图标；
/// - 运行时动态探测框架与全部方法签名，macOS 15–26 无此框架或方法变更时优雅软降级，不崩溃。
@MainActor
public final class NativeMenuBarAssertionEngine {
    nonisolated private static let frameworkPath = "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    nonisolated(unsafe) private static let loadedHandle: UnsafeMutableRawPointer? = dlopen(frameworkPath, RTLD_LAZY)

    /// 当前 macOS 是否具备完整且选择器匹配的系统原生 `MenuBarClientCore` 显隐引擎
    nonisolated public static var isSupported: Bool {
        guard loadedHandle != nil,
              let assertionCls = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              let configCls = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type
        else {
            return false
        }
        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
        let activateSel = NSSelectorFromString("activateWithConfiguration:completionHandler:")
        let invalidateSel = NSSelectorFromString("invalidate")

        return class_getClassMethod(configCls, allocSel) != nil
            && class_getInstanceMethod(configCls, initSel) != nil
            && class_getInstanceMethod(assertionCls, activateSel) != nil
            && class_getInstanceMethod(assertionCls, invalidateSel) != nil
    }

    private let backend: any MenuBarAssertionBackend
    private var activeAssertion: AnyObject?
    /// 已在系统侧成功生效的允许集合（失败时回滚至此状态，避免重试被误判为无变化而跳过）
    private var activeBundleSet: Set<String>?
    /// 最近一次已发起或已生效的目标允许集合
    private var lastAppliedBundleSet: Set<String>?
    private var generation: UInt64 = 0

    public init(backend: (any MenuBarAssertionBackend)? = nil) {
        self.backend = backend ?? LiveMenuBarClientCoreBackend()
    }

    /// 仅在顶部菜单栏显示 `allowedBundleIdentifiers` 列表中的应用图标，其余应用图标由 `MenuBarAgent` 原生隐藏。
    /// 传入 `nil` 表示解除限制、恢复显示全部图标。
    public func applyAllowedBundles(_ allowedBundleIdentifiers: Set<String>?) {
        guard backend.isAvailable else { return }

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

        lastAppliedBundleSet = allowedSet
        let sortedBundles = allowedSet.sorted()

        // 先激活新 Assertion，再释放旧 Assertion，实现平滑无闪烁切换
        backend.activate(allowedBundles: sortedBundles) { [weak self] nextToken, error in
            guard let self else {
                if let nextToken {
                    // Self is gone; still invalidate via runtime if needed (handled by caller/backend lifetime).
                    let sel = NSSelectorFromString("invalidate")
                    if let obj = nextToken as? NSObject, obj.responds(to: sel) {
                        _ = obj.perform(sel)
                    }
                }
                return
            }

            if self.generation != expectedGen {
                if let nextToken {
                    self.backend.invalidate(nextToken)
                }
                return
            }

            if error != nil || nextToken == nil {
                if let nextToken {
                    self.backend.invalidate(nextToken)
                }
                // 回滚目标集合到当前实际生效集合，确保后续重试不会被去重跳过
                self.lastAppliedBundleSet = self.activeBundleSet
                return
            }

            let previousAssertion = self.activeAssertion
            self.activeAssertion = nextToken
            self.activeBundleSet = allowedSet
            self.lastAppliedBundleSet = allowedSet
            if let previousAssertion {
                self.backend.invalidate(previousAssertion)
            }
        }
    }

    /// 立即解除全部隐藏，恢复系统完整菜单栏
    public func restoreAll() {
        generation &+= 1
        lastAppliedBundleSet = nil
        activeBundleSet = nil
        if let existing = activeAssertion {
            backend.invalidate(existing)
            activeAssertion = nil
        }
    }
}
