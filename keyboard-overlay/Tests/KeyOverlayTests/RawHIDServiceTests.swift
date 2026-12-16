import XCTest
@testable import KeyOverlayCore

@MainActor
final class RawHIDServiceTests: XCTestCase {
    private func makeKeymapBuffer() -> [UInt8] {
        let layers = 2
        let rows = 8
        let cols = 7
        var values = [UInt16](repeating: 0x0000, count: layers * rows * cols)
        func set(_ layer: Int, _ row: Int, _ col: Int, _ value: UInt16) {
            values[(layer * rows * cols) + (row * cols) + col] = value
        }
        set(0, 0, 0, 0x0004) // KC_A
        set(0, 3, 3, 0x5221) // MO(1)
        set(0, 7, 5, 0x5222) // MO(2)
        set(0, 0, 1, 0x001F) // KC_2
        set(1, 0, 0, 0x0001) // KC_TRNS
        set(1, 0, 1, 0x001E) // KC_1
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 2)
        for value in values {
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8(value & 0xFF))
        }
        return bytes
    }

    private func makeMatrixReport(pressedPositions: [MatrixPosition]) -> [UInt8] {
        var rows: [UInt8] = [UInt8](repeating: 0, count: 8)
        for position in pressedPositions {
            rows[position.row] |= UInt8(1 << position.col)
        }
        return [0x02, 0x03] + rows
    }

    private func unlockedStatusReport() -> [UInt8] {
        [0x01, 0x00, 0x01, 0x01, 0x01, 0x02] + [UInt8](repeating: 0xFF, count: 26)
    }

    private func lockedStatusReport() -> [UInt8] {
        [0x00, 0x00, 0x01, 0x01, 0x01, 0x02] + [UInt8](repeating: 0xFF, count: 26)
    }

    private func layerCountReport(_ count: UInt8) -> [UInt8] {
        [0x11, count] + [UInt8](repeating: 0, count: 30)
    }

    private func keymapChunkResponse(_ buffer: [UInt8], offset: Int, requested: Int) -> [UInt8] {
        let end = min(offset + requested, buffer.count)
        let chunk = offset < buffer.count ? Array(buffer[offset..<end]) : []
        var response: [UInt8] = [
            0x12,
            UInt8((offset >> 8) & 0xFF),
            UInt8(offset & 0xFF),
            UInt8(chunk.count)
        ] + chunk
        if response.count < 32 {
            response.append(contentsOf: [UInt8](repeating: 0, count: 32 - response.count))
        }
        return Array(response.prefix(32))
    }

    private func installHandler(
        on transport: MockRawHIDTransport,
        keymapBuffer: [UInt8],
        matrixPositions: @escaping @MainActor () -> [MatrixPosition],
        layerCount: UInt8 = 2
    ) {
        transport.handler = { [keymapBuffer] request in
            // request is padded to 32 bytes
            switch request[0] {
            case 0xFE where request[1] == 0x05: // Vial get unlock status (unlocked)
                let response: [UInt8] = [0x01, 0x00, 0x01, 0x01, 0x01, 0x02]
                    + [UInt8](repeating: 0xFF, count: 26)
                return .success(response)
            case 0x11: // VIA_GET_LAYER_COUNT
                let response: [UInt8] = [0x11, layerCount] + [UInt8](repeating: 0, count: 30)
                return .success(response)
            case 0x12: // VIA_KEYMAP_GET_BUFFER
                let offset = Int(request[1]) << 8 | Int(request[2])
                let requested = Int(request[3])
                let end = min(offset + requested, keymapBuffer.count)
                let chunk = offset < keymapBuffer.count ? Array(keymapBuffer[offset..<end]) : []
                var response: [UInt8] = [0x12, request[1], request[2], UInt8(chunk.count)] + chunk
                if response.count < 32 {
                    response.append(contentsOf: [UInt8](repeating: 0, count: 32 - response.count))
                }
                return .success(Array(response.prefix(32)))
            case 0x02 where request[1] == 0x03: // VIA_SWITCH_MATRIX_STATE
                return .success(self.makeMatrixReport(pressedPositions: matrixPositions()))
            default:
                return .failure(.malformedResponse)
            }
        }
    }

    func testRawHIDServiceFetchesVialKeymapOnConnect() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { [] })

        var fetchedKeymap: VialKeymap?
        var statuses: [String] = []
        var connectionStates: [Bool] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onStatusChange = { statuses.append($0) }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }

        XCTAssertFalse(service.isMonitoring)
        service.setMonitoringEnabled(true)
        XCTAssertTrue(service.isMonitoring)
        XCTAssertEqual(transport.startCount, 1)
        XCTAssertEqual(service.statusText, "Raw HID 待機中")

        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched, "Vial keymap fetch did not complete")
        XCTAssertTrue(service.isDeviceConnected)
        XCTAssertTrue(connectionStates.last ?? false)
        let keymap = try XCTUnwrap(fetchedKeymap)
        XCTAssertEqual(keymap.layerCount, 2)
        XCTAssertEqual(keymap.rows, 8)
        XCTAssertEqual(keymap.cols, 7)
        XCTAssertEqual(keymap.sourceDescription, "Raw HID（Vial 実機から取得）")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 0, col: 0), "KC_A")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 0, col: 1), "KC_2")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 3, col: 3), "MO(1)")
        XCTAssertEqual(keymap.rawKeycode(layer: 0, row: 7, col: 5), "MO(2)")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, row: 0, col: 0), "KC_TRNS")
        XCTAssertEqual(keymap.rawKeycode(layer: 1, row: 0, col: 1), "KC_1")
        // 2 layers * 8 * 7 * 2 = 224 bytes, fetched in 28-byte chunks = 8 requests.
        let bufferRequests = transport.requests.filter { $0[0] == 0x12 }
        XCTAssertEqual(bufferRequests.count, 8)
        XCTAssertTrue(statuses.contains { $0.contains("キーマップ取得済み") })
        XCTAssertTrue(service.statusText.contains("キーマップ取得済み"))
    }

    func testPollingRunsOnlyWhileOverlayActiveAndStopsOnInactive() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        let mo1 = MatrixPosition(row: 3, col: 3)
        let mo2 = MatrixPosition(row: 7, col: 5)
        var currentPositions: [MatrixPosition] = [mo1, mo2]
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { currentPositions })

        var fetchedKeymap: VialKeymap?
        var matrixUpdates: [Set<MatrixPosition>] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onMatrixUpdate = { matrixUpdates.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched)

        // Even while the overlay is hidden/not polling, the fetch happens once.
        XCTAssertFalse(service.isPollingActive)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(transport.requests.filter { $0[0] == 0x02 }.count, 0, "must not poll while hidden")

        service.setPollingActive(true)
        let updated = await waitUntil(timeout: 1.0) { matrixUpdates.contains([mo1, mo2]) }
        XCTAssertTrue(updated)
        XCTAssertEqual(service.lastMatrix, [mo1, mo2])
        XCTAssertGreaterThan(transport.requests.filter { $0[0] == 0x02 }.count, 0)

        // Fade-out/hidden: polling must stop and matrix updates cease.
        service.setPollingActive(false)
        try? await Task.sleep(nanoseconds: 40_000_000)
        let pollsAtStop = transport.requests.filter { $0[0] == 0x02 }.count
        let updatesAtStop = matrixUpdates.count
        currentPositions = [mo1]
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(
            transport.requests.filter { $0[0] == 0x02 }.count,
            pollsAtStop,
            "no further matrix polls after fade-out/polling stops"
        )
        XCTAssertEqual(matrixUpdates.count, updatesAtStop)

        // Re-showing the overlay resumes polling and picks up the changed matrix.
        service.setPollingActive(true)
        let updatedAgain = await waitUntil(timeout: 1.0) { matrixUpdates.contains([mo1]) }
        XCTAssertTrue(updatedAgain)
    }

    func testDisablingMonitoringClosesTransportImmediately() async throws {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        installHandler(on: transport, keymapBuffer: makeKeymapBuffer(), matrixPositions: { [] })
        var fetchedKeymap: VialKeymap?
        var connectionStates: [Bool] = []
        var matrixUpdates: [Set<MatrixPosition>] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }
        service.onMatrixUpdate = { matrixUpdates.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched)
        service.setPollingActive(true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(service.isDeviceConnected)

        // Turning Cornix HID monitoring OFF closes the Raw HID manager/device handles.
        service.setMonitoringEnabled(false)
        XCTAssertEqual(transport.stopCount, 1, "Raw HID transport must be closed immediately")
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(service.isDeviceConnected)
        XCTAssertFalse(service.isPollingActive)
        XCTAssertTrue(connectionStates.contains(false))
        XCTAssertEqual(matrixUpdates.last, Set<MatrixPosition>())
        XCTAssertTrue(service.statusText.contains("手動レイヤー"))

        // No background polling occurs while monitoring is OFF.
        let requestCount = transport.requests.count
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(transport.requests.count, requestCount)

        // Re-enabling starts the transport again; connection can be re-established.
        service.setMonitoringEnabled(true)
        XCTAssertEqual(transport.startCount, 2)
        XCTAssertTrue(service.isMonitoring)
        fetchedKeymap = nil
        transport.simulateConnect(.cornixLP)
        let fetchedAgain = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetchedAgain)
    }

    func testPendingPollRequestIsFailedWhenMonitoringClosed() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        // Layer count only; keymap fetch intentionally left unanswered to test close during pending request.
        transport.handler = { request in
            if request[0] == 0xFE, request[1] == 0x05 {
                return .success([0x01, 0x00, 0x01, 0x01, 0x01, 0x02] + [UInt8](repeating: 0xFF, count: 26))
            }
            if request[0] == 0x11 {
                return .success([0x11, 2] + [UInt8](repeating: 0, count: 30))
            }
            return .failure(.malformedResponse)
        }
        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        try? await Task.sleep(nanoseconds: 30_000_000)
        service.setMonitoringEnabled(false)
        XCTAssertEqual(transport.stopCount, 1)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(transport.isDeviceOpen)
    }

    func testKeymapFetchFailureKeepsServiceAliveForMatrixPolling() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7, pollInterval: 0.01)
        transport.handler = { request in
            if request[0] == 0xFE, request[1] == 0x05 {
                return .success([0x01, 0x00, 0x01, 0x01, 0x01, 0x02] + [UInt8](repeating: 0xFF, count: 26))
            }
            if request[0] == 0x11 {
                return .failure(.timeout)
            }
            if request[0] == 0x02 {
                return .success([0x02, 0x03] + [UInt8](repeating: 0, count: 8))
            }
            return .failure(.malformedResponse)
        }
        var statuses: [String] = []
        var matrixUpdates = 0
        service.onStatusChange = { statuses.append($0) }
        service.onMatrixUpdate = { _ in matrixUpdates += 1 }
        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let failed = await waitUntil(timeout: 1.0) {
            statuses.contains { $0.contains("キーマップ取得失敗") }
        }
        XCTAssertTrue(failed)
        XCTAssertTrue(service.isDeviceConnected)
        service.setPollingActive(true)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertTrue(transport.requests.contains { $0[0] == 0x02 }, "matrix polling should still work when keymap fetch failed")
        XCTAssertNotNil(service.lastKeymapFetchError)
        XCTAssertEqual(service.keymapFetchSuccessCount, 0)
        XCTAssertTrue(service.diagnosticsText.contains("keymap失敗理由"))
        service.setMonitoringEnabled(false)
    }

    func testTransportStartFailureIsReportedAndCanRetry() {
        let transport = MockRawHIDTransport()
        let failure = "Raw HID を開けませんでした (0xE00002C5（他プロセスが排他使用中）)"
        transport.startFailureStatus = failure
        let service = VialRawHIDService(transport: transport, rows: 8, cols: 7)
        var statuses: [String] = []
        var connectionStates: [Bool] = []
        service.onStatusChange = { statuses.append($0) }
        service.onConnectionChange = { connected, _ in connectionStates.append(connected) }

        service.setMonitoringEnabled(true)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertFalse(transport.isMonitoring)
        XCTAssertEqual(service.statusText, failure)
        XCTAssertTrue(statuses.contains(failure))
        XCTAssertEqual(connectionStates.last, false)
        XCTAssertEqual(transport.startCount, 1)

        // The failed start can be retried once the device becomes available.
        transport.startFailureStatus = nil
        service.setMonitoringEnabled(true)
        XCTAssertTrue(service.isMonitoring)
        XCTAssertTrue(transport.isMonitoring)
        XCTAssertEqual(service.statusText, "Raw HID 待機中")
        XCTAssertEqual(transport.startCount, 2)
        service.setMonitoringEnabled(false)
    }

    func testOpenRetryBackoffRecoversAfterExclusiveAccessEnds() async {
        let transport = MockRawHIDTransport()
        let failure = "Raw HID を開けませんでした (0xE00002C5（他プロセスが排他使用中） / 排他クライアント: pid 123, Headmouse)"
        transport.startFailureStatus = failure
        let service = VialRawHIDService(
            transport: transport,
            rows: 8,
            cols: 7,
            pollInterval: 0.01,
            unlockCheckInterval: 0.05,
            initialOpenRetryDelay: 0.02,
            maxOpenRetryDelay: 0.04
        )
        service.setMonitoringEnabled(true)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertTrue(service.isRetryingOpen)
        XCTAssertEqual(service.openAttemptCount, 1)
        XCTAssertEqual(service.statusText, failure)
        XCTAssertTrue(service.diagnosticsText.contains("再試行待ち"))

        let retried = await waitUntil(timeout: 0.8) { transport.startCount >= 2 }
        XCTAssertTrue(retried, "failed open should retry with backoff")
        XCTAssertGreaterThanOrEqual(service.openAttemptCount, 2)

        transport.startFailureStatus = nil
        let opened = await waitUntil(timeout: 1.0) { service.isMonitoring }
        XCTAssertTrue(opened, "retry should open once exclusive access is released")
        XCTAssertTrue(transport.isMonitoring)
        XCTAssertFalse(service.isRetryingOpen)
        XCTAssertEqual(service.openSuccessCount, 1)
        XCTAssertEqual(service.statusText, "Raw HID 待機中")
        XCTAssertFalse(service.diagnosticsText.contains("再試行待ち"))

        // Explicit menu retry bypasses the remaining backoff delay.
        service.setMonitoringEnabled(false)
        transport.startFailureStatus = failure
        service.setMonitoringEnabled(true)
        XCTAssertFalse(service.isMonitoring)
        XCTAssertTrue(service.isRetryingOpen)
        transport.startFailureStatus = nil
        let attemptsBefore = service.openAttemptCount
        service.retryConnectionNow(force: true)
        XCTAssertTrue(service.isMonitoring)
        XCTAssertEqual(service.openAttemptCount, attemptsBefore + 1)
        XCTAssertFalse(service.isRetryingOpen)
        service.setMonitoringEnabled(false)
    }

    func testVialLockedSkipsKeymapAndMatrixUntilUnlockedThenResumes() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(
            transport: transport,
            rows: 8,
            cols: 7,
            pollInterval: 0.01,
            unlockCheckInterval: 0.03,
            initialOpenRetryDelay: 0.02,
            maxOpenRetryDelay: 0.04
        )
        let keymapBuffer = makeKeymapBuffer()
        var unlocked = false
        var matrixPositions: [MatrixPosition] = []
        transport.handler = { request in
            switch request[0] {
            case 0xFE where request[1] == 0x05:
                return .success(unlocked ? self.unlockedStatusReport() : self.lockedStatusReport())
            case 0x11:
                return .success(self.layerCountReport(2))
            case 0x12:
                let offset = Int(request[1]) << 8 | Int(request[2])
                let requested = Int(request[3])
                return .success(self.keymapChunkResponse(keymapBuffer, offset: offset, requested: requested))
            case 0x02 where request[1] == 0x03:
                return .success(self.makeMatrixReport(pressedPositions: matrixPositions))
            default:
                return .failure(.malformedResponse)
            }
        }

        var fetchedKeymap: VialKeymap?
        var matrixUpdates: [Set<MatrixPosition>] = []
        var statuses: [String] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onMatrixUpdate = { matrixUpdates.append($0) }
        service.onStatusChange = { statuses.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let locked = await waitUntil(timeout: 1.0) {
            service.vialLockState.isLocked && service.statusText.contains("ロック中")
        }
        XCTAssertTrue(locked)
        XCTAssertTrue(statuses.contains { $0.contains("ロック中") })
        XCTAssertTrue(service.statusText.contains("行列・キーマップ取得不可"))
        XCTAssertEqual(
            transport.requests.filter { $0[0] == 0x11 || $0[0] == 0x12 }.count,
            0,
            "locked Vial must not be queried for keymap"
        )
        XCTAssertNil(fetchedKeymap)
        XCTAssertTrue(service.diagnosticsText.contains("ロック中"))

        // Even if the overlay wants polling, locked Vial suppresses matrix polling.
        service.setPollingActive(true)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(transport.requests.filter { $0[0] == 0x02 }.count, 0)
        XCTAssertTrue(matrixUpdates.isEmpty)

        // Headmouse prompts the user; once unlocked, KeyOverlay rechecks and resumes.
        matrixPositions = [MatrixPosition(row: 3, col: 3)]
        unlocked = true
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched, "keymap should be fetched after unlock")
        XCTAssertEqual(fetchedKeymap?.layerCount, 2)
        let polled = await waitUntil(timeout: 1.0) {
            service.lastMatrix == [MatrixPosition(row: 3, col: 3)]
        }
        XCTAssertTrue(polled, "matrix polling should resume after unlock")
        XCTAssertTrue(service.vialLockState.isUnlocked)
        XCTAssertEqual(service.keymapFetchSuccessCount, 1)
        XCTAssertEqual(service.keymapLayerCount, 2)
        XCTAssertTrue(service.statusText.contains("キーマップ取得済み"))
        XCTAssertTrue(service.diagnosticsText.contains("Vial 解除済み"))
        XCTAssertTrue(service.diagnosticsText.contains("keymap成功 1回"))
        XCTAssertTrue(service.diagnosticsText.contains("open成功 1/試行 1"))
        XCTAssertGreaterThan(service.matrixPollCount, 0)
        XCTAssertNotNil(service.lastMatrixPollAt)
        XCTAssertNotNil(service.lastKeymapFetchAt)
        XCTAssertNotNil(service.lastMatrixUpdateAt)

        // Locking again stops polling and clears held state.
        unlocked = false
        let relocked = await waitUntil(timeout: 1.0) {
            service.vialLockState.isLocked && service.lastMatrix.isEmpty
        }
        XCTAssertTrue(relocked)
        let pollsAtLock = service.matrixPollCount
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(service.matrixPollCount, pollsAtLock)
        XCTAssertEqual(matrixUpdates.last, Set<MatrixPosition>())
        service.setMonitoringEnabled(false)
    }

    func testInterleavedOtherClientReportsAreFilteredDuringKeymapAndPolling() async {
        let transport = MockRawHIDTransport()
        let service = VialRawHIDService(
            transport: transport,
            rows: 8,
            cols: 7,
            pollInterval: 0.01,
            unlockCheckInterval: 0.05
        )
        let keymapBuffer = makeKeymapBuffer()
        let expectedMatrix = Set([MatrixPosition(row: 3, col: 3)])
        let unlockNoise = unlockedStatusReport()
        let layerNoise = layerCountReport(2)
        let matrixNoise = makeMatrixReport(pressedPositions: [MatrixPosition(row: 0, col: 0)])
        let wrongOffsetChunk: [UInt8] = [0x12, 0x00, 0x1C, 0x04, 0x00, 0x04, 0x52, 0x21]
            + [UInt8](repeating: 0, count: 24)

        transport.handler = { request in
            switch request[0] {
            case 0xFE where request[1] == 0x05:
                // Another client's matrix / keymap broadcasts while we wait.
                transport.deliver(matrixNoise)
                transport.deliver(wrongOffsetChunk)
                return .success(self.unlockedStatusReport())
            case 0x11:
                transport.deliver(unlockNoise)
                transport.deliver(matrixNoise)
                return .success(self.layerCountReport(2))
            case 0x12:
                let offset = Int(request[1]) << 8 | Int(request[2])
                let requested = Int(request[3])
                transport.deliver(matrixNoise)
                transport.deliver(unlockNoise)
                transport.deliver(layerNoise)
                if offset != 0 {
                    transport.deliver(self.keymapChunkResponse(keymapBuffer, offset: 0, requested: 28))
                }
                transport.deliver(wrongOffsetChunk)
                return .success(self.keymapChunkResponse(keymapBuffer, offset: offset, requested: requested))
            case 0x02 where request[1] == 0x03:
                transport.deliver(unlockNoise)
                transport.deliver(layerNoise)
                transport.deliver(wrongOffsetChunk)
                return .success(self.makeMatrixReport(pressedPositions: [MatrixPosition(row: 3, col: 3)]))
            default:
                return .failure(.malformedResponse)
            }
        }

        var fetchedKeymap: VialKeymap?
        var matrixUpdates: [Set<MatrixPosition>] = []
        service.onKeymapFetched = { fetchedKeymap = $0 }
        service.onMatrixUpdate = { matrixUpdates.append($0) }

        service.setMonitoringEnabled(true)
        transport.simulateConnect(.cornixLP)
        let fetched = await waitUntil(timeout: 2.0) { fetchedKeymap != nil }
        XCTAssertTrue(fetched, "interleaved reports must not break keymap fetch")
        XCTAssertEqual(fetchedKeymap?.layerCount, 2)
        XCTAssertEqual(fetchedKeymap?.rawKeycode(layer: 0, row: 0, col: 0), "KC_A")
        XCTAssertEqual(fetchedKeymap?.rawKeycode(layer: 0, row: 3, col: 3), "MO(1)")
        XCTAssertEqual(fetchedKeymap?.rawKeycode(layer: 1, row: 0, col: 1), "KC_1")
        XCTAssertNil(service.lastKeymapFetchError)
        XCTAssertEqual(service.keymapFetchSuccessCount, 1)

        service.setPollingActive(true)
        let polled = await waitUntil(timeout: 1.0) { service.lastMatrix == expectedMatrix }
        XCTAssertTrue(polled, "matrix reply should be decoded despite noise")
        XCTAssertTrue(matrixUpdates.contains(expectedMatrix))
        XCTAssertGreaterThan(transport.stats.ignoredReportCount, 0)
        XCTAssertGreaterThan(transport.stats.incomingReportCount, transport.stats.matchedReportCount)
        XCTAssertTrue(service.diagnosticsText.contains("無視"))
        service.setMonitoringEnabled(false)
    }

    func testTransportTimeoutIsNotConfirmedByOtherClientReport() async {
        let transport = MockRawHIDTransport()
        transport.start()
        transport.simulateConnect(.cornixLP)

        var result: Result<[UInt8], RawHIDError>?
        transport.request(
            VialProtocol.getLayerCountRequest(),
            timeout: 0.05,
            expectation: .layerCount
        ) { result = $0 }

        // Other clients' broadcasts arrive while our reply is missing.
        transport.deliver([0x02, 0x03] + [UInt8](repeating: 0, count: 8))
        transport.deliver(unlockedStatusReport())
        transport.deliver(
            [0x12, 0x00, 0x00, 0x04, 0x00, 0x04, 0x52, 0x21] + [UInt8](repeating: 0, count: 24)
        )
        XCTAssertNil(result, "unrelated reports must not complete the request")

        let finished = await waitUntil(timeout: 1.0) { result != nil }
        XCTAssertTrue(finished)
        guard case .failure(let error)? = result else {
            return XCTFail("expected timeout failure, got \(String(describing: result))")
        }
        XCTAssertEqual(error, .timeout)
        XCTAssertEqual(transport.stats.ignoredReportCount, 3)
        XCTAssertEqual(transport.stats.matchedReportCount, 0)
        XCTAssertEqual(transport.stats.timeoutCount, 1)
        transport.stop()
    }

    func testUnmatchedScriptedReplyDoesNotCompleteRequest() async {
        let transport = MockRawHIDTransport()
        transport.handler = { _ in
            // Returned immediately, but it is another command's response.
            .success([0x02, 0x03] + [UInt8](repeating: 0, count: 8))
        }
        transport.start()
        transport.simulateConnect(.cornixLP)

        var result: Result<[UInt8], RawHIDError>?
        transport.request(
            VialProtocol.getLayerCountRequest(),
            timeout: 0.05,
            expectation: .layerCount
        ) { result = $0 }
        XCTAssertNil(result)
        let finished = await waitUntil(timeout: 1.0) { result != nil }
        XCTAssertTrue(finished)
        guard case .failure(let error)? = result else {
            return XCTFail("expected timeout failure, got \(String(describing: result))")
        }
        XCTAssertEqual(error, .timeout)
        XCTAssertEqual(transport.stats.ignoredReportCount, 1)
        XCTAssertEqual(transport.stats.matchedReportCount, 0)
        transport.stop()
    }
}
