import Carbon
import Combine
import Foundation

public enum BarScaleHotkeyAction: UInt32, CaseIterable, Sendable {
    case toggleHidden = 1
    case toggleAlwaysHidden = 2
    case toggleEditLayout = 3
}

/// 基于 Carbon RegisterEventHotKey 的轻量全局快捷键管理器（零额外系统权限）
@MainActor
public final class HotkeyManager {
    private static let signature: OSType = 0x4253_434C // 'BSCL'

    private let settings: SettingsStore
    private var hotKeyRefs: [BarScaleHotkeyAction: EventHotKeyRef] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private var cancellables: Set<AnyCancellable> = []

    public var onActionTriggered: ((BarScaleHotkeyAction) -> Void)?

    public init(settings: SettingsStore) {
        self.settings = settings
        installCarbonHandler()
        reloadAllHotkeys()
        bindSettings()
    }

    public func shutdown() {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private func bindSettings() {
        Publishers.Merge3(
            settings.$toggleHiddenHotkey.map { _ in () },
            settings.$toggleAlwaysHiddenHotkey.map { _ in () },
            settings.$toggleEditLayoutHotkey.map { _ in () }
        )
        .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
        .sink { [weak self] _ in
            self?.reloadAllHotkeys()
        }
        .store(in: &cancellables)
    }

    public func reloadAllHotkeys() {
        unregisterAll()
        register(action: .toggleHidden, binding: settings.toggleHiddenHotkey)
        register(action: .toggleAlwaysHidden, binding: settings.toggleAlwaysHiddenHotkey)
        register(action: .toggleEditLayout, binding: settings.toggleEditLayoutHotkey)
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

    private func installCarbonHandler() {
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
            Task { @MainActor in
                manager.onActionTriggered?(action)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
    }
}
