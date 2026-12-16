import Foundation
import IOKit
import IOKit.hid

/// Real Raw HID transport. Creates its own IOHIDManager matching Usage Page 0xFF60
/// and Usage 0x61, completely separate from `IOKitKeyboardMonitor`.
@MainActor
public final class IOKitRawHIDTransport: RawHIDTransporting {
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onDeviceDisconnected: (() -> Void)?
    public var onStatusChange: ((String) -> Void)?

    public private(set) var isMonitoring: Bool = false
    public private(set) var isDeviceOpen: Bool = false
    public private(set) var stats = RawHIDTransportStats()

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var deviceInfo: HIDDeviceInfo?
    private var pending: PendingRequest?
    private var timeoutTask: Task<Void, Never>?

    private struct PendingRequest {
        let id: UUID
        let expectation: VialProtocol.ResponseExpectation
        let completion: @MainActor (Result<[UInt8], RawHIDError>) -> Void
    }

    public init() {}

    // MARK: - Start / Stop

    public func start() {
        guard !isMonitoring else { return }
        stats.startCount += 1
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: 0xFF60,
            kIOHIDDeviceUsageKey as String: 0x61
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, keyoverlayRawDeviceMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, keyoverlayRawDeviceRemoved, context)
        IOHIDManagerRegisterInputReportCallback(manager, keyoverlayRawInputReport, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        stats.lastOpenResult = Int32(result)
        if result != kIOReturnSuccess {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            self.manager = nil
            isMonitoring = false
            let detail = KeyboardMonitorDiagnostics.describe(result)
            let holders = CornixHIDAccessDiagnostics.seizedRawHIDClientDescriptions()
            let holderText = holders.isEmpty ? "" : " / 排他クライアント: \(holders.joined(separator: ", "))"
            onStatusChange?("Raw HID を開けませんでした (\(detail)\(holderText))。Headmouse 等が Raw HID を排他使用中の場合は、Cornix BLE キーボードのレポート数から入力元を自動判定します。")
            return
        }
        isMonitoring = true
        stats.successfulOpenCount += 1
        onStatusChange?("Raw HID 監視を開始しました (0xFF60/0x61)")
    }

    public func stop() {
        stats.stopCount += 1
        failPending(with: .closed)
        timeoutTask?.cancel()
        timeoutTask = nil
        let wasConnected = isDeviceOpen
        // Release the device handle explicitly before closing the manager.
        if let device {
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        device = nil
        deviceInfo = nil
        isDeviceOpen = false
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        isMonitoring = false
        if wasConnected {
            onDeviceDisconnected?()
        }
    }

    // MARK: - Requests

    public func request(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        expectation: VialProtocol.ResponseExpectation,
        completion: @escaping @MainActor (Result<[UInt8], RawHIDError>) -> Void
    ) {
        guard isMonitoring else {
            completion(.failure(.notMonitoring))
            return
        }
        guard let device, isDeviceOpen else {
            completion(.failure(.deviceNotOpen))
            return
        }
        guard pending == nil else {
            stats.busyCount += 1
            completion(.failure(.busy))
            return
        }
        stats.requestCount += 1
        let report = VialProtocol.paddedReport(bytes)
        let id = UUID()
        pending = PendingRequest(id: id, expectation: expectation, completion: completion)
        let result: IOReturn = report.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return kIOReturnBadArgument }
            return IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeOutput,
                CFIndex(0),
                base,
                CFIndex(report.count)
            )
        }
        if result != kIOReturnSuccess {
            pending = nil
            completion(.failure(.ioError("IOHIDDeviceSetReport IOReturn \(result)")))
            return
        }
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.pending?.id == id else { return }
            self.pending = nil
            self.timeoutTask = nil
            self.stats.timeoutCount += 1
            completion(.failure(.timeout))
        }
    }

    private func failPending(with error: RawHIDError) {
        guard let pending else { return }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        pending.completion(.failure(error))
    }

    // MARK: - Callback handling (main run loop)

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        guard self.device == nil else { return }
        self.device = device
        isDeviceOpen = true
        let info = keyoverlayRawDeviceInfo(from: device)
        deviceInfo = info
        onDeviceConnected?(info)
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        guard self.device != nil, self.device === device else {
            // Removal callbacks may arrive for a device that was never selected.
            if self.device == nil { return }
            return
        }
        failPending(with: .closed)
        timeoutTask?.cancel()
        timeoutTask = nil
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        self.device = nil
        deviceInfo = nil
        isDeviceOpen = false
        onDeviceDisconnected?()
    }

    fileprivate func handleInputReport(report: UnsafePointer<UInt8>, length: Int) {
        stats.incomingReportCount += 1
        guard let pending else { return }
        var bytes = Array(UnsafeBufferPointer(start: report, count: length))
        if bytes.count == VialProtocol.reportLength + 1, bytes.first == 0 {
            bytes.removeFirst()
        }
        if bytes.count > VialProtocol.reportLength {
            bytes = Array(bytes.suffix(VialProtocol.reportLength))
        }
        if bytes.count < VialProtocol.reportLength {
            bytes.append(contentsOf: [UInt8](repeating: 0, count: VialProtocol.reportLength - bytes.count))
        }
        guard VialProtocol.matchesResponse(bytes, expectation: pending.expectation) else {
            // Another Raw HID client (for example Headmouse) can have its
            // command reply broadcast while our request is pending. Ignore
            // unrelated reports and keep waiting for our own reply/timeout.
            stats.ignoredReportCount += 1
            return
        }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        stats.matchedReportCount += 1
        pending.completion(.success(bytes))
    }
}

private func keyoverlayRawDeviceInfo(from device: IOHIDDevice) -> HIDDeviceInfo {
    func intProperty(_ key: String) -> Int? {
        (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue
    }
    func stringProperty(_ key: String) -> String? {
        IOHIDDeviceGetProperty(device, key as CFString) as? String
    }
    let vendorID = intProperty(kIOHIDVendorIDKey) ?? 0
    let productID = intProperty(kIOHIDProductIDKey) ?? 0
    let product = stringProperty(kIOHIDProductKey) ?? "Cornix LP"
    return HIDDeviceInfo(
        vendorID: vendorID,
        productID: productID,
        productName: product,
        manufacturer: stringProperty(kIOHIDManufacturerKey),
        transport: stringProperty(kIOHIDTransportKey),
        isBuiltIn: false,
        locationID: intProperty(kIOHIDLocationIDKey)
    )
}

private struct UncheckedSendableRawHandle<T>: @unchecked Sendable {
    let value: T
}

private func keyoverlayRawDeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice?
) {
    guard let context, let device else { return }
    let transport = Unmanaged<IOKitRawHIDTransport>.fromOpaque(context).takeUnretainedValue()
    let box = UncheckedSendableRawHandle(value: device)
    MainActor.assumeIsolated {
        transport.handleDeviceMatched(box.value)
    }
}

private func keyoverlayRawDeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice?
) {
    guard let context, let device else { return }
    let transport = Unmanaged<IOKitRawHIDTransport>.fromOpaque(context).takeUnretainedValue()
    let box = UncheckedSendableRawHandle(value: device)
    MainActor.assumeIsolated {
        transport.handleDeviceRemoved(box.value)
    }
}

private func keyoverlayRawInputReport(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex
) {
    guard let context, reportLength > 0 else { return }
    let transport = Unmanaged<IOKitRawHIDTransport>.fromOpaque(context).takeUnretainedValue()
    let length = Int(reportLength)
    let copied = Array(UnsafeBufferPointer(start: report, count: length))
    MainActor.assumeIsolated {
        copied.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                transport.handleInputReport(report: base, length: buffer.count)
            }
        }
    }
}
