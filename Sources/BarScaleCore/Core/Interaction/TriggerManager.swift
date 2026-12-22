import AppKit
import Combine
import Foundation

/// 管理悬停自动展开（带防误触延迟）、悬停移出平滑收起，以及点击外部 / 切窗口 / Esc / 空闲定时自动收起
@MainActor
public final class TriggerManager {
    private let settings: SettingsStore
    private weak var statusBar: StatusBarController?
    private weak var floatingBar: FloatingBarPanelController?

    public var onHoverExpandTriggered: (() -> Void)?
    public var onAutoRehideTriggered: (() -> Void)?

    private var mouseMoveMonitor: Any?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    private var hoverEnterTimer: Timer?
    private var hoverLeaveTimer: Timer?
    private var rehideTimer: Timer?
    private var expandedViaHover: Bool = false
    private var cancellables: Set<AnyCancellable> = []

    public init(
        settings: SettingsStore,
        statusBar: StatusBarController,
        floatingBar: FloatingBarPanelController
    ) {
        self.settings = settings
        self.statusBar = statusBar
        self.floatingBar = floatingBar

        setupMonitors()
        bindSettings()
    }

    public func shutdown() {
        cancelAllTimers()
        if let m = mouseMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = globalClickMonitor { NSEvent.removeMonitor(m) }
        if let m = localKeyMonitor { NSEvent.removeMonitor(m) }
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    /// 每次展开后调用，记录是否由悬停触发，并按需启动延时自动收起
    public func notifyExpanded(viaHover: Bool = false) {
        expandedViaHover = viaHover
        hoverEnterTimer?.invalidate()
        hoverEnterTimer = nil
        hoverLeaveTimer?.invalidate()
        hoverLeaveTimer = nil
        scheduleAutoRehideIfNeeded()
    }

    /// 每次收起后调用，清理所有定时器
    public func notifyCollapsed() {
        expandedViaHover = false
        cancelAllTimers()
    }

    private func cancelAllTimers() {
        hoverEnterTimer?.invalidate()
        hoverEnterTimer = nil
        hoverLeaveTimer?.invalidate()
        hoverLeaveTimer = nil
        rehideTimer?.invalidate()
        rehideTimer = nil
    }

    private func bindSettings() {
        settings.$expandTriggerMode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshMouseMoveMonitor()
            }
            .store(in: &cancellables)
    }

    private func setupMonitors() {
        refreshMouseMoveMonitor()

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
                    self?.onAutoRehideTriggered?()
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
                      self.statusBar?.isAnyExpanded == true
                else { return }
                self.onAutoRehideTriggered?()
            }
        }
    }

    private func refreshMouseMoveMonitor() {
        if let existing = mouseMoveMonitor {
            NSEvent.removeMonitor(existing)
            mouseMoveMonitor = nil
        }

        guard settings.expandTriggerMode.supportsHover else {
            hoverEnterTimer?.invalidate()
            hoverEnterTimer = nil
            hoverLeaveTimer?.invalidate()
            hoverLeaveTimer = nil
            return
        }

        mouseMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            Task { @MainActor in
                self?.handleMouseMoved()
            }
        }
    }

    private func handleMouseMoved() {
        guard settings.expandTriggerMode.supportsHover,
              let statusBar
        else {
            hoverEnterTimer?.invalidate()
            hoverEnterTimer = nil
            return
        }

        let mouseLoc = NSEvent.mouseLocation

        // 1. 当前处于收起态：检测悬停进入 toggle 按钮触发区
        if !statusBar.isAnyExpanded {
            hoverLeaveTimer?.invalidate()
            hoverLeaveTimer = nil

            // 按下鼠标拖拽窗口时不触发悬停展开，彻底防误触
            guard NSEvent.pressedMouseButtons == 0,
                  let toggleWindow = statusBar.toggleItem.button?.window
            else {
                hoverEnterTimer?.invalidate()
                hoverEnterTimer = nil
                return
            }

            let hoverZone = toggleWindow.frame.insetBy(dx: -12, dy: -2)
            if hoverZone.contains(mouseLoc) {
                if hoverEnterTimer == nil {
                    let delay = max(0.05, settings.hoverDelaySeconds)
                    hoverEnterTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                        Task { @MainActor in
                            guard let self,
                                  self.settings.expandTriggerMode.supportsHover,
                                  NSEvent.pressedMouseButtons == 0,
                                  let win = self.statusBar?.toggleItem.button?.window,
                                  win.frame.insetBy(dx: -14, dy: -4).contains(NSEvent.mouseLocation)
                            else { return }
                            self.hoverEnterTimer = nil
                            self.onHoverExpandTriggered?()
                        }
                    }
                }
            } else {
                hoverEnterTimer?.invalidate()
                hoverEnterTimer = nil
            }
            return
        }

        // 2. 当前处于展开态且由悬停（或纯悬停模式）触发：检测光标是否已移出菜单栏与悬浮栏及两者衔接走廊
        if expandedViaHover || settings.expandTriggerMode == .hover {
            if isCursorInActiveHoverCorridor(mouseLoc: mouseLoc, statusBar: statusBar) {
                hoverLeaveTimer?.invalidate()
                hoverLeaveTimer = nil
            } else if hoverLeaveTimer == nil {
                let leaveDelay = max(0.15, settings.hoverLeaveHideDelaySeconds)
                hoverLeaveTimer = Timer.scheduledTimer(withTimeInterval: leaveDelay, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self,
                              let sb = self.statusBar,
                              sb.isAnyExpanded
                        else { return }
                        self.hoverLeaveTimer = nil
                        if !self.isCursorInActiveHoverCorridor(mouseLoc: NSEvent.mouseLocation, statusBar: sb) {
                            self.onAutoRehideTriggered?()
                        }
                    }
                }
            }
        }
    }

    /// 判定光标是否仍在菜单栏、第二行悬浮栏，或两者之间的过渡走廊内
    private func isCursorInActiveHoverCorridor(mouseLoc: NSPoint, statusBar: StatusBarController) -> Bool {
        let screen = statusBar.activeScreen
        let menuBarStrip = CGRect(
            x: screen.frame.minX,
            y: screen.visibleFrame.maxY - 6,
            width: screen.frame.width,
            height: (screen.frame.maxY - screen.visibleFrame.maxY) + 10
        )
        if menuBarStrip.contains(mouseLoc) {
            return true
        }

        if let floatingBar, floatingBar.isVisible {
            let panelRect = floatingBar.panelFrame
            let expandedPanel = panelRect.insetBy(dx: -12, dy: -12)
            if expandedPanel.contains(mouseLoc) {
                return true
            }
            // 从菜单栏向下滑入悬浮栏的垂直衔接走廊
            let bridgeRect = CGRect(
                x: panelRect.minX - 12,
                y: panelRect.maxY,
                width: panelRect.width + 24,
                height: max(0, screen.visibleFrame.maxY - panelRect.maxY + 4)
            )
            if bridgeRect.contains(mouseLoc) {
                return true
            }
        }

        return false
    }

    private func handleGlobalClick() {
        guard settings.rehideOnOutsideClick,
              let statusBar,
              statusBar.isAnyExpanded
        else {
            return
        }

        let mouseLoc = NSEvent.mouseLocation

        if let floatingBar, floatingBar.isVisible, floatingBar.panelFrame.contains(mouseLoc) {
            return
        }

        let screen = statusBar.activeScreen
        let menuBarRect = CGRect(
            x: screen.frame.minX,
            y: screen.visibleFrame.maxY,
            width: screen.frame.width,
            height: screen.frame.maxY - screen.visibleFrame.maxY + 2
        )
        if menuBarRect.contains(mouseLoc) {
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
                guard let self, let statusBar = self.statusBar, statusBar.isAnyExpanded else { return }
                if self.isCursorInActiveHoverCorridor(mouseLoc: NSEvent.mouseLocation, statusBar: statusBar) {
                    self.scheduleAutoRehideIfNeeded()
                    return
                }
                self.onAutoRehideTriggered?()
            }
        }
    }
}
