import CoreFoundation
import Foundation
import IOKit
import KeyOverlayCore

/// Support tool: opens the same standard keyboard IOHIDManager and Vial Raw HID
/// transport as the app and prints aggregate diagnostics. It prints keyboard
/// event/callback counts (not key characters), Vial unlock state, fetched keymap
/// layer count / keycode examples, and Raw HID matrix cell changes for checking
/// the real Cornix LP.
@main
struct KeyOverlayHIDDiagnose {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        let seconds = arguments.first.flatMap(Double.init) ?? 15
        print("== KeyOverlay HID diagnostics ==")
        print("Input Monitoring access: \(accessDescription())")
        print("Listening for \(String(format: "%.0f", max(1, seconds))) seconds. Press a few keys on any keyboard...")
        fflush(stdout)

        let monitor = IOKitKeyboardMonitor()
        let cornixCounter = IORegistryCornixKeyboardReportCounter()
        let initialCornixSample = cornixCounter.sample()
        var sourceClassifier = CornixKeyboardSourceClassifier()
        sourceClassifier.resetBaseline(sample: initialCornixSample)
        if let initialCornixSample {
            print("CORNIX_COUNTER_START: count=\(initialCornixSample.reportCount) service=\(String(initialCornixSample.serviceID, radix: 16))")
        } else {
            print("CORNIX_COUNTER_START: unavailable")
        }
        let seizedRawClients = CornixHIDAccessDiagnostics.seizedRawHIDClientDescriptions()
        print("RAW_HID_SEIZED_CLIENTS: \(seizedRawClients.isEmpty ? "none" : seizedRawClients.joined(separator: " / "))")
        fflush(stdout)

        let rawTransport = IOKitRawHIDTransport()
        let rawService = VialRawHIDService(
            transport: rawTransport,
            rows: 8,
            cols: 7,
            pollInterval: 0.05,
            unlockCheckInterval: 1.0,
            initialOpenRetryDelay: 0.5,
            maxOpenRetryDelay: 2.0
        )
        rawService.onStatusChange = { status in
            print("RAW_HID_STATUS: \(status)")
            fflush(stdout)
        }
        rawService.onConnectionChange = { connected, info in
            print("RAW_HID_CONNECTION: connected=\(connected ? 1 : 0) device=\(info?.displayName ?? "-")")
            fflush(stdout)
        }
        rawService.onKeymapFetched = { keymap in
            print("VIAL_KEYMAP_FETCHED: layers=\(keymap.layerCount) rows=\(keymap.rows) cols=\(keymap.cols) source=\(keymap.sourceDescription)")
            let samplePositions: [(Int, Int)] = [(0, 0), (0, 1), (1, 0), (3, 3), (7, 5)]
            var samples: [String] = []
            for (row, col) in samplePositions {
                if let code = keymap.rawKeycode(layer: 0, row: row, col: col) {
                    samples.append("[\(row),\(col)]=\(code)")
                }
            }
            print("VIAL_KEYMAP_SAMPLE: \(samples.joined(separator: " "))")
            print("VIAL_KEYMAP_LAYERS: \(keymap.layerNames.joined(separator: ", "))")
            fflush(stdout)
        }
        rawService.onMatrixUpdate = { positions in
            let sorted = positions
                .sorted { ($0.row, $0.col) < ($1.row, $1.col) }
                .map { "\($0.row),\($0.col)" }
                .joined(separator: ";")
            print("VIAL_MATRIX_UPDATE: cells=\(positions.count) positions=[\(sorted)]")
            fflush(stdout)
        }
        rawService.setMonitoringEnabled(true)
        rawService.setPollingActive(true)
        print("RAW_HID_START: \(rawService.statusText)")
        fflush(stdout)

        var events = 0
        monitor.onEvent = { event in
            events += 1
            if event.device.isKarabinerVirtualKeyboard {
                let sample = cornixCounter.sample()
                let source = sourceClassifier.classify(
                    sample: sample,
                    now: ProcessInfo.processInfo.systemUptime
                )
                let deltaText = sourceClassifier.lastDelta.map(String.init) ?? "nil"
                print("SOURCE: \(source.displayName) (cornixReportCount=\(sample?.reportCount.description ?? "nil"), delta=\(deltaText))")
            } else {
                print("SOURCE: direct \(event.device.displayName)")
            }
            if events == 1 || events % 20 == 0 {
                print("EVENT count=\(events) (key content not logged)")
                fflush(stdout)
            }
        }
        monitor.onStatusChange = { status in
            print("STATUS: \(status)")
            fflush(stdout)
        }
        monitor.start()
        print("STARTED: \(monitor.diagnosticsText)")
        fflush(stdout)

        // Pump the main run loop so IOHIDManager/IOHIDDevice callbacks run, and
        // report aggregate Cornix BLE keyboard report-count changes (no key data).
        let deadline = Date().addingTimeInterval(max(1, seconds))
        var lastCount = initialCornixSample?.reportCount
        while Date() < deadline {
            let remaining = max(0, deadline.timeIntervalSinceNow)
            CFRunLoopRunInMode(.defaultMode, min(0.05, remaining), false)
            if let sample = cornixCounter.sample() {
                if lastCount != sample.reportCount {
                    let previous = lastCount ?? 0
                    print("CORNIX_REPORT_COUNT: \(sample.reportCount) (delta +\(sample.reportCount >= previous ? sample.reportCount - previous : 0))")
                    fflush(stdout)
                }
                lastCount = sample.reportCount
            } else if lastCount != nil {
                print("CORNIX_COUNTER_UNAVAILABLE")
                fflush(stdout)
                lastCount = nil
            }
        }

        print("FINAL: \(monitor.diagnosticsText)")
        print("EVENTS_RECEIVED: \(events)")
        if let finalSample = cornixCounter.sample() {
            print("CORNIX_COUNTER_END: count=\(finalSample.reportCount)")
        } else {
            print("CORNIX_COUNTER_END: unavailable")
        }
        let unlockText: String
        switch rawService.vialLockState {
        case .unknown: unlockText = "unknown"
        case .unlocked: unlockText = "unlocked"
        case .locked: unlockText = "locked"
        }
        print("RAW_HID_FINAL_STATUS: \(rawService.statusText)")
        print("VIAL_UNLOCK_STATE: \(unlockText)")
        print("VIAL_KEYMAP_FETCH_COUNT: \(rawService.keymapFetchSuccessCount) (attempts=\(rawService.keymapFetchAttemptCount), layers=\(rawService.keymapLayerCount))")
        print("VIAL_MATRIX_POLL_COUNT: \(rawService.matrixPollCount) pressed=\(rawService.lastMatrix.count)")
        print("VIAL_DIAGNOSTICS: \(rawService.diagnosticsText)")
        let rawStats = rawTransport.stats
        print("RAW_HID_STATS: start=\(rawStats.startCount) openOK=\(rawStats.successfulOpenCount) lastOpen=\(rawStats.lastOpenResult.map { String(format: "0x%08X", $0) } ?? "nil") requests=\(rawStats.requestCount) incoming=\(rawStats.incomingReportCount) matched=\(rawStats.matchedReportCount) ignored=\(rawStats.ignoredReportCount) timeout=\(rawStats.timeoutCount) busy=\(rawStats.busyCount)")
        rawService.setMonitoringEnabled(false)
        monitor.stop()
        print("STOPPED: \(monitor.diagnosticsText)")
        fflush(stdout)
    }

    private static func accessDescription() -> String {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return "granted"
        case kIOHIDAccessTypeDenied: return "denied"
        default: return "unknown"
        }
    }
}
