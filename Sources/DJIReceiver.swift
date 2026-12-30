import AudioToolbox
import Foundation
import IOKit
import IOKit.hid

/// Listens to the button of a DJI Mic through its USB receiver. Opens only the
/// receiver's volume control interface, and takes it over so a press doesn't
/// change the Mac's volume too. Never opens a keyboard or the receiver's audio.
/// Main thread only.
final class DJIReceiver {
    enum State: Equatable { case off, needsPermission, unplugged, busy, ready }

    var onPress: (() -> Void)?
    /// The receiver left while DiveKey was listening to it.
    var onUnplug: (() -> Void)?
    var onChange: (() -> Void)?
    var onEvent: ((String) -> Void)?

    private(set) var state = State.off {
        didSet {
            guard state != oldValue else { return }
            onEvent?("DJI Mic button · " + summary)
            onChange?()
        }
    }
    private var manager: IOHIDManager?
    private var receivers = Set<IOHIDDevice>()
    private var button = MicButton()

    private var summary: String {
        switch state {
        case .off: return "off"
        case .needsPermission: return "Input Monitoring needed"
        case .unplugged: return "no receiver"
        case .busy: return "receiver in use by another app"
        case .ready: return "receiver ready"
        }
    }

    /// Input Monitoring, which macOS requires for reading any HID button.
    static var allowed: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// Adds DiveKey to the Input Monitoring list. macOS asks once.
    static func requestAccess() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    /// Start listening, or try again after a permission or conflict changed.
    func start() {
        precondition(Thread.isMainThread)
        if state == .ready || state == .unplugged { return }
        close()
        guard Self.allowed else { state = .needsPermission; return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Any consumer control collection, not only the primary one: the phone
        // receiver's interface has telephony and vendor reports beside it.
        IOHIDManagerSetDeviceMatchingMultiple(manager, MicButton.products.sorted().map { product in
            [kIOHIDVendorIDKey: MicButton.vendor, kIOHIDProductIDKey: product,
             kIOHIDDeviceUsagePageKey: MicButton.usagePage, kIOHIDDeviceUsageKey: 1]
        } as CFArray)
        // Media and telephony controls. Only the volume pair is the button; the
        // log names any other, to see whether another button on the mic sends one.
        IOHIDManagerSetInputValueMatchingMultiple(manager, [MicButton.usagePage, kHIDPage_Telephony].map {
            [kIOHIDElementUsagePageKey: $0]
        } as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<DJIReceiver>.fromOpaque(context).takeUnretainedValue().arrived(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<DJIReceiver>.fromOpaque(context).takeUnretainedValue().left(device)
        }, context)
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            Unmanaged<DJIReceiver>.fromOpaque(context).takeUnretainedValue().received(value)
        }, context)
        self.manager = manager
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            onEvent?("DJI Mic button · open failed 0x" + String(UInt32(bitPattern: result), radix: 16))
            close()
            state = result == kIOReturnNotPermitted ? .needsPermission : .busy
            return
        }
        state = receivers.isEmpty ? .unplugged : .ready
    }

    func stop() {
        close()
        state = .off
    }

    private func close() {
        guard let manager else { return }
        self.manager = nil
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        receivers.removeAll()
        button.reset()
    }

    private func arrived(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        receivers.insert(device)
        // Until the manager is open, start() decides.
        if state == .unplugged { state = .ready }
    }

    private func left(_ device: IOHIDDevice) {
        guard manager != nil, receivers.remove(device) != nil, receivers.isEmpty else { return }
        button.reset()
        guard state == .ready else { return }
        state = .unplugged
        onUnplug?()
    }

    private func received(_ value: IOHIDValue) {
        guard manager != nil else { return }
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
        let isDown = IOHIDValueGetIntegerValue(value) != 0
        guard page == UInt32(MicButton.usagePage), MicButton.usages.contains(usage) else {
            if isDown { onEvent?(String(format: "DJI Mic · other control %02X/%02X", page, usage)) }
            return
        }
        let ticks = IOHIDValueGetTimeStamp(value)
        let time = ticks == 0 ? ProcessInfo.processInfo.systemUptime : Double(AudioConvertHostTimeToNanos(ticks)) / 1e9
        switch button.report(usage, down: isDown, at: time) {
        case .press:
            onEvent?("DJI Mic button · " + button.timing)
            onPress?()
        case .held: onEvent?("DJI Mic button · ignored · held · " + button.timing)
        case .burst: onEvent?("DJI Mic button · ignored · too soon · " + button.timing)
        case .none: break
        }
    }

    deinit { close() }
}
