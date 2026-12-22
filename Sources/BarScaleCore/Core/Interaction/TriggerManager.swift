import AppKit
import Combine
import Foundation

/// 菜单栏展开的触发来源，用于区分悬停预览与显式切换（点击/快捷键）的收起生命周期
public enum ExpandSource: Equatable, Sendable {
    case hover
    case click
    case hotkey
}

/// 指针与展开状态查询协议（使 TriggerManager 无需 WindowServer 即可在无头 CI 完整单元测试）
@MainActor
public protocol TriggerPointerTarget: AnyObject {
    var isAnyExpanded: Bool { get }
    func isCursorOverToggle(_ mouseLocation: NSPoint) -> Bool
    func isCursorInAnyMenuBarStrip(_ mouseLocation: NSPoint, verticalGrace: CGFloat) -> Bool
}

extension StatusBarController: TriggerPointerTarget {}

/// 多屏悬停（Hover）与自动收起管理器：
/// - 悬停展开（`.hover`）：光标离开顶部菜单栏后按 `hoverLeaveHideDelaySeconds` 平滑收起（点击图标下拉菜单时暂停）
/// - 快捷键/点击展开（`.hotkey` / `.click`）：即使当前处于纯 Hover 模式，也绝不因光标不在菜单栏而 0.45s 闪关；
///   保持展示直至再次按快捷键 / 点外部 / 切应用 / Esc / 空闲超时（若在 Hover 模式下光标实际移上过菜单栏后再移离，则平滑收起）
@MainActor
public final class TriggerManager {
    private let settings: SettingsStore
    private weak var target: TriggerPointerTarget?

    public var onHoverExpandTriggered: (() -> Void)?
    public var onAutoRehideTriggered: (() -> Void)?

    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var hoverPollTimer: Timer?
    private var hoverEnterStartTime: Date?
    private var hoverLeaveStartTime: Date?
    private var rehideTimer: Timer?
    private var currentExpandSource: ExpandSource?
    private var cursorVisitedMenuBarSinceExpand: Bool = false
    private var clickedInsideMenuBarSinceExpand: Bool = false
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore, statusBar: TriggerPointerTarget, installEventMonitors: Bool = true) {
        self.settings = settings
        self.target = statusBar

        if installEventMonitors {
            setupMonitors()
            updateHoverWatcherLifecycle()
        }
        bindSettings(installTimers: installEventMonitors)
    }

    public func shutdown() {
        stopHoverWatcher()
        cancelRehideTimer()
        if let m = globalMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    public func notifyExpanded(source: ExpandSource) {
        currentExpandSource = source
        cursorVisitedMenuBarSinceExpand = (source == .hover)
        clickedInsideMenuBarSinceExpand = false
        hoverEnterStartTime = nil
        hoverLeaveStartTime = nil
        updateHoverWatcherLifecycle()
        scheduleAutoRehideIfNeeded()
    }

    public func notifyCollapsed() {
        currentExpandSource = nil
        cursorVisitedMenuBarSinceExpand = false
        clickedInsideMenuBarSinceExpand = false
        hoverEnterStartTime = nil
        hoverLeaveStartTime = nil
        cancelRehideTimer()
        updateHoverWatcherLifecycle()
    }

    private func bindSettings(installTimers: Bool) {
        settings.$expandTriggerMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.hoverEnterStartTime = nil
                self?.hoverLeaveStartTime = nil
                if installTimers {
                    self?.updateHoverWatcherLifecycle()
                }
            }
            .store(in: &cancellables)
    }

    private func setupMonitors() {
        globalMouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.evaluatePointerPosition(NSEvent.mouseLocation)
            }
        }

        localMouseMoveMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved]
        ) { [weak self] event in
            Task { @MainActor in
                self?.evaluatePointerPosition(NSEvent.mouseLocation)
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleGlobalClick()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                Task { @MainActor in
                    guard let self, self.target?.isAnyExpanded == true else { return }
                    self.onAutoRehideTriggered?()
                }
            }
            return event
        }

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.settings.rehideOnAppSwitch,
                      let sb = self.target,
                      sb.isAnyExpanded
                else { return }
                self.onAutoRehideTriggered?()
            }
        }
    }

    private func updateHoverWatcherLifecycle() {
        let needsHoverTracking = settings.expandTriggerMode.supportsHover || currentExpandSource == .hover
        if needsHoverTracking {
            if hoverPollTimer == nil {
                let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        self?.evaluatePointerPosition(NSEvent.mouseLocation)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                hoverPollTimer = timer
            }
        } else {
            stopHoverWatcher()
        }
    }

    private func stopHoverWatcher() {
        hoverPollTimer?.invalidate()
        hoverPollTimer = nil
        hoverEnterStartTime = nil
        hoverLeaveStartTime = nil
    }

    /// 核心指针状态机（支持单元测试注入坐标与时间戳）
    public func evaluatePointerPosition(_ mouseLoc: NSPoint, now: Date = Date(), pressedButtons: Int = NSEvent.pressedMouseButtons) {
        guard let sb = target else { return }

        if pressedButtons != 0 {
            hoverEnterStartTime = nil
            hoverLeaveStartTime = nil
            return
        }

        if !sb.isAnyExpanded {
            guard settings.expandTriggerMode.supportsHover else {
                hoverEnterStartTime = nil
                return
            }

            if sb.isCursorOverToggle(mouseLoc) {
                if let start = hoverEnterStartTime {
                    if now.timeIntervalSince(start) >= max(0.05, settings.hoverDelaySeconds) {
                        hoverEnterStartTime = nil
                        onHoverExpandTriggered?()
                    }
                } else {
                    hoverEnterStartTime = now
                }
            } else {
                hoverEnterStartTime = nil
            }
        } else {
            let inMenuBar = sb.isCursorInAnyMenuBarStrip(mouseLoc, verticalGrace: 10)
            if inMenuBar {
                cursorVisitedMenuBarSinceExpand = true
                hoverLeaveStartTime = nil
                return
            }

            // 仅在以下场景执行移出菜单栏自动收起：
            // 1) 本次是 Hover 触发展开；或
            // 2) 当前为纯 Hover 模式且用户已实际把光标移上菜单栏看过后再移离
            // 快捷键/点击展开且光标未上过菜单栏时，绝不因鼠标原本在屏幕中间就闪关！
            let allowHoverLeaveCollapse: Bool
            switch currentExpandSource {
            case .hover:
                allowHoverLeaveCollapse = true
            case .hotkey, .click:
                allowHoverLeaveCollapse = (settings.expandTriggerMode == .hover) && cursorVisitedMenuBarSinceExpand
            case nil:
                allowHoverLeaveCollapse = false
            }

            guard allowHoverLeaveCollapse && !clickedInsideMenuBarSinceExpand else {
                hoverLeaveStartTime = nil
                return
            }

            if let leftSince = hoverLeaveStartTime {
                if now.timeIntervalSince(leftSince) >= max(0.15, settings.hoverLeaveHideDelaySeconds) {
                    hoverLeaveStartTime = nil
                    onAutoRehideTriggered?()
                }
            } else {
                hoverLeaveStartTime = now
            }
        }
    }

    private func handleGlobalClick() {
        guard let sb = target, sb.isAnyExpanded else { return }

        let mouseLoc = NSEvent.mouseLocation
        if sb.isCursorInAnyMenuBarStrip(mouseLoc, verticalGrace: 10) {
            // 用户正在点击某个折叠区图标的下拉菜单，暂停移出即收起
            cursorVisitedMenuBarSinceExpand = true
            clickedInsideMenuBarSinceExpand = true
            hoverLeaveStartTime = nil
            scheduleAutoRehideIfNeeded()
            return
        }

        if settings.rehideOnOutsideClick {
            onAutoRehideTriggered?()
        }
    }

    private func scheduleAutoRehideIfNeeded() {
        cancelRehideTimer()
        guard settings.autoRehideEnabled else { return }

        let delay = max(1.5, settings.autoRehideDelaySeconds)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      let sb = self.target,
                      sb.isAnyExpanded
                else { return }

                if NSEvent.pressedMouseButtons != 0 ||
                   sb.isCursorInAnyMenuBarStrip(NSEvent.mouseLocation, verticalGrace: 10) {
                    self.scheduleAutoRehideIfNeeded()
                    return
                }

                self.onAutoRehideTriggered?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        rehideTimer = timer
    }

    private func cancelRehideTimer() {
        rehideTimer?.invalidate()
        rehideTimer = nil
    }
}
