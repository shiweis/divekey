import AppKit
import CoreAudio

/// The app in front, and what DiveKey does with a dictation app: read and
/// press its shortcut, see whether it is recording, and read its message box
/// to send what was dictated.
enum ActiveApp {
    struct Front: Equatable {
        let pid: pid_t
        let bundle: String?
    }

    static var front: Front? {
        NSWorkspace.shared.frontmostApplication.map { Front(pid: $0.processIdentifier, bundle: $0.bundleIdentifier) }
    }

    static func isRunning(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated } ?? false
    }

    /// The dictation shortcut the app's settings name. Read at each squeeze,
    /// so a shortcut changed in the app applies to the next one.
    static func savedShortcut(_ app: DictationApp) -> SavedShortcut {
        let path = app.settingsPath(home: NSHomeDirectory(), environment: ProcessInfo.processInfo.environment)
        return app.savedShortcut(from: FileManager.default.contents(atPath: path))
    }

    /// One press and release of a key, such as the app's dictation shortcut,
    /// delivered to that process only, so it can't reach a different app
    /// that came to the front. The private event source keeps keys the
    /// person is holding out of it. Posting keys needs the Accessibility
    /// permission.
    static func press(_ chord: KeyChord, pid: pid_t) -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: chord.key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: chord.key, keyDown: false) else { return false }
        var flags = CGEventFlags()
        if chord.modifiers.contains(.command) { flags.insert(.maskCommand) }
        if chord.modifiers.contains(.shift) { flags.insert(.maskShift) }
        if chord.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if chord.modifiers.contains(.control) { flags.insert(.maskControl) }
        down.flags = flags
        up.flags = flags
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }

    /// Apps whose accessibility DiveKey turned on to read the message box.
    /// Used on the worker queue only.
    private static var opened = Set<pid_t>()
    private static let manualAccessibility = "AXManualAccessibility" as CFString

    /// The text box with the keyboard focus in the app, or nil when there is
    /// none DiveKey can read. Claude and ChatGPT are Electron apps, which
    /// describe their windows only to assistive apps that ask, so the first
    /// read asks the way Electron documents and later reads find the box.
    static func messageBox(_ pid: pid_t) -> MessageBox? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        if !opened.contains(pid) {
            var on: CFTypeRef?
            let read = AXUIElementCopyAttributeValue(app, manualAccessibility, &on)
            if !(read == .success && (on as? Bool) == true),
               AXUIElementSetAttributeValue(app, manualAccessibility, kCFBooleanTrue) == .success {
                opened.insert(pid)
            }
        }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.35)
        var role: CFTypeRef?
        var text: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String, role == kAXTextAreaRole || role == kAXTextFieldRole,
              AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &text) == .success,
              let text = text as? String else { return nil }
        return MessageBox(id: Int(bitPattern: CFHash(element)), text: text)
    }

    /// Turn the app's accessibility back off if DiveKey turned it on, unless
    /// VoiceOver is using it.
    static func releaseMessageBox(_ pid: pid_t) {
        guard opened.remove(pid) != nil, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        AXUIElementSetAttributeValue(app, manualAccessibility, kCFBooleanFalse)
    }

    /// Whether the app or one of its helpers is using a microphone. Reads
    /// Core Audio activity flags only. No audio tap or microphone access.
    static func recording(_ app: DictationApp) -> Bool? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.size)
        if !ids.isEmpty {
            guard AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, &ids) == noErr else { return nil }
        }
        var clients = [(bundle: String, input: Bool?)]()
        for client in ids.prefix(Int(bytes) / MemoryLayout<AudioObjectID>.size) where client != kAudioObjectUnknown {
            var name: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout.size(ofValue: name))
            address.mSelector = kAudioProcessPropertyBundleID
            guard AudioObjectGetPropertyData(client, &address, 0, nil, &length, &name) == noErr,
                  let raw = name else { continue }
            let bundle = raw.takeRetainedValue() as String
            guard app.owns(bundle) else { continue }
            var active: UInt32 = 0
            length = UInt32(MemoryLayout<UInt32>.size)
            address.mSelector = kAudioProcessPropertyIsRunningInput
            let read = AudioObjectGetPropertyData(client, &address, 0, nil, &length, &active) == noErr
            clients.append((bundle, read ? active != 0 : nil))
        }
        return app.recording(clients)
    }
}
