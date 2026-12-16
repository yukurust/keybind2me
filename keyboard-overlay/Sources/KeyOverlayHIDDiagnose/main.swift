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
        var events = 0
        monitor.onEvent = { _ in
            events += 1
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

        // Pump the main run loop so IOHIDManager/IOHIDDevice callbacks run.
        CFRunLoopRunInMode(.defaultMode, max(1, seconds), false)

        print("FINAL: \(monitor.diagnosticsText)")
        print("EVENTS_RECEIVED: \(events)")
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
