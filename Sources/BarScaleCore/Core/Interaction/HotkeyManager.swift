import Carbon
import Combine
import Foundation

public enum BarScaleHotkeyAction: UInt32, CaseIterable, Sendable {
    case toggleHidden = 1
    case toggleAlwaysHidden = 2
    case openMainWindow = 3
}

/// 基于 Carbon RegisterEventHotKey 的轻量全局快捷键管理器
@MainActor
public final class HotkeyManager {
    private static let signature: OSType = 0x4253_434C // 'BSCL'

    private let settings: SettingsStore
    private nonisolated(unsafe) var hotKeyRefs: [BarScaleHotkeyAction: EventHotKeyRef] = [:]
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private var cancellables: Set<AnyCancellable> = []

    public var onActionTriggered: ((BarScaleHotkeyAction) -> Void)?
    public private(set) var isHandlerInstalled: Bool = false

    public init(settings: SettingsStore) {
        self.settings = settings
        if installCarbonHandler() {
            reloadAllHotkeys()
        }
        bindSettings()
    }

    deinit {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    public func shutdown() {
        cancellables.removeAll()
        onActionTriggered = nil
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isHandlerInstalled = false
    }

    private func bindSettings() {
        Publishers.Merge3(
            settings.$toggleHiddenHotkey.dropFirst().map { _ in () },
            settings.$toggleAlwaysHiddenHotkey.dropFirst().map { _ in () },
            settings.$openMainWindowHotkey.dropFirst().map { _ in () }
        )
        .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
        .sink { [weak self] _ in
            self?.reloadAllHotkeys()
        }
        .store(in: &cancellables)
    }

    public func reloadAllHotkeys() {
        guard isHandlerInstalled else { return }
        unregisterAll()
        register(action: .toggleHidden, binding: settings.toggleHiddenHotkey)
        register(action: .toggleAlwaysHidden, binding: settings.toggleAlwaysHiddenHotkey)
        register(action: .openMainWindow, binding: settings.openMainWindowHotkey)
    }

    private func register(action: BarScaleHotkeyAction, binding: HotkeyBinding) {
        guard binding.isEnabled, binding.carbonModifiers != 0 else { return }

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[action] = ref
        }
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    @discardableResult
    private func installCarbonHandler() -> Bool {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr,
                  hotKeyID.signature == HotkeyManager.signature,
                  let action = BarScaleHotkeyAction(rawValue: hotKeyID.id)
            else {
                return OSStatus(eventNotHandledErr)
            }

            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated {
                manager.onActionTriggered?(action)
            }
            return noErr
        }

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
        isHandlerInstalled = (status == noErr && eventHandlerRef != nil)
        return isHandlerInstalled
    }
}
