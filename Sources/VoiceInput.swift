import Foundation

/// Pair each live request with its own cleanup, independent of the music fade.
/// Serializing the writes lets a release during selection undo a late switch
/// before a subsequent session takes its snapshot of the default input.
final class VoiceInput {
    private let device: MicrophoneRouting
    private let queue = DispatchQueue(label: "app.divekey.input", qos: .userInitiated)
    // Accessed only on queue. Never save device identifiers to preferences or events.
    private var change: (original: String, selected: String)?

    init(_ device: MicrophoneRouting) { self.device = device }

    func select(_ completion: @escaping (String?) -> Void) {
        queue.async { [self] in
            guard let builtIn = device.builtInInputUID, let original = device.defaultInputUID else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            if original != builtIn {
                change = (original, builtIn)
                guard device.setDefaultInput(builtIn, replacing: original) else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
            }
            DispatchQueue.main.async { completion(builtIn) }
        }
    }

    func isCurrent(_ selected: String) -> Bool { device.defaultInputUID == selected }

    enum Result { case restored, changed, unavailable }
    func release(_ completion: @escaping (Result) -> Void) {
        queue.async { [self] in
            guard let saved = change else { return }
            change = nil
            let result: Result
            if let current = device.defaultInputUID, current != saved.selected {
                result = .changed
            } else {
                result = device.setDefaultInput(saved.original, replacing: saved.selected)
                    ? .restored : .unavailable
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    // Called only on normal termination, after the controller has queued cleanup.
    func finish() { queue.sync {} }
}
