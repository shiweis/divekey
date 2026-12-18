import Carbon.HIToolbox
import Foundation

struct Shortcut {
    let code: UInt32
    let modifiers: UInt32
    let label: String
}

enum ShortcutPreset: String, CaseIterable {
    case automatic, controlOption, controlShift, controlOptionShift, functionKeys

    var title: String {
        guard let pair else { return "Automatic" }
        return "\(pair.hold.label) / \(pair.toggle.label)"
    }

    fileprivate var pair: (hold: Shortcut, toggle: Shortcut)? {
        func make(_ mask: Int, _ prefix: String, _ hold: Int, _ h: String, _ toggle: Int, _ t: String) -> (Shortcut, Shortcut) {
            (Shortcut(code: UInt32(hold), modifiers: UInt32(mask), label: prefix + h),
             Shortcut(code: UInt32(toggle), modifiers: UInt32(mask), label: prefix + t))
        }
        switch self {
        case .automatic: return nil
        case .controlOption: return make(controlKey | optionKey, "⌃⌥", kVK_ANSI_V, "V", kVK_ANSI_D, "D")
        case .controlShift: return make(controlKey | shiftKey, "⌃⇧", kVK_Space, "Space", kVK_ANSI_D, "D")
        case .controlOptionShift: return make(controlKey | optionKey | shiftKey, "⌃⌥⇧", kVK_ANSI_V, "V", kVK_ANSI_D, "D")
        case .functionKeys: return make(controlKey | optionKey, "⌃⌥", kVK_F16, "F16", kVK_F17, "F17")
        }
    }
}

/// A binding reserves a key and returns the closure to release it. Keep the
/// current pair until both new reservations succeed, even in Automatic mode.
struct ShortcutBindings {
    enum Action: Equatable { case hold(Bool), toggle }
    private enum Failure: LocalizedError {
        case held, unavailable

        var errorDescription: String? {
            switch self {
            case .held: return "Release the shortcut keys before changing them."
            case .unavailable: return "No shortcut pair is available. Free a pair in the other app and try again."
            }
        }
    }

    private(set) var preset: ShortcutPreset = .automatic
    private var active: (choice: ShortcutPreset, holdID: UInt32, release: () -> Void)?
    private var down = Set<UInt32>()
    private var nextID: UInt32 = 1
    var isRegistered: Bool { active != nil }
    var holdLabel: String { active?.choice.pair?.hold.label ?? "—" }
    var toggleLabel: String { active?.choice.pair?.toggle.label ?? "—" }

    mutating func select(_ requested: ShortcutPreset, bind: (Shortcut, UInt32) throws -> () -> Void) throws {
        guard down.isEmpty else { throw Failure.held }
        let choices = requested == .automatic ? ShortcutPreset.allCases : [requested]
        for choice in choices {
            guard let pair = choice.pair else { continue }
            if active?.choice == choice { preset = requested; return }

            // A queued Carbon event from an old or partial registration must
            // never control the next pair, even when both use the same keycodes.
            guard nextID < UInt32.max else { throw Failure.unavailable }
            let id = nextID
            nextID += 2
            var undo: [() -> Void] = []
            do {
                undo.append(try bind(pair.hold, id))
                undo.append(try bind(pair.toggle, id + 1))
            } catch {
                undo.forEach { $0() }
                if requested != .automatic { throw error }
                continue
            }
            active?.release()
            active = (choice, id, { undo.forEach { $0() } })
            preset = requested
            return
        }
        throw Failure.unavailable
    }

    mutating func event(id: UInt32, pressed: Bool) -> Action? {
        guard let active, id == active.holdID || id == active.holdID + 1 else { return nil }
        if pressed {
            guard down.insert(id).inserted else { return nil }
        } else {
            guard down.remove(id) != nil else { return nil }
        }
        if id == active.holdID { return .hold(pressed) }
        return pressed ? .toggle : nil
    }

    mutating func clear() -> Bool {
        let held = active.map { down.contains($0.holdID) } ?? false
        active?.release()
        active = nil
        down.removeAll()
        return held
    }
}
