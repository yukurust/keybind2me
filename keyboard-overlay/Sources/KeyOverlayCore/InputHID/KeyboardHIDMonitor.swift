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
    /// Privacy-safe, in-memory diagnostics: counts and IOReturn codes only.
    /// Never contains key usages, characters, or input history.
    var diagnosticsText: String { get }
    func start()
    func stop()
}

/// In-memory diagnostics for the keyboard HID monitor. This intentionally records
/// only aggregate counts and OS error codes so it is safe to show in the menu
/// without persisting any keystroke information.
public struct KeyboardMonitorDiagnostics: Equatable, Sendable {
    public enum InputRoute: String, Sendable {
        case none
        case manager
        case perDevice
    }

    public var isRunning: Bool
    public var managerOpenResult: Int32?
    public var inputRoute: InputRoute
    public var accessLabel: String
    public var matchedDeviceCount: Int
    public var accessibleDeviceCount: Int
    public var exclusiveDeviceCount: Int
    public var failedDeviceCount: Int
    public var valueCallbackCount: Int
    public var keyEventCount: Int
    public var accessibleDeviceNames: [String]
    public var unavailableDeviceNames: [String]
    public var lastFailure: String?

    public init(
        isRunning: Bool = false,
        managerOpenResult: Int32? = nil,
        inputRoute: InputRoute = .none,
        accessLabel: String = "未確認",
        matchedDeviceCount: Int = 0,
        accessibleDeviceCount: Int = 0,
        exclusiveDeviceCount: Int = 0,
        failedDeviceCount: Int = 0,
        valueCallbackCount: Int = 0,
        keyEventCount: Int = 0,
        accessibleDeviceNames: [String] = [],
        unavailableDeviceNames: [String] = [],
        lastFailure: String? = nil
    ) {
        self.isRunning = isRunning
        self.managerOpenResult = managerOpenResult
        self.inputRoute = inputRoute
        self.accessLabel = accessLabel
        self.matchedDeviceCount = matchedDeviceCount
        self.accessibleDeviceCount = accessibleDeviceCount
        self.exclusiveDeviceCount = exclusiveDeviceCount
        self.failedDeviceCount = failedDeviceCount
        self.valueCallbackCount = valueCallbackCount
        self.keyEventCount = keyEventCount
        self.accessibleDeviceNames = accessibleDeviceNames
        self.unavailableDeviceNames = unavailableDeviceNames
        self.lastFailure = lastFailure
    }

    public static func describe(_ result: IOReturn) -> String {
        let hex = String(format: "0x%08X", UInt32(bitPattern: result))
        switch result {
        case kIOReturnSuccess:
            return "成功"
        case kIOReturnExclusiveAccess:
            return "\(hex)（他プロセスが排他使用中）"
        case kIOReturnNotPermitted:
            return "\(hex)（権限なし）"
        case kIOReturnNotPrivileged:
            return "\(hex)（権限不足）"
        default:
            return hex
        }
    }

    public var summary: String {
        if !isRunning {
            if let lastFailure, !lastFailure.isEmpty {
                return "入力監視 開始失敗: \(lastFailure)"
            }
            return "入力監視 未開始"
        }
        var parts: [String] = ["入力監視中"]
        parts.append("デバイス \(accessibleDeviceCount)/\(matchedDeviceCount) 台")
        if exclusiveDeviceCount > 0 {
            parts.append("排他 \(exclusiveDeviceCount) 台")
        }
        if failedDeviceCount > 0 {
            parts.append("開始失敗 \(failedDeviceCount) 台")
        }
        if let managerOpenResult {
            parts.append("open \(Self.describe(managerOpenResult))")
        }
        if inputRoute == .perDevice {
            parts.append("経路 個別デバイス")
        } else if inputRoute == .manager {
            parts.append("経路 マネージャ")
        }
        parts.append("値 \(valueCallbackCount) / キー \(keyEventCount)")
        parts.append("入力監視 \(accessLabel)")
        if !accessibleDeviceNames.isEmpty {
            parts.append("監視: \(accessibleDeviceNames.prefix(2).joined(separator: ", "))")
        }
        if !unavailableDeviceNames.isEmpty {
            parts.append("除外: \(unavailableDeviceNames.prefix(2).joined(separator: ", "))")
        }
        if matchedDeviceCount == 0 {
            parts.append("キーボード未検出")
        }
        if let lastFailure, !lastFailure.isEmpty, accessibleDeviceCount == 0 {
            parts.append("詳細: \(lastFailure)")
        }
        if accessibleDeviceCount == 0 && matchedDeviceCount > 0 {
            parts.append("許可後に再起動が必要な場合があります")
        }
        if exclusiveDeviceCount > 0 {
            parts.append("排他は他プロセス（Karabiner 等）が使用中")
        }
        return parts.joined(separator: " / ")
    }
}

/// Dummy monitor for previews/tests when no real HID access is desired.
@MainActor
public final class NoopKeyboardMonitor: KeyboardInputMonitoring {
    public var onEvent: ((KeyboardHIDEvent) -> Void)?
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public var isRunning: Bool = false
    public private(set) var startCount = 0
    public private(set) var stopCount = 0

    public init() {}

    public var diagnosticsText: String {
        isRunning ? "入力監視（モック）" : "入力監視 未開始"
    }

    public func start() {
        startCount += 1
        isRunning = true
    }

    public func stop() {
        stopCount += 1
        isRunning = false
    }
}

/// Real IOHIDManager-based keyboard monitor. This instance is solely for standard
/// keyboard events; Raw HID/Vial uses a completely separate IOHIDManager instance.
///
/// Important macOS behavior: `IOHIDManagerOpen` returns `kIOReturnExclusiveAccess`
/// when ANY matched keyboard was seized by another process (for example
/// Karabiner-Elements seizes the built-in Magic Keyboard and Cornix LP and emits
/// the actual input through its virtual HID keyboard). Closing the manager on that
/// result silences every keyboard, so in that case the manager is kept scheduled
/// and each accessible matched device is opened individually with its own input
/// value callback. The seized physical devices are skipped, and the accessible
/// virtual keyboard continues to work.
@MainActor
public final class IOKitKeyboardMonitor: KeyboardInputMonitoring {
    public var onEvent: ((KeyboardHIDEvent) -> Void)?
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public private(set) var isRunning: Bool = false

    public var diagnosticsText: String { diagnostics.summary }

    private struct OpenedDevice {
        let device: IOHIDDevice
        let info: HIDDeviceInfo
        let individuallyOpened: Bool
    }

    private struct UnavailableDevice {
        let device: IOHIDDevice
        let info: HIDDeviceInfo
        let result: IOReturn
    }

    private static let runLoopMode = CFRunLoopMode.commonModes.rawValue

    private var manager: IOHIDManager?
    private var openedDevices: [OpenedDevice] = []
    private var unavailableDevices: [UnavailableDevice] = []
    private var perDeviceOpenMode = false
    private var managerOpenResult: IOReturn?
    private var diagnostics = KeyboardMonitorDiagnostics()

    public init() {}

    // MARK: - Start / stop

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
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), Self.runLoopMode)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        managerOpenResult = result
        perDeviceOpenMode = result != kIOReturnSuccess
        if perDeviceOpenMode {
            // Manager-level value delivery is not reliable after a partial open
            // (seized devices make Open return kIOReturnExclusiveAccess). Rely on
            // per-device callbacks for the accessible devices instead.
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
        }
        isRunning = true
        diagnostics = KeyboardMonitorDiagnostics(isRunning: true)
        diagnostics.managerOpenResult = result
        diagnostics.inputRoute = perDeviceOpenMode ? .perDevice : .manager
        diagnostics.accessLabel = Self.accessDescription()
        if result != kIOReturnSuccess && result != kIOReturnExclusiveAccess {
            diagnostics.lastFailure = "IOHIDManagerOpen \(KeyboardMonitorDiagnostics.describe(result))"
        }
        refreshDiagnostics()
        onStatusChange?(diagnostics.summary)
    }

    public func stop() {
        guard isRunning || manager != nil else {
            isRunning = false
            return
        }
        if perDeviceOpenMode {
            for opened in openedDevices where opened.individuallyOpened {
                IOHIDDeviceRegisterInputValueCallback(opened.device, nil, nil)
                IOHIDDeviceClose(opened.device, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerRegisterInputValueCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), Self.runLoopMode)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        openedDevices.removeAll()
        unavailableDevices.removeAll()
        perDeviceOpenMode = false
        managerOpenResult = nil
        isRunning = false
        diagnostics = KeyboardMonitorDiagnostics(isRunning: false)
        diagnostics.accessLabel = Self.accessDescription()
        onStatusChange?(diagnostics.summary)
    }

    // MARK: - Callback handling (main run loop)

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        let info = keyoverlayDeviceInfo(from: device)
        guard !openedDevices.contains(where: { $0.device === device }),
              !unavailableDevices.contains(where: { $0.device === device }) else {
            return
        }
        if perDeviceOpenMode {
            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            if result == kIOReturnSuccess {
                let context = Unmanaged.passUnretained(self).toOpaque()
                IOHIDDeviceRegisterInputValueCallback(device, keyoverlayKeyboardDeviceInputValue, context)
                openedDevices.append(OpenedDevice(device: device, info: info, individuallyOpened: true))
                onDeviceConnected?(info)
            } else {
                unavailableDevices.append(UnavailableDevice(device: device, info: info, result: result))
            }
        } else {
            openedDevices.append(OpenedDevice(device: device, info: info, individuallyOpened: false))
            onDeviceConnected?(info)
        }
        refreshDiagnostics()
        onStatusChange?(diagnostics.summary)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        if let index = openedDevices.firstIndex(where: { $0.device === device }) {
            let opened = openedDevices.remove(at: index)
            if opened.individuallyOpened {
                IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            }
        }
        unavailableDevices.removeAll { $0.device === device }
        refreshDiagnostics()
        onStatusChange?(diagnostics.summary)
    }

    fileprivate func handleInputValue(_ value: IOHIDValue) {
        diagnostics.valueCallbackCount += 1
        let element = IOHIDValueGetElement(value)
        let usagePage = IOHIDElementGetUsagePage(element)
        guard usagePage == 0x07 else { return } // Keyboard/Keypad page
        let usage = IOHIDElementGetUsage(element)
        guard usage >= 0x04 else { return }
        let integerValue = IOHIDValueGetIntegerValue(value)
        guard integerValue == 0 || integerValue == 1 else { return }
        diagnostics.keyEventCount += 1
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

    private func refreshDiagnostics() {
        diagnostics.isRunning = isRunning
        diagnostics.managerOpenResult = managerOpenResult
        diagnostics.inputRoute = isRunning ? (perDeviceOpenMode ? .perDevice : .manager) : .none
        diagnostics.accessLabel = Self.accessDescription()
        diagnostics.matchedDeviceCount = openedDevices.count + unavailableDevices.count
        diagnostics.accessibleDeviceCount = openedDevices.count
        diagnostics.exclusiveDeviceCount = unavailableDevices.filter { $0.result == kIOReturnExclusiveAccess }.count
        diagnostics.failedDeviceCount = unavailableDevices.filter { $0.result != kIOReturnExclusiveAccess }.count
        diagnostics.accessibleDeviceNames = openedDevices.map { $0.info.displayName }
        diagnostics.unavailableDeviceNames = unavailableDevices.map {
            "\($0.info.displayName) [\(KeyboardMonitorDiagnostics.describe($0.result))]"
        }
    }

    private static func accessDescription() -> String {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            return "許可済み"
        case kIOHIDAccessTypeDenied:
            return "未許可（拒否）"
        default:
            return "未確認"
        }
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
/// only ever used on the main run loop where IOHIDManager/IOHIDDevice callbacks
/// are scheduled.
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

private func keyoverlayKeyboardDeviceInputValue(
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
