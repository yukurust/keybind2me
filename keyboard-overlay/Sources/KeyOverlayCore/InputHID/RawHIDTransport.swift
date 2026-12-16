import Foundation

public enum RawHIDError: Error, LocalizedError, Equatable, Sendable {
    case notMonitoring
    case deviceNotOpen
    case busy
    case timeout
    case closed
    case malformedResponse
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .notMonitoring: return "Raw HID 監視が開始されていません"
        case .deviceNotOpen: return "Raw HID デバイスが開かれていません"
        case .busy: return "Raw HID リクエストが処理中です"
        case .timeout: return "Raw HID 応答がタイムアウトしました"
        case .closed: return "Raw HID 接続を閉じました"
        case .malformedResponse: return "Raw HID 応答が不正です"
        case .ioError(let detail): return "Raw HID I/O エラー: \(detail)"
        }
    }
}

/// Aggregate transport diagnostics (counts and OS result codes only).
public struct RawHIDTransportStats: Equatable, Sendable {
    public var startCount = 0
    public var stopCount = 0
    public var successfulOpenCount = 0
    public var lastOpenResult: Int32?
    public var requestCount = 0
    public var incomingReportCount = 0
    public var matchedReportCount = 0
    public var ignoredReportCount = 0
    public var timeoutCount = 0
    public var busyCount = 0

    public init() {}
}

/// Abstraction over the dedicated Raw HID IOHIDManager (Usage Page 0xFF60,
/// Usage 0x61). Kept separate from the standard keyboard input monitor.
@MainActor
public protocol RawHIDTransporting: AnyObject {
    var onDeviceConnected: ((HIDDeviceInfo) -> Void)? { get set }
    var onDeviceDisconnected: (() -> Void)? { get set }
    var onStatusChange: ((String) -> Void)? { get set }
    var isMonitoring: Bool { get }
    var isDeviceOpen: Bool { get }
    var stats: RawHIDTransportStats { get }
    func start()
    /// Closes the IOHIDManager and device handles immediately and fails pending requests.
    func stop()
    /// Sends a 32-byte Vial/VIA report and waits for an input report matching
    /// `expectation`. Reports from other Raw HID clients that do not match are
    /// ignored until the expected reply arrives or the timeout expires.
    func request(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        expectation: VialProtocol.ResponseExpectation,
        completion: @escaping @MainActor (Result<[UInt8], RawHIDError>) -> Void
    )
}

public extension RawHIDTransporting {
    /// Convenience for tests/callers that accept any reply.
    func request(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        completion: @escaping @MainActor (Result<[UInt8], RawHIDError>) -> Void
    ) {
        request(bytes, timeout: timeout, expectation: .any, completion: completion)
    }
}

/// Test/preview transport with scripted responses.
@MainActor
public final class MockRawHIDTransport: RawHIDTransporting {
    public var onDeviceConnected: ((HIDDeviceInfo) -> Void)?
    public var onDeviceDisconnected: (() -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public private(set) var isMonitoring = false
    public private(set) var isDeviceOpen = false
    public private(set) var startCount = 0
    public private(set) var stopCount = 0
    public private(set) var requests: [[UInt8]] = []
    public private(set) var stats = RawHIDTransportStats()
    /// Set to simulate an `IOHIDManagerOpen` failure without connecting.
    public var startFailureStatus: String?
    public var handler: (@MainActor ([UInt8]) -> Result<[UInt8], RawHIDError>)?
    private var pending: (
        id: UUID,
        expectation: VialProtocol.ResponseExpectation,
        completion: @MainActor (Result<[UInt8], RawHIDError>) -> Void
    )?
    private var timeoutTask: Task<Void, Never>?

    public init() {}

    public func start() {
        startCount += 1
        stats.startCount += 1
        if let startFailureStatus {
            isMonitoring = false
            isDeviceOpen = false
            stats.lastOpenResult = -536870203 // kIOReturnExclusiveAccess
            onStatusChange?(startFailureStatus)
            return
        }
        isMonitoring = true
        stats.successfulOpenCount += 1
        stats.lastOpenResult = 0
        onStatusChange?("Raw HID 監視を開始しました")
    }

    public func stop() {
        stopCount += 1
        stats.stopCount += 1
        isMonitoring = false
        isDeviceOpen = false
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending {
            self.pending = nil
            pending.completion(.failure(.closed))
        }
        onDeviceDisconnected?()
    }

    public func simulateConnect(_ device: HIDDeviceInfo = .cornixLP) {
        guard isMonitoring else { return }
        isDeviceOpen = true
        onDeviceConnected?(device)
    }

    public func simulateDisconnect() {
        isDeviceOpen = false
        onDeviceDisconnected?()
    }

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
        guard isDeviceOpen else {
            completion(.failure(.deviceNotOpen))
            return
        }
        guard pending == nil else {
            stats.busyCount += 1
            completion(.failure(.busy))
            return
        }
        stats.requestCount += 1
        let padded = VialProtocol.paddedReport(bytes)
        requests.append(padded)
        let id = UUID()
        pending = (id, expectation, completion)
        let result = handler?(padded)
        if let result {
            switch result {
            case .success(let report):
                deliver(report)
                if pending?.id != id { return }
            case .failure(let error):
                if pending?.id == id {
                    pending = nil
                    timeoutTask?.cancel()
                    timeoutTask = nil
                    completion(.failure(error))
                }
                return
            }
        }
        // If the handler's reply did not match (for example a simulated report
        // from another client), keep waiting until a matching reply or timeout.
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.pending?.id == id else { return }
            self.pending = nil
            self.stats.timeoutCount += 1
            self.timeoutTask = nil
            completion(.failure(.timeout))
        }
    }

    /// Delivers an input report as if it arrived from the device. Reports that
    /// do not match the pending request's expectation are ignored (simulating
    /// another Raw HID client's broadcast reply).
    public func deliver(_ bytes: [UInt8]) {
        stats.incomingReportCount += 1
        guard let pending else { return }
        guard VialProtocol.matchesResponse(bytes, expectation: pending.expectation) else {
            stats.ignoredReportCount += 1
            return
        }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        stats.matchedReportCount += 1
        pending.completion(.success(bytes))
    }

    public func respond(_ bytes: [UInt8]) {
        deliver(bytes)
    }

    public func fail(_ error: RawHIDError) {
        guard let pending else { return }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        pending.completion(.failure(error))
    }
}
