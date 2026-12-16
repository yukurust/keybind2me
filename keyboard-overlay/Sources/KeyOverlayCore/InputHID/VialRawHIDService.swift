import Foundation

/// Coordinates Vial Raw HID polling and keymap download for the Cornix LP.
/// Polling runs only while the overlay is actively displayed; fade-out stops it.
@MainActor
public final class VialRawHIDService {
    public let transport: RawHIDTransporting
    public var rows: Int
    public var cols: Int
    public var pollInterval: TimeInterval

    public private(set) var isMonitoring = false
    public private(set) var isDeviceConnected = false
    public private(set) var isPollingActive = false
    public private(set) var lastMatrix: Set<MatrixPosition> = []
    public private(set) var statusText = "Raw HID 未監視"

    public var onConnectionChange: ((Bool, HIDDeviceInfo?) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public var onKeymapFetched: ((VialKeymap) -> Void)?
    public var onMatrixUpdate: ((Set<MatrixPosition>) -> Void)?

    private var pollTask: Task<Void, Never>?
    private var pollGeneration: UUID?
    private var keymapFetchTask: Task<Void, Never>?
    private var isFetchingKeymap = false
    private var activeDeviceInfo: HIDDeviceInfo?
    private var lastPollError: String?

    public init(
        transport: RawHIDTransporting,
        rows: Int = 8,
        cols: Int = 7,
        pollInterval: TimeInterval = 0.035
    ) {
        self.transport = transport
        self.rows = max(1, rows)
        self.cols = max(1, cols)
        self.pollInterval = max(0.005, pollInterval)
    }

    // MARK: - Monitoring lifecycle

    public func setMonitoringEnabled(_ enabled: Bool) {
        if enabled {
            guard !isMonitoring else { return }
            isMonitoring = true
            installTransportCallbacks()
            let statusBefore = statusText
            transport.start()
            if transport.isMonitoring {
                updateStatus("Raw HID 待機中")
            } else {
                // Keep the transport's detailed IOReturn failure message and let
                // the overlay fall back to F13–F19 / manual layers.
                isMonitoring = false
                if statusText == statusBefore {
                    updateStatus("Raw HID を開始できませんでした（F13〜F19 または手動レイヤーを使用）")
                }
                onConnectionChange?(false, nil)
            }
        } else {
            // Immediately release OS handles and stop all activity.
            isMonitoring = false
            isDeviceConnected = false
            isPollingActive = false
            activeDeviceInfo = nil
            pollTask?.cancel()
            pollTask = nil
            pollGeneration = nil
            keymapFetchTask?.cancel()
            keymapFetchTask = nil
            isFetchingKeymap = false
            lastPollError = nil
            lastMatrix = []
            transport.onDeviceConnected = nil
            transport.onDeviceDisconnected = nil
            transport.onStatusChange = nil
            transport.stop()
            onMatrixUpdate?([])
            onConnectionChange?(false, nil)
            updateStatus("Raw HID 監視OFF（手動レイヤーモード）")
        }
    }

    /// Called when overlay visibility changes. Fade-out/hidden must pass false so
    /// polling stops and BLE battery usage is minimized.
    public func setPollingActive(_ active: Bool) {
        isPollingActive = active
        if active {
            startPollingIfNeeded()
        } else {
            stopPolling()
        }
    }

    private func installTransportCallbacks() {
        transport.onDeviceConnected = { [weak self] info in
            self?.handleDeviceConnected(info)
        }
        transport.onDeviceDisconnected = { [weak self] in
            self?.handleDeviceDisconnected()
        }
        transport.onStatusChange = { [weak self] text in
            self?.updateStatus(text)
        }
    }

    private func handleDeviceConnected(_ info: HIDDeviceInfo) {
        guard isMonitoring else { return }
        isDeviceConnected = true
        activeDeviceInfo = info
        lastPollError = nil
        onConnectionChange?(true, info)
        updateStatus("Raw HID 接続済み: \(info.displayName)")
        fetchKeymap()
    }

    private func handleDeviceDisconnected() {
        guard isMonitoring else { return }
        isDeviceConnected = false
        activeDeviceInfo = nil
        isFetchingKeymap = false
        keymapFetchTask?.cancel()
        keymapFetchTask = nil
        stopPollingTaskOnly()
        if !lastMatrix.isEmpty {
            lastMatrix = []
            onMatrixUpdate?([])
        }
        onConnectionChange?(false, nil)
        updateStatus("Raw HID 未接続（待機中）")
    }

    // MARK: - Polling

    private func startPollingIfNeeded() {
        guard isPollingActive, isMonitoring, isDeviceConnected, pollTask == nil else { return }
        let generation = UUID()
        pollGeneration = generation
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPollingActive, self.isMonitoring, self.isDeviceConnected else { break }
                if !self.isFetchingKeymap {
                    do {
                        let report = try await self.performRequest(VialProtocol.matrixPollRequest(), timeout: 0.35)
                        guard self.isPollingActive, self.isMonitoring, self.isDeviceConnected else { break }
                        let pressed = VialProtocol.decodeMatrixState(report: report, rows: self.rows, cols: self.cols)
                        if pressed != self.lastMatrix {
                            self.lastMatrix = pressed
                            self.onMatrixUpdate?(pressed)
                        }
                        self.lastPollError = nil
                    } catch {
                        // Keep polling on transient errors, but avoid a tight loop.
                        if let rawError = error as? RawHIDError,
                           rawError == .deviceNotOpen || rawError == .notMonitoring || rawError == .closed {
                            break
                        }
                        self.lastPollError = String(describing: error)
                    }
                }
                let nanoseconds = UInt64(max(0.005, self.pollInterval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
            guard let self else { return }
            if self.pollGeneration == generation {
                self.pollTask = nil
                self.pollGeneration = nil
            }
        }
    }

    private func stopPolling() {
        stopPollingTaskOnly()
    }

    private func stopPollingTaskOnly() {
        pollTask?.cancel()
        pollTask = nil
        pollGeneration = nil
    }

    // MARK: - Keymap fetch

    private func fetchKeymap() {
        keymapFetchTask?.cancel()
        keymapFetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isFetchingKeymap = true
            defer {
                self.isFetchingKeymap = false
                self.startPollingIfNeeded()
            }
            do {
                let layerReport = try await self.performRequest(VialProtocol.getLayerCountRequest(), timeout: 0.8)
                guard let layers = VialProtocol.decodeLayerCount(report: layerReport),
                      layers > 0, layers <= 32 else {
                    throw RawHIDError.malformedResponse
                }
                let rows = self.rows
                let cols = self.cols
                let totalBytes = layers * rows * cols * 2
                var buffer: [UInt8] = []
                buffer.reserveCapacity(totalBytes)
                var offset = 0
                while offset < totalBytes {
                    try Task.checkCancellation()
                    let chunk = min(VialProtocol.bufferFetchChunk, totalBytes - offset)
                    let response = try await self.performRequest(
                        VialProtocol.keymapGetBufferRequest(offset: offset, size: chunk),
                        timeout: 1.0
                    )
                    guard let data = VialProtocol.decodeKeymapChunk(report: response, requestedSize: chunk),
                          !data.isEmpty else {
                        throw RawHIDError.malformedResponse
                    }
                    buffer.append(contentsOf: data)
                    offset += data.count
                }
                guard let matrices = VialProtocol.decodeKeymap(
                    layers: layers,
                    rows: rows,
                    cols: cols,
                    data: buffer
                ) else {
                    throw RawHIDError.malformedResponse
                }
                guard !Task.isCancelled, self.isDeviceConnected, self.isMonitoring else { return }
                let keymap = try VialKeymap(
                    layers: matrices,
                    sourceDescription: "Raw HID（Vial 実機から取得）"
                )
                self.onKeymapFetched?(keymap)
                self.updateStatus("Raw HID 接続済み（Vial キーマップ取得済み）")
            } catch {
                if !Task.isCancelled {
                    self.updateStatus("Raw HID 接続済み（キーマップ取得失敗: \(self.shortError(error))）")
                }
            }
        }
    }

    // MARK: - Request bridge

    private func performRequest(_ bytes: [UInt8], timeout: TimeInterval) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            transport.request(bytes, timeout: timeout) { result in
                switch result {
                case .success(let report):
                    continuation.resume(returning: report)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func updateStatus(_ text: String) {
        statusText = text
        onStatusChange?(text)
    }

    private func shortError(_ error: Error) -> String {
        if let raw = error as? RawHIDError, let description = raw.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
