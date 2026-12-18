import Carbon.HIToolbox
import Foundation

/// Owned by the app delegate on the main thread. No event tap or polling.
final class Keys {
    var onHold: ((Bool) -> Void)?
    var onToggle: (() -> Void)?

    private static let signature: OSType = 0x44764B79 // DvKy
    private var handler: EventHandlerRef?
    private var bindings = ShortcutBindings()
    var preset: ShortcutPreset { bindings.preset }
    var isRegistered: Bool { bindings.isRegistered }
    var holdLabel: String { bindings.holdLabel }
    var toggleLabel: String { bindings.toggleLabel }

    private struct Failure: LocalizedError {
        let shortcut: String
        let status: OSStatus
        var errorDescription: String? {
            if status == eventHotKeyExistsErr {
                return "\(shortcut) is already in use. Free it in the other app and try again."
            }
            return "Couldn’t enable \(shortcut) (macOS error \(status)). Check for a conflicting shortcut."
        }
    }

    func register() throws {
        if !isRegistered { try select(.automatic) }
    }

    func select(_ preset: ShortcutPreset) throws {
        precondition(Thread.isMainThread)
        if handler == nil { try installHandler() }
        do {
            try bindings.select(preset) { shortcut, number in
                let id = EventHotKeyID(signature: Self.signature, id: number)
                var ref: EventHotKeyRef?
                let status = RegisterEventHotKey(shortcut.code, shortcut.modifiers, id,
                    GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref)
                guard status == noErr, let ref else {
                    throw Failure(shortcut: shortcut.label, status: status)
                }
                return { UnregisterEventHotKey(ref) }
            }
        } catch {
            if !isRegistered { unregister() }
            throw error
        }
    }

    private func installHandler() throws {
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<Keys>.fromOpaque(context).takeUnretainedValue()
            return keys.handle(event)
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else {
            throw Failure(shortcut: "global shortcuts", status: status)
        }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var key = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                EventParamType(typeEventHotKeyID), nil,
                                MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
              key.signature == Self.signature else { return OSStatus(eventNotHandledErr) }
        switch bindings.event(id: key.id, pressed: GetEventKind(event) == UInt32(kEventHotKeyPressed)) {
        case .hold(let pressed): onHold?(pressed)
        case .toggle: onToggle?()
        case nil: break
        }
        return noErr
    }

    func unregister() {
        precondition(Thread.isMainThread)
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        if bindings.clear() { onHold?(false) }
    }

    deinit { unregister() }
}
