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

/// Abstraction over the dedicated Raw HID IOHIDManager (Usage Page 0xFF60,
/// Usage 0x61). Kept separate from the standard keyboard input monitor.
@MainActor
public protocol RawHIDTransporting: AnyObject {
    var onDeviceConnected: ((HIDDeviceInfo) -> Void)? { get set }
    var onDeviceDisconnected: (() -> Void)? { get set }
    var onStatusChange: ((String) -> Void)? { get set }
    var isMonitoring: Bool { get }
    var isDeviceOpen: Bool { get }
    func start()
    /// Closes the IOHIDManager and device handles immediately and fails pending requests.
    func stop()
    /// Sends a 32-byte Vial/VIA report and waits for the next 32-byte input report.
    func request(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        completion: @escaping @MainActor (Result<[UInt8], RawHIDError>) -> Void
    )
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
    /// Set to simulate an `IOHIDManagerOpen` failure without connecting.
    public var startFailureStatus: String?
    public var handler: (@MainActor ([UInt8]) -> Result<[UInt8], RawHIDError>)?
    private var pending: (id: UUID, completion: @MainActor (Result<[UInt8], RawHIDError>) -> Void)?
    private var timeoutTask: Task<Void, Never>?

    public init() {}

    public func start() {
        startCount += 1
        if let startFailureStatus {
            isMonitoring = false
            isDeviceOpen = false
            onStatusChange?(startFailureStatus)
            return
        }
        isMonitoring = true
        onStatusChange?("Raw HID 監視を開始しました")
    }

    public func stop() {
        stopCount += 1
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
            completion(.failure(.busy))
            return
        }
        let padded = VialProtocol.paddedReport(bytes)
        requests.append(padded)
        let id = UUID()
        pending = (id, completion)
        let result = handler?(padded)
        if let result {
            pending = nil
            completion(result)
            return
        }
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.pending?.id == id else { return }
            self.pending = nil
            completion(.failure(.timeout))
        }
    }

    public func respond(_ bytes: [UInt8]) {
        guard let pending else { return }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        pending.completion(.success(bytes))
    }

    public func fail(_ error: RawHIDError) {
        guard let pending else { return }
        self.pending = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        pending.completion(.failure(error))
    }
}
