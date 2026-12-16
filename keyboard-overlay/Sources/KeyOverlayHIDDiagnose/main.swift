import CoreFoundation
import Foundation
import IOKit
import KeyOverlayCore

/// Support tool: opens the same standard keyboard IOHIDManager path as the app
/// and prints aggregate diagnostics (device counts, open IOReturn, value/key
/// callback counts). It intentionally never prints or stores which keys were
/// pressed, only counts, so it is safe to run for troubleshooting.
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
