import Foundation

/// Which physical keyboard produced a standard-HID event from the Karabiner
/// virtual keyboard.
public enum StandardKeyboardSource: String, Equatable, Sendable {
    case cornix
    case magic
    case unknown

    public var displayName: String {
        switch self {
        case .cornix: return "Cornix LP"
        case .magic: return "Magic Keyboard"
        case .unknown: return "未判定"
        }
    }
}

/// Pure classifier that attributes Karabiner virtual-keyboard events to Cornix
/// LP or another keyboard using the Cornix BLE keyboard report counter.
///
/// The Cornix BLE report is delivered by BTLEServer before Karabiner produces
/// the virtual-keyboard event, so a count increase observed at the virtual
/// event proves the source was Cornix LP. If the count is unchanged (and no
/// immediately preceding Cornix report can explain a multi-output virtual
/// event), the source is another keyboard.
public struct CornixKeyboardSourceClassifier: Equatable, Sendable {
    /// Multiple virtual-keyboard events emitted by Karabiner for one physical
    /// report arrive in quick succession. Keep Cornix attribution for this tiny
    /// window so a multi-action remap does not flip the layout back to Magic.
    public var attributionWindow: TimeInterval

    public private(set) var lastServiceID: UInt64?
    public private(set) var lastReportCount: UInt64?
    public private(set) var lastCornixReportAt: TimeInterval?
    public private(set) var lastDelta: Int64?

    public init(attributionWindow: TimeInterval = 0.02) {
        self.attributionWindow = max(0, attributionWindow)
    }

    /// Establishes the counter baseline before events are classified. The
    /// existing count is intentionally not treated as a key press.
    public mutating func resetBaseline(sample: CornixReportCounterSample?) {
        lastServiceID = sample?.serviceID
        lastReportCount = sample?.reportCount
        lastCornixReportAt = nil
        lastDelta = 0
    }

    public mutating func classify(
        sample: CornixReportCounterSample?,
        now: TimeInterval
    ) -> StandardKeyboardSource {
        guard let sample else {
            lastDelta = nil
            return .unknown
        }

        if let previousServiceID = lastServiceID, previousServiceID == sample.serviceID {
            let previousCount = lastReportCount ?? sample.reportCount
            if sample.reportCount > previousCount {
                lastDelta = Int64(clamping: sample.reportCount - previousCount)
                lastReportCount = sample.reportCount
                lastCornixReportAt = now
                return .cornix
            }
            if sample.reportCount < previousCount {
                // Counter was reset without a registry-id change (rare driver
                // restart). Treat a non-zero new count as fresh Cornix activity.
                lastDelta = Int64(clamping: sample.reportCount) - Int64(clamping: previousCount)
                lastReportCount = sample.reportCount
                if sample.reportCount > 0 {
                    lastCornixReportAt = now
                    return .cornix
                }
                lastCornixReportAt = nil
                return .magic
            }
            lastDelta = 0
            if let last = lastCornixReportAt, now - last <= attributionWindow {
                return .cornix
            }
            return .magic
        }

        // First sample ever or the Cornix IOHIDUserDevice was recreated after a
        // reconnect. A non-zero count at the moment of this event means at least
        // one report has arrived on the new device, which can only be Cornix.
        lastServiceID = sample.serviceID
        lastReportCount = sample.reportCount
        if sample.reportCount > 0 {
            lastDelta = Int64(clamping: sample.reportCount)
            lastCornixReportAt = now
            return .cornix
        }
        lastDelta = 0
        lastCornixReportAt = nil
        return .magic
    }
}
