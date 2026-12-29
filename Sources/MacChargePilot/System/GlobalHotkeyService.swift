import Carbon.HIToolbox
import Foundation
import MacChargePilotCore

/// Registers global shortcuts via Carbon `RegisterEventHotKey` (zero Accessibility/Input Monitoring TCC required).
@MainActor
final class GlobalHotkeyService {
    var onTopUpTriggered: (() -> Void)?
    var onLowPowerTriggered: (() -> Void)?

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

    nonisolated private static let signature: OSType = 0x4D435048 // 'MCPH'
    nonisolated private static let topUpID: UInt32 = 1
    nonisolated private static let lowPowerID: UInt32 = 2
    private static weak var activeInstance: GlobalHotkeyService?

    func update(settings: AppSettings) {
        unregisterAll()
        Self.activeInstance = self

        installHandlerIfNeeded()

        if settings.topUpShortcutEnabled && settings.topUpShortcut.isValid {
            register(id: Self.topUpID, hotkey: settings.topUpShortcut)
        }
        if settings.lowPowerShortcutEnabled && settings.lowPowerShortcut.isValid {
            register(id: Self.lowPowerID, hotkey: settings.lowPowerShortcut)
        }
    }

    func unregisterAll() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var handler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == OSStatus(noErr), hotKeyID.signature == GlobalHotkeyService.signature else {
                    return OSStatus(eventNotHandledErr)
                }

                let triggeredID = hotKeyID.id
                Task { @MainActor in
                    guard let service = GlobalHotkeyService.activeInstance else { return }
                    if triggeredID == GlobalHotkeyService.topUpID {
                        service.onTopUpTriggered?()
                    } else if triggeredID == GlobalHotkeyService.lowPowerID {
                        service.onLowPowerTriggered?()
                    }
                }
                return OSStatus(noErr)
            },
            1,
            &eventSpec,
            nil,
            &handler
        )

        if status == OSStatus(noErr) {
            eventHandlerRef = handler
        }
    }

    private func register(id: UInt32, hotkey: GlobalHotkey) {
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var hotKeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == OSStatus(noErr), let hotKeyRef {
            hotKeyRefs[id] = hotKeyRef
        }
    }
}
