import Foundation

/// Vial unlock state observed through Raw HID (`fe 05`). KeyOverlay never starts
/// the unlock flow itself; it only observes and resumes when the device unlocks.
public enum VialLockState: Equatable, Sendable {
    case unknown
    case unlocked
    case locked(VialProtocol.UnlockStatus)

    public var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }

    public var isUnlocked: Bool {
        if case .unlocked = self { return true }
        return false
    }

    public var isLocked: Bool {
        if case .locked = self { return true }
        return false
    }
}

/// Coordinates Vial Raw HID polling and keymap download for the Cornix LP.
///
/// The Raw HID interface is shared non-exclusively with Headmouse. Requests are
/// matched against the expected reply header/value id/length so other clients'
/// broadcast replies are ignored. Opening the interface is retried with backoff,
/// and Vial's lock state is observed so keymap/matrix access resumes after the
/// user unlocks the device (Headmouse prompts the A + S combo).
///
/// Polling runs only while the overlay is actively displayed; fade-out stops it.
@MainActor
public final class VialRawHIDService {
    public let transport: RawHIDTransporting
    public var rows: Int
    public var cols: Int
    public var pollInterval: TimeInterval
    public let unlockCheckInterval: TimeInterval
    public let initialOpenRetryDelay: TimeInterval
    public let maxOpenRetryDelay: TimeInterval
    public let initialKeymapRetryDelay: TimeInterval
    public let maxKeymapRetryDelay: TimeInterval
    private let manualRetryMinInterval: TimeInterval

    public private(set) var isMonitoring = false
    public private(set) var isDeviceConnected = false
    public private(set) var isPollingActive = false
    public private(set) var lastMatrix: Set<MatrixPosition> = []
    public private(set) var statusText = "Raw HID 未監視"

    // MARK: - Diagnostics

    public private(set) var vialLockState: VialLockState = .unknown
    public private(set) var openAttemptCount = 0
    public private(set) var openSuccessCount = 0
    public private(set) var isRetryingOpen = false
    public private(set) var nextOpenRetryDelay: TimeInterval = 0
    public private(set) var lastUnlockCheckAt: Date?
    public private(set) var unlockCheckCount = 0
    public private(set) var lastUnlockCheckError: String?
    public private(set) var keymapFetchAttemptCount = 0
    public private(set) var keymapFetchSuccessCount = 0
    public private(set) var lastKeymapFetchAt: Date?
    public private(set) var lastKeymapFetchError: String?
    public private(set) var keymapLayerCount = 0
    public private(set) var matrixPollCount = 0
    public private(set) var matrixUpdateCount = 0
    public private(set) var lastMatrixPollAt: Date?
    public private(set) var lastMatrixUpdateAt: Date?
    public private(set) var lastPollError: String?

    public var onConnectionChange: ((Bool, HIDDeviceInfo?) -> Void)?
    public var onStatusChange: ((String) -> Void)?
    public var onKeymapFetched: ((VialKeymap) -> Void)?
    public var onMatrixUpdate: ((Set<MatrixPosition>) -> Void)?
    public var onDiagnosticsChange: ((String) -> Void)?

    private var isEnabled = false
    private var pollTask: Task<Void, Never>?
    private var pollGeneration: UUID?
    private var unlockMonitorTask: Task<Void, Never>?
    private var keymapFetchTask: Task<Void, Never>?
    private var keymapFetchGeneration: UUID?
    private var isFetchingKeymap = false
    private var activeDeviceInfo: HIDDeviceInfo?
    private var connectionGeneration: UUID?
    private var openRetryTask: Task<Void, Never>?
    private var openRetryAttempt = 0
    private var keymapRetryTask: Task<Void, Never>?
    private var keymapRetryAttempt = 0
    private var hasKeymapForConnection = false
    private var lastOpenAttemptTime: TimeInterval = 0
    private var transportStatusEventCount = 0

    public init(
        transport: RawHIDTransporting,
        rows: Int = 8,
        cols: Int = 7,
        pollInterval: TimeInterval = 0.035,
        unlockCheckInterval: TimeInterval = 1.0,
        initialOpenRetryDelay: TimeInterval = 0.5,
        maxOpenRetryDelay: TimeInterval = 5.0,
        initialKeymapRetryDelay: TimeInterval = 1.5,
        maxKeymapRetryDelay: TimeInterval = 5.0
    ) {
        self.transport = transport
        self.rows = max(1, rows)
        self.cols = max(1, cols)
        self.pollInterval = max(0.005, pollInterval)
        self.unlockCheckInterval = max(0.05, unlockCheckInterval)
        let normalizedInitialOpen = max(0.01, initialOpenRetryDelay)
        self.initialOpenRetryDelay = normalizedInitialOpen
        self.maxOpenRetryDelay = max(normalizedInitialOpen, maxOpenRetryDelay)
        let normalizedInitialKeymap = max(0.01, initialKeymapRetryDelay)
        self.initialKeymapRetryDelay = normalizedInitialKeymap
        self.maxKeymapRetryDelay = max(normalizedInitialKeymap, maxKeymapRetryDelay)
        self.manualRetryMinInterval = 0.25
    }

    // MARK: - Diagnostics text

    public var diagnosticsText: String {
        let lockText: String
        switch vialLockState {
        case .unknown:
            lockText = "未確認"
        case .unlocked:
            lockText = "解除済み"
        case .locked(let status):
            lockText = "ロック中（\(status.comboText)）"
        }
        let stats = transport.stats
        var parts: [String] = [
            "Raw HID open成功 \(openSuccessCount)/試行 \(openAttemptCount)"
                + (isRetryingOpen ? "（再試行待ち \(String(format: "%.1f", nextOpenRetryDelay))秒）" : ""),
            "Vial \(lockText)",
            "keymap成功 \(keymapFetchSuccessCount)回/試行 \(keymapFetchAttemptCount)回"
                + (keymapLayerCount > 0 ? "（\(keymapLayerCount)層）" : ""),
            "最終keymap \(timeString(lastKeymapFetchAt))",
            "行列poll \(matrixPollCount)回（最終poll \(timeString(lastMatrixPollAt))）",
            "最終変化 \(timeString(lastMatrixUpdateAt))・現在 \(lastMatrix.count)セル",
            "応答一致 \(stats.matchedReportCount)/受信 \(stats.incomingReportCount)・無視 \(stats.ignoredReportCount)・timeout \(stats.timeoutCount)"
        ]
        if let lastKeymapFetchError {
            parts.append("keymap失敗理由 \(lastKeymapFetchError)")
        }
        if let lastUnlockCheckError {
            parts.append("unlock確認失敗 \(lastUnlockCheckError)")
        }
        if let lastPollError {
            parts.append("poll失敗 \(lastPollError)")
        }
        return parts.joined(separator: " / ")
    }

    private func timeString(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .omitted, time: .standard)
    }

    // MARK: - Monitoring lifecycle

    public func setMonitoringEnabled(_ enabled: Bool) {
        if enabled {
            if isEnabled && isMonitoring { return }
            if !isEnabled {
                isEnabled = true
                installTransportCallbacks()
            }
            attemptOpenNow()
            return
        }

        // Vial Raw HID is an opt-in feature. When it has never been enabled,
        // turning it off must not touch the transport at all (no stop/close
        // callback that could look like an open attempt to tests or the OS).
        if !isEnabled, !isMonitoring, !isPollingActive,
           !transport.isMonitoring, !transport.isDeviceOpen {
            statusText = "Raw HID 監視OFF（手動レイヤーモード）"
            return
        }

        // Immediately release OS handles and stop all activity.
        isEnabled = false
        isMonitoring = false
        isDeviceConnected = false
        isPollingActive = false
        activeDeviceInfo = nil

        openRetryTask?.cancel()
        openRetryTask = nil
        openRetryAttempt = 0
        isRetryingOpen = false
        nextOpenRetryDelay = 0

        connectionGeneration = nil
        unlockMonitorTask?.cancel()
        unlockMonitorTask = nil
        pollTask?.cancel()
        pollTask = nil
        pollGeneration = nil
        keymapFetchTask?.cancel()
        keymapFetchTask = nil
        keymapFetchGeneration = nil
        isFetchingKeymap = false
        keymapRetryTask?.cancel()
        keymapRetryTask = nil
        keymapRetryAttempt = 0
        vialLockState = .unknown
        hasKeymapForConnection = false
        lastPollError = nil
        lastMatrix = []

        transport.onDeviceConnected = nil
        transport.onDeviceDisconnected = nil
        transport.onStatusChange = nil
        transport.stop()
        onMatrixUpdate?([])
        onConnectionChange?(false, nil)
        updateStatus("Raw HID 監視OFF（手動レイヤーモード）")
        notifyDiagnostics()
    }

    /// Called when overlay visibility changes. Fade-out/hidden must pass false so
    /// polling stops and BLE battery usage is minimized.
    public func setPollingActive(_ active: Bool) {
        isPollingActive = active
        if active {
            if isEnabled && !isMonitoring {
                retryConnectionNow()
            }
            startPollingIfNeeded()
        } else {
            stopPollingTaskOnly()
        }
    }

    /// Retries opening the Raw HID interface (when exclusive access failed) or
    /// re-checks Vial lock / refetches the keymap when already connected.
    public func retryConnectionNow(force: Bool = false) {
        guard isEnabled else { return }
        if !isMonitoring {
            let now = ProcessInfo.processInfo.systemUptime
            if !force, now - lastOpenAttemptTime < manualRetryMinInterval {
                scheduleOpenRetry()
                return
            }
            openRetryAttempt = 0
            attemptOpenNow()
            return
        }
        guard isDeviceConnected else { return }
        if force {
            if vialLockState.isUnlocked {
                keymapRetryAttempt = 0
                fetchKeymap(force: true)
            } else {
                restartUnlockMonitor()
            }
        } else if vialLockState.isUnlocked,
                  (lastKeymapFetchError != nil || !hasKeymapForConnection),
                  keymapFetchTask == nil {
            keymapRetryAttempt = 0
            fetchKeymap(force: false)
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
            guard let self else { return }
            self.transportStatusEventCount += 1
            self.updateStatus(text)
        }
    }

    // MARK: - Open retry

    private func attemptOpenNow() {
        guard isEnabled, !isMonitoring else { return }
        openRetryTask?.cancel()
        openRetryTask = nil
        isRetryingOpen = false
        nextOpenRetryDelay = 0
        lastOpenAttemptTime = ProcessInfo.processInfo.systemUptime
        openAttemptCount += 1

        let statusEventsBefore = transportStatusEventCount
        transport.start()
        if transport.isMonitoring {
            isMonitoring = true
            openSuccessCount += 1
            openRetryAttempt = 0
            updateStatus("Raw HID 待機中")
        } else {
            // Keep the transport's detailed IOReturn / exclusive-client message
            // and let the overlay fall back to F13–F19 / manual layers.
            isMonitoring = false
            if transportStatusEventCount == statusEventsBefore {
                updateStatus("Raw HID を開始できませんでした（自動再試行します）")
            }
            onConnectionChange?(false, nil)
            scheduleOpenRetry()
        }
        notifyDiagnostics()
    }

    private func scheduleOpenRetry() {
        guard isEnabled, !isMonitoring, openRetryTask == nil else { return }
        let delay = min(
            maxOpenRetryDelay,
            initialOpenRetryDelay * pow(2.0, Double(min(openRetryAttempt, 10)))
        )
        openRetryAttempt += 1
        nextOpenRetryDelay = delay
        isRetryingOpen = true
        openRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.isEnabled, !self.isMonitoring else { return }
            self.openRetryTask = nil
            self.attemptOpenNow()
        }
        notifyDiagnostics()
    }

    // MARK: - Connection / Vial unlock monitoring

    private func handleDeviceConnected(_ info: HIDDeviceInfo) {
        guard isEnabled, isMonitoring else { return }
        isDeviceConnected = true
        activeDeviceInfo = info
        lastPollError = nil
        lastKeymapFetchError = nil
        lastUnlockCheckError = nil
        hasKeymapForConnection = false
        keymapRetryAttempt = 0
        keymapRetryTask?.cancel()
        keymapRetryTask = nil
        keymapFetchGeneration = nil
        keymapFetchTask?.cancel()
        keymapFetchTask = nil
        isFetchingKeymap = false
        vialLockState = .unknown

        if !lastMatrix.isEmpty {
            lastMatrix = []
            onMatrixUpdate?([])
        }

        let generation = UUID()
        connectionGeneration = generation
        onConnectionChange?(true, info)
        updateStatus("Raw HID 接続済み: \(info.displayName)（Vial unlock 状態を確認中）")
        startUnlockMonitor(generation: generation)
        notifyDiagnostics()
    }

    private func handleDeviceDisconnected() {
        guard isEnabled, isMonitoring else { return }
        isDeviceConnected = false
        activeDeviceInfo = nil
        connectionGeneration = nil
        isFetchingKeymap = false
        keymapFetchGeneration = nil
        keymapFetchTask?.cancel()
        keymapFetchTask = nil
        keymapRetryTask?.cancel()
        keymapRetryTask = nil
        keymapRetryAttempt = 0
        unlockMonitorTask?.cancel()
        unlockMonitorTask = nil
        vialLockState = .unknown
        hasKeymapForConnection = false
        lastUnlockCheckError = nil
        stopPollingTaskOnly()
        if !lastMatrix.isEmpty {
            lastMatrix = []
            onMatrixUpdate?([])
        }
        onConnectionChange?(false, nil)
        updateStatus("Raw HID 未接続（待機中）")
        notifyDiagnostics()
    }

    private func restartUnlockMonitor() {
        guard let generation = connectionGeneration else { return }
        startUnlockMonitor(generation: generation)
    }

    private func startUnlockMonitor(generation: UUID) {
        unlockMonitorTask?.cancel()
        unlockMonitorTask = Task { @MainActor [weak self] in
            var isFirstCheck = true
            while !Task.isCancelled {
                guard let self,
                      self.isEnabled,
                      self.isMonitoring,
                      self.isDeviceConnected,
                      self.connectionGeneration == generation else {
                    return
                }
                do {
                    let report = try await self.performRequest(
                        VialProtocol.vialUnlockStatusRequest(),
                        timeout: 0.8,
                        expectation: .unlockStatus,
                        maxAttempts: isFirstCheck ? 2 : 1
                    )
                    guard !Task.isCancelled, self.connectionGeneration == generation else { return }
                    guard let status = VialProtocol.decodeUnlockStatus(report: report) else {
                        throw RawHIDError.malformedResponse
                    }
                    self.lastUnlockCheckError = nil
                    self.lastUnlockCheckAt = Date()
                    self.unlockCheckCount += 1
                    self.applyUnlockStatus(status)
                } catch {
                    guard !Task.isCancelled, self.connectionGeneration == generation else { return }
                    self.lastUnlockCheckError = self.shortError(error)
                    self.lastUnlockCheckAt = Date()
                    self.unlockCheckCount += 1
                    if self.isDeviceConnected && self.vialLockState.isUnknown {
                        self.updateStatus(
                            "Raw HID 接続済み（Vial unlock 状態を確認できません: \(self.shortError(error)) / 再試行中）"
                        )
                    }
                    self.notifyDiagnostics()
                }
                isFirstCheck = false
                self.notifyDiagnostics()
                let delay = self.lastUnlockCheckError != nil
                    ? min(self.unlockCheckInterval, 0.5)
                    : self.unlockCheckInterval
                do {
                    try await Task.sleep(nanoseconds: UInt64(max(0.05, delay) * 1_000_000_000))
                } catch {
                    return
                }
            }
        }
    }

    private func applyUnlockStatus(_ status: VialProtocol.UnlockStatus) {
        let previous = vialLockState
        if status.unlocked {
            vialLockState = .unlocked
            lastUnlockCheckError = nil
            if !previous.isUnlocked {
                keymapRetryAttempt = 0
                keymapRetryTask?.cancel()
                keymapRetryTask = nil
                fetchKeymap(force: previous.isLocked)
            }
        } else {
            vialLockState = .locked(status)
            lastUnlockCheckError = nil
            if !previous.isLocked {
                // Locked Vial disables VIA commands (matrix/keymap). Abort any
                // in-flight keymap fetch and stop matrix polling until unlocked.
                if keymapFetchTask != nil {
                    keymapFetchGeneration = nil
                    keymapFetchTask?.cancel()
                    keymapFetchTask = nil
                    isFetchingKeymap = false
                }
                keymapRetryTask?.cancel()
                keymapRetryTask = nil
                keymapRetryAttempt = 0
                stopPollingTaskOnly()
                if !lastMatrix.isEmpty {
                    lastMatrix = []
                    onMatrixUpdate?([])
                }
                updateStatus(lockedStatusText(status))
            } else {
                let text = lockedStatusText(status)
                if statusText != text {
                    updateStatus(text)
                }
            }
        }
        notifyDiagnostics()
    }

    private func lockedStatusText(_ status: VialProtocol.UnlockStatus) -> String {
        "Raw HID 接続済み（Vial ロック中: \(status.comboText) を長押しで解除 / 行列・キーマップ取得不可）"
    }

    // MARK: - Polling

    private func startPollingIfNeeded() {
        guard isPollingActive,
              isMonitoring,
              isDeviceConnected,
              vialLockState.isUnlocked,
              !isFetchingKeymap,
              pollTask == nil else { return }
        let generation = UUID()
        pollGeneration = generation
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self,
                      self.isPollingActive,
                      self.isMonitoring,
                      self.isDeviceConnected,
                      self.vialLockState.isUnlocked else {
                    break
                }
                if !self.isFetchingKeymap {
                    do {
                        let report = try await self.performRequest(
                            VialProtocol.matrixPollRequest(),
                            timeout: 0.35,
                            expectation: .matrix(rows: self.rows, cols: self.cols),
                            maxAttempts: 1
                        )
                        guard !Task.isCancelled,
                              self.isPollingActive,
                              self.isMonitoring,
                              self.isDeviceConnected,
                              self.vialLockState.isUnlocked else {
                            break
                        }
                        self.matrixPollCount += 1
                        self.lastMatrixPollAt = Date()
                        let pressed = VialProtocol.decodeMatrixState(
                            report: report,
                            rows: self.rows,
                            cols: self.cols
                        )
                        if pressed != self.lastMatrix {
                            self.lastMatrix = pressed
                            self.matrixUpdateCount += 1
                            self.lastMatrixUpdateAt = Date()
                            self.onMatrixUpdate?(pressed)
                            self.notifyDiagnostics()
                        }
                        self.lastPollError = nil
                    } catch {
                        if Task.isCancelled { break }
                        // Keep polling on transient errors, but avoid a tight loop.
                        if let rawError = error as? RawHIDError,
                           rawError == .deviceNotOpen || rawError == .notMonitoring || rawError == .closed {
                            break
                        }
                        self.lastPollError = self.shortError(error)
                        self.notifyDiagnostics()
                    }
                }
                let nanoseconds = UInt64(max(0.005, self.pollInterval) * 1_000_000_000)
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    break
                }
            }
            guard let self else { return }
            if self.pollGeneration == generation {
                self.pollTask = nil
                self.pollGeneration = nil
            }
        }
    }

    private func stopPollingTaskOnly() {
        pollTask?.cancel()
        pollTask = nil
        pollGeneration = nil
    }

    // MARK: - Keymap fetch

    private func fetchKeymap(force: Bool) {
        guard isEnabled, isMonitoring, isDeviceConnected, vialLockState.isUnlocked else { return }
        if keymapFetchTask != nil {
            guard force else { return }
            keymapFetchGeneration = nil
            keymapFetchTask?.cancel()
            keymapFetchTask = nil
            isFetchingKeymap = false
        }
        keymapRetryTask?.cancel()
        keymapRetryTask = nil

        let generation = UUID()
        keymapFetchGeneration = generation
        isFetchingKeymap = true
        keymapFetchAttemptCount += 1
        updateStatus("Raw HID 接続済み（Vial キーマップ取得中）")
        notifyDiagnostics()

        keymapFetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.keymapFetchGeneration == generation {
                    self.isFetchingKeymap = false
                    self.keymapFetchTask = nil
                    self.keymapFetchGeneration = nil
                    self.startPollingIfNeeded()
                    self.notifyDiagnostics()
                }
            }
            do {
                let layerReport = try await self.performRequest(
                    VialProtocol.getLayerCountRequest(),
                    timeout: 0.8,
                    expectation: .layerCount,
                    maxAttempts: 2
                )
                guard !Task.isCancelled,
                      self.isDeviceConnected,
                      self.isMonitoring,
                      self.keymapFetchGeneration == generation,
                      self.vialLockState.isUnlocked else { return }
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
                    guard self.vialLockState.isUnlocked else { return }
                    let chunk = min(VialProtocol.bufferFetchChunk, totalBytes - offset)
                    let response = try await self.performRequest(
                        VialProtocol.keymapGetBufferRequest(offset: offset, size: chunk),
                        timeout: 1.0,
                        expectation: .keymapChunk(offset: offset),
                        maxAttempts: 2
                    )
                    guard !Task.isCancelled,
                          self.isDeviceConnected,
                          self.isMonitoring,
                          self.keymapFetchGeneration == generation,
                          self.vialLockState.isUnlocked else { return }
                    guard let data = VialProtocol.decodeKeymapChunk(
                        report: response,
                        requestedSize: chunk,
                        expectedOffset: offset
                    ), !data.isEmpty else {
                        throw RawHIDError.malformedResponse
                    }
                    buffer.append(contentsOf: data)
                    offset += data.count
                }
                guard !Task.isCancelled,
                      self.isDeviceConnected,
                      self.isMonitoring,
                      self.keymapFetchGeneration == generation else { return }
                guard let matrices = VialProtocol.decodeKeymap(
                    layers: layers,
                    rows: rows,
                    cols: cols,
                    data: buffer
                ) else {
                    throw RawHIDError.malformedResponse
                }
                let keymap = try VialKeymap(
                    layers: matrices,
                    sourceDescription: "Raw HID（Vial 実機から取得）"
                )
                guard !Task.isCancelled, self.keymapFetchGeneration == generation else { return }
                self.keymapFetchSuccessCount += 1
                self.lastKeymapFetchAt = Date()
                self.lastKeymapFetchError = nil
                self.keymapLayerCount = layers
                self.keymapRetryAttempt = 0
                self.hasKeymapForConnection = true
                self.updateStatus("Raw HID 接続済み（Vial キーマップ取得済み）")
                self.notifyDiagnostics()
                self.onKeymapFetched?(keymap)
            } catch {
                if Task.isCancelled || self.keymapFetchGeneration != generation { return }
                if self.vialLockState.isLocked { return }
                let reason = self.shortError(error)
                self.lastKeymapFetchError = reason
                self.updateStatus(
                    "Raw HID 接続済み（キーマップ取得失敗: \(reason) / 現在のプリセットまたは .vil を使用）"
                )
                self.scheduleKeymapRetry()
                self.notifyDiagnostics()
            }
        }
    }

    private func scheduleKeymapRetry() {
        guard isEnabled, isMonitoring, isDeviceConnected, vialLockState.isUnlocked else { return }
        keymapRetryTask?.cancel()
        let delay = min(
            maxKeymapRetryDelay,
            initialKeymapRetryDelay * pow(2.0, Double(min(keymapRetryAttempt, 10)))
        )
        keymapRetryAttempt += 1
        keymapRetryTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.isEnabled,
                  self.isMonitoring,
                  self.isDeviceConnected,
                  self.vialLockState.isUnlocked else { return }
            self.keymapRetryTask = nil
            self.fetchKeymap(force: false)
        }
    }

    // MARK: - Request bridge

    private func performRequest(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        expectation: VialProtocol.ResponseExpectation,
        maxAttempts: Int
    ) async throws -> [UInt8] {
        let boundedAttempts = max(1, maxAttempts)
        var attempt = 0
        let busyDeadline = Date().addingTimeInterval(max(1.0, timeout) + 0.5)
        while true {
            try Task.checkCancellation()
            attempt += 1
            do {
                return try await performSingleRequest(
                    bytes,
                    timeout: timeout,
                    expectation: expectation
                )
            } catch let error as RawHIDError {
                switch error {
                case .busy:
                    if Date() >= busyDeadline { throw error }
                    try await Task.sleep(nanoseconds: 5_000_000)
                    attempt -= 1
                case .timeout, .malformedResponse, .ioError:
                    guard attempt < boundedAttempts else { throw error }
                    try await Task.sleep(nanoseconds: 10_000_000)
                default:
                    throw error
                }
            } catch {
                throw error
            }
        }
    }

    private func performSingleRequest(
        _ bytes: [UInt8],
        timeout: TimeInterval,
        expectation: VialProtocol.ResponseExpectation
    ) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { continuation in
            transport.request(bytes, timeout: timeout, expectation: expectation) { result in
                switch result {
                case .success(let report):
                    if VialProtocol.matchesResponse(report, expectation: expectation) {
                        continuation.resume(returning: report)
                    } else {
                        continuation.resume(throwing: RawHIDError.malformedResponse)
                    }
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func updateStatus(_ text: String) {
        let changed = statusText != text
        statusText = text
        if changed {
            onStatusChange?(text)
        }
        notifyDiagnostics()
    }

    private func notifyDiagnostics() {
        onDiagnosticsChange?(diagnosticsText)
    }

    private func shortError(_ error: Error) -> String {
        if let raw = error as? RawHIDError, let description = raw.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
