import AppKit
import Combine
import Foundation

/// 零权限多屏悬停（Hover）与自动收起管理器：
/// - 结合全局/本地 `mouseMoved` 监听器与轻量 `NSEvent.mouseLocation` 保底轮询（80ms，仅在启用悬停时运行）
/// - 在主屏与副屏、前台与后台均 100% 可靠触发 Hover 展开，无需任何辅助功能或屏幕录制权限
/// - 当用户在展开的菜单栏中点击某图标下拉菜单时自动暂停移出收起，避免误关下拉菜单
@MainActor
public final class TriggerManager {
    private let settings: SettingsStore
    private weak var statusBar: StatusBarController?

    public var onHoverExpandTriggered: (() -> Void)?
    public var onAutoRehideTriggered: (() -> Void)?

    private var globalMouseMoveMonitor: Any?
    private var localMouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var hoverPollTimer: Timer?
    private var hoverEnterStartTime: Date?
    private var hoverLeaveStartTime: Date?
    private var rehideTimer: Timer?
    private var expandedViaHover: Bool = false
    private var clickedInsideMenuBarSinceExpand: Bool = false
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore, statusBar: StatusBarController) {
        self.settings = settings
        self.statusBar = statusBar

        setupMonitors()
        bindSettings()
        updateHoverWatcherLifecycle()
    }

    public func shutdown() {
        stopHoverWatcher()
        cancelRehideTimer()
        if let m = globalMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMouseUpMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    public func notifyExpanded(viaHover: Bool = false) {
        expandedViaHover = viaHover
        clickedInsideMenuBarSinceExpand = false
        hoverEnterStartTime = nil
        hoverLeaveStartTime = nil

        if statusBar?.isOrganizingMode == true {
            cancelRehideTimer()
            return
        }

        updateHoverWatcherLifecycle()
        scheduleAutoRehideIfNeeded()
    }

    public func notifyCollapsed() {
        expandedViaHover = false
        clickedInsideMenuBarSinceExpand = false
        hoverEnterStartTime = nil
        hoverLeaveStartTime = nil
        cancelRehideTimer()
        updateHoverWatcherLifecycle()
    }

    private func bindSettings() {
        settings.$expandTriggerMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.hoverEnterStartTime = nil
                self?.hoverLeaveStartTime = nil
                self?.updateHoverWatcherLifecycle()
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

        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let sb = self.statusBar, sb.isAnyExpanded else { return }
                sb.refreshLayoutHealth()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                Task { @MainActor in
                    guard let self, self.statusBar?.isAnyExpanded == true else { return }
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
                      let sb = self.statusBar,
                      sb.isAnyExpanded,
                      !sb.isOrganizingMode
                else { return }
                self.onAutoRehideTriggered?()
            }
        }
    }

    private func updateHoverWatcherLifecycle() {
        let needsHoverTracking = settings.expandTriggerMode.supportsHover || expandedViaHover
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

    /// 核心指针状态机（支持测试注入坐标）
    public func evaluatePointerPosition(_ mouseLoc: NSPoint, now: Date = Date()) {
        guard let sb = statusBar else { return }

        // 整理模式或正在拖拽（如 ⌘+拖拽）时绝不自动触发展开/收起
        if sb.isOrganizingMode || NSEvent.pressedMouseButtons != 0 {
            hoverEnterStartTime = nil
            hoverLeaveStartTime = nil
            return
        }

        if !sb.isAnyExpanded {
            // 折叠态：检测是否悬停在 `<` 主按钮上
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
            // 展开态：若通过悬停展开（或纯悬停模式）且用户未点开图标下拉菜单，则移离菜单栏后平滑收起
            let shouldAutoCollapseOnLeave = (expandedViaHover || settings.expandTriggerMode == .hover)
                && !clickedInsideMenuBarSinceExpand
            guard shouldAutoCollapseOnLeave else {
                hoverLeaveStartTime = nil
                return
            }

            if sb.isCursorInAnyMenuBarStrip(mouseLoc) {
                hoverLeaveStartTime = nil
            } else {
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
    }

    private func handleGlobalClick() {
        guard let sb = statusBar,
              sb.isAnyExpanded,
              !sb.isOrganizingMode
        else {
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        if sb.isCursorInAnyMenuBarStrip(mouseLoc) {
            // 用户正在点击某个折叠图标打开其下拉菜单：暂停移出即收起，避免误关菜单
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
                      let sb = self.statusBar,
                      sb.isAnyExpanded,
                      !sb.isOrganizingMode
                else { return }

                if NSEvent.pressedMouseButtons != 0 ||
                   sb.isCursorInAnyMenuBarStrip(NSEvent.mouseLocation) {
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
