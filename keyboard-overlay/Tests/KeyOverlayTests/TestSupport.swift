import Foundation
import XCTest
@testable import KeyOverlayCore

/// Deterministic MainActor scheduler for fade-controller tests.
@MainActor
final class ManualFadeScheduler: FadeTimerScheduling {
    struct Entry {
        let id: UUID
        let delay: TimeInterval
        let handler: @MainActor () -> Void
    }

    private(set) var entries: [Entry] = []
    private(set) var scheduledDelays: [TimeInterval] = []
    private(set) var cancelledCount = 0

    func schedule(after delay: TimeInterval, handler: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        scheduledDelays.append(delay)
        entries.append(Entry(id: id, delay: delay, handler: handler))
        return id
    }

    func cancel(_ id: UUID) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries.remove(at: index)
            cancelledCount += 1
        }
    }

    func fireNext() -> Bool {
        guard !entries.isEmpty else { return false }
        let entry = entries.removeFirst()
        entry.handler()
        return true
    }

    func fireAll() {
        while !entries.isEmpty {
            let entry = entries.removeFirst()
            entry.handler()
        }
    }

    var pendingCount: Int { entries.count }
}

func makeIsolatedDefaults(_ name: String = #function) -> (defaults: UserDefaults, suiteName: String) {
    let suiteName = "KeyOverlayTests.\(name).\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    defaults.removePersistentDomain(forName: suiteName)
    return (defaults, suiteName)
}

@MainActor
func waitUntil(
    timeout: TimeInterval = 2.0,
    pollInterval: TimeInterval = 0.01,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
    }
    return condition()
}

/// Deterministic Cornix BLE keyboard report counter for AppModel tests.
@MainActor
final class MockCornixKeyboardReportCounter: CornixKeyboardReportCounting {
    var sampleValue: CornixReportCounterSample?
    private(set) var invalidateCount = 0
    private(set) var sampleCount = 0

    init(sample: CornixReportCounterSample? = nil) {
        self.sampleValue = sample
    }

    func sample() -> CornixReportCounterSample? {
        sampleCount += 1
        return sampleValue
    }

    func invalidate() {
        invalidateCount += 1
    }
}
