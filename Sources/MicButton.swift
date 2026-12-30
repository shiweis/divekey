import Foundation

/// The button on a DJI Mic transmitter. Its USB receiver reports a press as
/// Volume Up or Volume Down on the receiver's own HID interface, so the
/// keyboard's volume keys never look like it.
struct MicButton {
    static let vendor = 0x2CA3
    /// DJI's vendor number also covers its drones and cameras. These products
    /// are its microphone receivers. The standard receiver and the small Mobile
    /// Receiver for phones are both 4011.
    static let products: Set<Int> = [0x4011, 0x4015, 0x4115]
    static let usagePage = 0x0C
    static let volumeUp: UInt32 = 0xE9
    static let volumeDown: UInt32 = 0xEA
    static let usages: Set<UInt32> = [volumeUp, volumeDown]

    /// Holding the button for two seconds starts pairing, so a long press
    /// isn't a command.
    static let longestPress = 0.8
    /// Two quick presses switch the transmitter between its receiver and
    /// Bluetooth. A burst counts as one press.
    static let burst = 0.5

    enum Event: Equatable { case none, press, held, burst }

    private var down = Set<UInt32>()
    private var began: Double?
    private var last = -Double.infinity
    /// The last press for the event log, which is how to see what a double or
    /// a long press really sends: how long it was down, and the time since the
    /// one before.
    private(set) var timing = ""

    /// One HID report. A press counts when the button comes back up.
    mutating func report(_ usage: UInt32, down isDown: Bool, at time: Double) -> Event {
        guard Self.usages.contains(usage) else { return .none }
        if isDown {
            if down.isEmpty { began = time }
            down.insert(usage)
            return .none
        }
        guard down.remove(usage) != nil, down.isEmpty, let start = began else { return .none }
        began = nil
        let sinceLast = start - last
        last = time
        timing = String(format: "down %.2f s", time - start)
            + (sinceLast < 10 ? String(format: ", %.2f s after the last", sinceLast) : "")
        guard time - start <= Self.longestPress else { return .held }
        return sinceLast < Self.burst ? .burst : .press
    }

    /// Forget a press whose release can't arrive any more.
    mutating func reset() {
        down.removeAll()
        began = nil
    }

    /// Whether a USB sound input is a DJI receiver. macOS puts the USB numbers
    /// at the end of the model, as in "Wireless Mic Rx:2CA3:4011". The names
    /// cover a model in another form.
    static func isReceiver(name: String, model: String) -> Bool {
        let parts = model.uppercased().split(separator: ":")
        if parts.count >= 2, let maker = Int(parts[parts.count - 2], radix: 16),
           let product = Int(parts[parts.count - 1], radix: 16) {
            return maker == vendor && products.contains(product)
        }
        let label = name.lowercased()
        return label == "wireless mic rx" || label == "wireless microphone rx" || label.hasPrefix("dji mic")
    }
}
