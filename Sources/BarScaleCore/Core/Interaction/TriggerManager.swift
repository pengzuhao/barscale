import AppKit
import Combine
import Foundation

/// 零权限触发与自动收起管理器：
/// - 悬停进入由 StatusBarController 原生 NSTrackingArea 触发（空闲 0 轮询、无需任何系统权限）
/// - 展开期间仅在必要时轻量检测 NSEvent.mouseLocation 移出菜单栏自动收起（编辑布局模式下暂停自动收起）
@MainActor
public final class TriggerManager {
    private let settings: SettingsStore
    private weak var statusBar: StatusBarController?

    public var onHoverExpandTriggered: (() -> Void)?
    public var onAutoRehideTriggered: (() -> Void)?

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var hoverEnterTimer: Timer?
    private var hoverLeaveCheckTimer: Timer?
    private var hoverLeftSince: Date?
    private var rehideTimer: Timer?
    private var expandedViaHover: Bool = false
    private var cancellables: Set<AnyCancellable> = []

    public init(settings: SettingsStore, statusBar: StatusBarController) {
        self.settings = settings
        self.statusBar = statusBar

        setupMonitors()
        bindSettings()
    }

    public func shutdown() {
        cancelAllTimers()
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    /// 由 StatusBarController 的 NSTrackingArea 在光标进入 BarScale 按钮时调用
    public func handleToggleHoverEntered() {
        guard settings.expandTriggerMode.supportsHover,
              let statusBar,
              !statusBar.isAnyExpanded,
              !statusBar.isEditLayoutMode,
              NSEvent.pressedMouseButtons == 0
        else {
            return
        }

        hoverEnterTimer?.invalidate()
        let delay = max(0.05, settings.hoverDelaySeconds)
        hoverEnterTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      self.settings.expandTriggerMode.supportsHover,
                      let sb = self.statusBar,
                      !sb.isAnyExpanded,
                      NSEvent.pressedMouseButtons == 0
                else { return }
                self.hoverEnterTimer = nil
                self.onHoverExpandTriggered?()
            }
        }
    }

    /// 由 StatusBarController 的 NSTrackingArea 在光标离开 BarScale 按钮时调用
    public func handleToggleHoverExited() {
        hoverEnterTimer?.invalidate()
        hoverEnterTimer = nil
    }

    public func notifyExpanded(viaHover: Bool = false) {
        expandedViaHover = viaHover
        hoverEnterTimer?.invalidate()
        hoverEnterTimer = nil
        hoverLeftSince = nil

        if statusBar?.isEditLayoutMode == true {
            hoverLeaveCheckTimer?.invalidate()
            hoverLeaveCheckTimer = nil
            rehideTimer?.invalidate()
            rehideTimer = nil
            return
        }

        if viaHover || settings.expandTriggerMode == .hover {
            startHoverLeaveWatcher()
        }
        scheduleAutoRehideIfNeeded()
    }

    public func notifyCollapsed() {
        expandedViaHover = false
        hoverLeftSince = nil
        cancelAllTimers()
    }

    private func cancelAllTimers() {
        hoverEnterTimer?.invalidate()
        hoverEnterTimer = nil
        hoverLeaveCheckTimer?.invalidate()
        hoverLeaveCheckTimer = nil
        rehideTimer?.invalidate()
        rehideTimer = nil
    }

    private func bindSettings() {
        settings.$expandTriggerMode
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                guard let self else { return }
                if !mode.supportsHover {
                    self.hoverEnterTimer?.invalidate()
                    self.hoverEnterTimer = nil
                    self.hoverLeaveCheckTimer?.invalidate()
                    self.hoverLeaveCheckTimer = nil
                }
            }
            .store(in: &cancellables)
    }

    private func setupMonitors() {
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
                      !sb.isEditLayoutMode
                else { return }
                self.onAutoRehideTriggered?()
            }
        }
    }

    private func startHoverLeaveWatcher() {
        hoverLeaveCheckTimer?.invalidate()
        hoverLeftSince = nil

        hoverLeaveCheckTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      let sb = self.statusBar,
                      sb.isAnyExpanded,
                      !sb.isEditLayoutMode
                else {
                    self?.hoverLeaveCheckTimer?.invalidate()
                    self?.hoverLeaveCheckTimer = nil
                    return
                }

                // 正在拖拽（如 ⌘+拖拽整理图标）时不自动收起
                if NSEvent.pressedMouseButtons != 0 {
                    self.hoverLeftSince = nil
                    return
                }

                if Self.isCursorInMenuBarStrip(mouseLoc: NSEvent.mouseLocation, screen: sb.activeScreen) {
                    self.hoverLeftSince = nil
                } else {
                    let now = Date()
                    if let leftSince = self.hoverLeftSince {
                        if now.timeIntervalSince(leftSince) >= max(0.15, self.settings.hoverLeaveHideDelaySeconds) {
                            self.hoverLeaveCheckTimer?.invalidate()
                            self.hoverLeaveCheckTimer = nil
                            self.onAutoRehideTriggered?()
                        }
                    } else {
                        self.hoverLeftSince = now
                    }
                }
            }
        }
    }

    private func handleGlobalClick() {
        guard settings.rehideOnOutsideClick,
              let statusBar,
              statusBar.isAnyExpanded,
              !statusBar.isEditLayoutMode
        else {
            return
        }

        if Self.isCursorInMenuBarStrip(mouseLoc: NSEvent.mouseLocation, screen: statusBar.activeScreen) {
            return
        }

        onAutoRehideTriggered?()
    }

    private func scheduleAutoRehideIfNeeded() {
        rehideTimer?.invalidate()
        rehideTimer = nil

        guard settings.autoRehideEnabled else { return }
        let delay = max(1.5, settings.autoRehideDelaySeconds)

        rehideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self,
                      let sb = self.statusBar,
                      sb.isAnyExpanded,
                      !sb.isEditLayoutMode
                else { return }

                if NSEvent.pressedMouseButtons != 0 ||
                   Self.isCursorInMenuBarStrip(mouseLoc: NSEvent.mouseLocation, screen: sb.activeScreen) {
                    self.scheduleAutoRehideIfNeeded()
                    return
                }

                self.onAutoRehideTriggered?()
            }
        }
    }

    /// 判断光标是否仍在顶部菜单栏活动区域（含 8pt 容错带）
    public static func isCursorInMenuBarStrip(mouseLoc: NSPoint, screen: NSScreen) -> Bool {
        mouseLoc.x >= screen.frame.minX &&
        mouseLoc.x <= screen.frame.maxX &&
        mouseLoc.y >= screen.visibleFrame.maxY - 8
    }
}
