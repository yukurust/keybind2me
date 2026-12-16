import Foundation

/// Scheduler abstraction so fade-timer behavior is deterministic in tests.
@MainActor
public protocol FadeTimerScheduling: AnyObject {
    func schedule(after delay: TimeInterval, handler: @escaping @MainActor () -> Void) -> UUID
    func cancel(_ id: UUID)
}

/// Production scheduler backed by a Swift concurrency task on the MainActor.
@MainActor
public final class TaskFadeTimerScheduler: FadeTimerScheduling {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    public func schedule(after delay: TimeInterval, handler: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.tasks.removeValue(forKey: id)
            handler()
        }
        tasks[id] = task
        return id
    }

    public func cancel(_ id: UUID) {
        tasks.removeValue(forKey: id)?.cancel()
    }

    deinit {
        for task in tasks.values { task.cancel() }
    }
}

/// Controls fade-in/fade-out timing and Raw HID polling eligibility.
///
/// - Any key down makes the overlay visible immediately.
/// - While at least one key is held, no fade timer runs.
/// - When the last key is released (and position adjustment is not forcing the panel),
///   a fade-out timer is scheduled after `delay`.
/// - When the timer fires, the overlay becomes hidden and Raw HID polling stops
///   (including during the visual fade-out animation).
@MainActor
public final class OverlayFadeController {
    public enum Phase: Equatable, Sendable {
        case hidden
        case visible
    }

    private let scheduler: FadeTimerScheduling
    private var timerID: UUID?
    private var pressedKeys: Set<String> = []
    private var manuallyForced = false

    public private(set) var phase: Phase = .hidden {
        didSet {
            if oldValue != phase {
                onChange?(phase == .visible)
            }
        }
    }

    public var delay: TimeInterval
    public var onChange: (@MainActor (Bool) -> Void)?

    public init(delay: TimeInterval = 1.4, scheduler: FadeTimerScheduling = TaskFadeTimerScheduler()) {
        self.delay = delay
        self.scheduler = scheduler
    }

    public var isOverlayVisible: Bool { phase == .visible }

    /// Raw HID polling runs only while the overlay is actively displayed. Once the
    /// fade-out timer fires and phase becomes `.hidden`, polling stops immediately.
    public var shouldPollRawHID: Bool { phase == .visible }

    public var isPressed: Bool { !pressedKeys.isEmpty }

    public var pressedKeyCount: Int { pressedKeys.count }

    public func keyDown(keyID: String) {
        cancelTimer()
        pressedKeys.insert(keyID)
        if phase != .visible {
            phase = .visible
        }
    }

    public func keyUp(keyID: String) {
        pressedKeys.remove(keyID)
        if pressedKeys.isEmpty && !manuallyForced {
            scheduleFadeOut()
        } else {
            cancelTimer()
        }
    }

    /// Used while "表示位置を調整" is ON: keep the panel visible and interactive.
    public func setManuallyForced(_ forced: Bool) {
        manuallyForced = forced
        if forced {
            cancelTimer()
            if phase != .visible { phase = .visible }
        } else if pressedKeys.isEmpty {
            scheduleFadeOut()
        }
    }

    public var isManuallyForced: Bool { manuallyForced }

    public func setDelay(_ newDelay: TimeInterval) {
        delay = max(0.05, newDelay)
    }

    /// Cancels timers and returns to hidden (used on permission loss / teardown).
    public func reset() {
        cancelTimer()
        pressedKeys.removeAll()
        manuallyForced = false
        phase = .hidden
    }

    /// Preview/demo helper: show immediately without a pressed key or timer.
    public func forcePreviewVisible(_ visible: Bool) {
        cancelTimer()
        if visible {
            manuallyForced = true
            phase = .visible
        } else {
            manuallyForced = false
            pressedKeys.removeAll()
            phase = .hidden
        }
    }

    private func scheduleFadeOut() {
        cancelTimer()
        timerID = scheduler.schedule(after: delay) { [weak self] in
            guard let self else { return }
            self.timerID = nil
            if self.pressedKeys.isEmpty && !self.manuallyForced {
                self.phase = .hidden
            }
        }
    }

    private func cancelTimer() {
        if let timerID {
            scheduler.cancel(timerID)
            self.timerID = nil
        }
    }

    public func hasScheduledFadeOut() -> Bool {
        timerID != nil
    }
}
