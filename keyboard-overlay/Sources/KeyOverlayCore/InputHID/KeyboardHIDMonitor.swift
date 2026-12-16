import Foundation
import IOKit
import IOKit.hid

/// Standard keyboard input monitoring abstraction (Usage Page 0x01 / Usage 0x06).
@MainActor
public protocol KeyboardInputMonitoring: AnyObject {
    var onEvent: ((KeyboardHIDEvent) -> Void)? { get set }
    var onDeviceConnected: ((HIDDeviceInfo) -> Void)? { get set }
    var onStatusChange: ((String) -> Void)? { get set }
    var isRunning: Bool { get }
    func start()
    func stop()
}

/// Dummy monitor for previews/tests when no real HID access is desired.
@MainActor
public final class NoopKeyboardMonitor: KeyboardInputMonitoring {
    public var onEvent: ((KeyboardHIDEvent) -> Void)?
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public var isRunning: Bool = false

    public init() {}
    public func start() { isRunning = true }
    public func stop() { isRunning = false }
}

/// Real IOHIDManager-based keyboard monitor. This instance is solely for standard
/// keyboard events; Raw HID/Vial uses a completely separate IOHIDManager instance.
@MainActor
public final class IOKitKeyboardMonitor: KeyboardInputMonitoring {
    public var onEvent: ((KeyboardHIDEvent) -> Void)?
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public private(set) var isRunning: Bool = false

    private var manager: IOHIDManager?

    public init() {}

    public func start() {
        guard !isRunning else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: 0x01, // Generic Desktop
            kIOHIDDeviceUsageKey as String: 0x06      // Keyboard
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, keyoverlayKeyboardDeviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, keyoverlayKeyboardDeviceRemoved, context)
        IOHIDManagerRegisterInputValueCallback(manager, keyoverlayKeyboardInputValue, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
            isRunning = false
            onStatusChange?("入力監視を開始できませんでした (IOReturn \(result))。入力監視の許可を確認してください。")
            return
        }
        isRunning = true
        onStatusChange?("入力監視を開始しました")
    }

    public func stop() {
        guard let manager else {
            isRunning = false
            return
        }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        isRunning = false
    }

    // MARK: - Callback handling (main run loop)

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        let info = keyoverlayDeviceInfo(from: device)
        onDeviceConnected?(info)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        // Device removal requires no persistent state in this monitor; the next
        // matching device will be reported through handleDeviceMatched.
    }

    fileprivate func handleInputValue(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        guard usagePage == 0x07 else { return } // Keyboard/Keypad page
        let usage = IOHIDElementGetUsage(element)
        guard usage >= 0x04 else { return }
        let integerValue = IOHIDValueGetIntegerValue(value)
        guard integerValue == 0 || integerValue == 1 else { return }
        let device = IOHIDElementGetDevice(element)
        let info = keyoverlayDeviceInfo(from: device)
        let event = KeyboardHIDEvent(
            device: info,
            usagePage: usagePage,
            usage: usage,
            value: Int(integerValue),
            isDown: integerValue == 1,
            isRepeat: false,
            timestamp: Date().timeIntervalSince1970
        )
        onEvent?(event)
    }
}

/// Reads a stable, Sendable snapshot of an IOHIDDevice's identifying properties.
private func keyoverlayDeviceInfo(from device: IOHIDDevice) -> HIDDeviceInfo {
    func intProperty(_ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }
    func stringProperty(_ key: String) -> String? {
        IOHIDDeviceGetProperty(device, key as CFString) as? String
    }
    let vendorID = intProperty(kIOHIDVendorIDKey) ?? 0
    let productID = intProperty(kIOHIDProductIDKey) ?? 0
    let product = stringProperty(kIOHIDProductKey) ?? "Keyboard"
    let manufacturer = stringProperty(kIOHIDManufacturerKey)
    let transport = stringProperty(kIOHIDTransportKey)
    let locationID = intProperty(kIOHIDLocationIDKey)
    let lowerProduct = product.lowercased()
    let lowerTransport = (transport ?? "").lowercased()
    let isBuiltIn = lowerTransport == "spi"
        || lowerProduct.contains("internal keyboard")
        || lowerProduct.contains("apple internal")
    return HIDDeviceInfo(
        vendorID: vendorID,
        productID: productID,
        productName: product,
        manufacturer: manufacturer,
        transport: transport,
        isBuiltIn: isBuiltIn,
        locationID: locationID
    )
}

// MARK: - C callbacks

/// Carries a non-Sendable CF handle across the callback boundary. The handle is
/// only ever used on the main run loop where IOHIDManager callbacks are scheduled.
private struct UncheckedSendableHandle<T>: @unchecked Sendable {
    let value: T
}

private func keyoverlayKeyboardDeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice?
) {
    guard let context, let device else { return }
    let monitor = Unmanaged<IOKitKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
    let box = UncheckedSendableHandle(value: device)
    // IOHIDManager is scheduled on the main run loop.
    MainActor.assumeIsolated {
        monitor.handleDeviceMatched(box.value)
    }
}

private func keyoverlayKeyboardDeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice?
) {
    guard let context, let device else { return }
    let monitor = Unmanaged<IOKitKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
    let box = UncheckedSendableHandle(value: device)
    MainActor.assumeIsolated {
        monitor.handleDeviceRemoved(box.value)
    }
}

private func keyoverlayKeyboardInputValue(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    value: IOHIDValue?
) {
    guard let context, let value else { return }
    let monitor = Unmanaged<IOKitKeyboardMonitor>.fromOpaque(context).takeUnretainedValue()
    let box = UncheckedSendableHandle(value: value)
    MainActor.assumeIsolated {
        monitor.handleInputValue(box.value)
    }
}
