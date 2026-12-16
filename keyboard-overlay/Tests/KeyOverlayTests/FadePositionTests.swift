import CoreGraphics
import XCTest
@testable import KeyOverlayCore

@MainActor
final class FadePositionTests: XCTestCase {
    // MARK: - Fade controller

    func testFadeInOnKeyDownAndFadeOutAfterReleasedDelay() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        var visibilityChanges: [Bool] = []
        controller.onChange = { visibilityChanges.append($0) }

        XCTAssertEqual(controller.phase, .hidden)
        XCTAssertFalse(controller.isOverlayVisible)
        XCTAssertFalse(controller.shouldPollRawHID)

        controller.keyDown(keyID: "a")
        XCTAssertEqual(controller.phase, .visible)
        XCTAssertTrue(controller.isOverlayVisible)
        XCTAssertTrue(controller.shouldPollRawHID)
        XCTAssertEqual(scheduler.pendingCount, 0, "no fade timer while a key is held")

        controller.keyUp(keyID: "a")
        XCTAssertEqual(controller.phase, .visible, "still visible until the delay elapses")
        XCTAssertTrue(controller.shouldPollRawHID)
        XCTAssertEqual(scheduler.pendingCount, 1)
        XCTAssertEqual(scheduler.scheduledDelays, [1.4])
        XCTAssertTrue(controller.hasScheduledFadeOut())

        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .hidden)
        XCTAssertFalse(controller.isOverlayVisible)
        XCTAssertFalse(controller.shouldPollRawHID, "polling must stop when fade-out starts")
        XCTAssertEqual(visibilityChanges, [true, false])
        XCTAssertFalse(controller.hasScheduledFadeOut())
    }

    func testKeyDownDuringFadeTimerCancelsFadeOut() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        controller.keyDown(keyID: "a")
        controller.keyUp(keyID: "a")
        XCTAssertEqual(scheduler.pendingCount, 1)

        controller.keyDown(keyID: "b")
        XCTAssertEqual(scheduler.pendingCount, 0)
        XCTAssertEqual(scheduler.cancelledCount, 1)
        XCTAssertEqual(controller.phase, .visible)
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .visible)
        controller.keyUp(keyID: "b")
        XCTAssertEqual(scheduler.pendingCount, 1)
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .hidden)
    }

    func testVisibilityStaysUntilAllHeldKeysReleased() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        controller.keyDown(keyID: "a")
        controller.keyDown(keyID: "b")
        controller.keyUp(keyID: "a")
        XCTAssertEqual(scheduler.pendingCount, 0, "b is still held")
        XCTAssertEqual(controller.pressedKeyCount, 1)
        XCTAssertEqual(controller.phase, .visible)

        controller.keyDown(keyID: "a")
        controller.keyUp(keyID: "b")
        XCTAssertEqual(scheduler.pendingCount, 0)
        controller.keyUp(keyID: "a")
        XCTAssertEqual(scheduler.pendingCount, 1)
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .hidden)
    }

    func testFadeOutDelayIsConfigurable() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        controller.setDelay(2.75)
        controller.keyDown(keyID: "a")
        controller.keyUp(keyID: "a")
        XCTAssertEqual(scheduler.scheduledDelays, [2.75])
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .hidden)
        controller.setDelay(-5)
        XCTAssertGreaterThan(controller.delay, 0)
    }

    func testPositionAdjustmentForceVisiblePreventsFadeOut() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        controller.setManuallyForced(true)
        XCTAssertEqual(controller.phase, .visible)
        XCTAssertTrue(controller.isManuallyForced)
        controller.keyDown(keyID: "a")
        controller.keyUp(keyID: "a")
        XCTAssertEqual(scheduler.pendingCount, 0)
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .visible)

        controller.setManuallyForced(false)
        XCTAssertEqual(scheduler.pendingCount, 1)
        scheduler.fireAll()
        XCTAssertEqual(controller.phase, .hidden)
    }

    func testResetAndPreviewForceVisible() {
        let scheduler = ManualFadeScheduler()
        let controller = OverlayFadeController(delay: 1.4, scheduler: scheduler)
        controller.keyDown(keyID: "a")
        controller.keyUp(keyID: "a")
        controller.reset()
        XCTAssertEqual(controller.phase, .hidden)
        XCTAssertEqual(controller.pressedKeyCount, 0)
        XCTAssertEqual(scheduler.pendingCount, 0)
        XCTAssertFalse(controller.isManuallyForced)

        controller.forcePreviewVisible(true)
        XCTAssertEqual(controller.phase, .visible)
        XCTAssertTrue(controller.isManuallyForced)
        controller.keyDown(keyID: "x")
        controller.keyUp(keyID: "x")
        XCTAssertEqual(scheduler.pendingCount, 0)
        controller.forcePreviewVisible(false)
        XCTAssertEqual(controller.phase, .hidden)
        XCTAssertFalse(controller.isManuallyForced)
    }

    // MARK: - Position persistence

    private var mainScreen: PanelScreenBounds {
        PanelScreenBounds(
            id: "main-display",
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 80, width: 1512, height: 875),
            isMain: true
        )
    }

    private var secondScreen: PanelScreenBounds {
        PanelScreenBounds(
            id: "second-display",
            frame: CGRect(x: 1512, y: 0, width: 1280, height: 800),
            visibleFrame: CGRect(x: 1512, y: 0, width: 1280, height: 775),
            isMain: false
        )
    }

    func testDefaultPositionIsBottomCenterOfMainScreen() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let size = CGSize(width: 720, height: 300)
        let origin = store.defaultOrigin(contentSize: size, screen: mainScreen)
        XCTAssertEqual(origin.x, 756 - 360, accuracy: 0.001)
        XCTAssertEqual(origin.y, 80 + 44, accuracy: 0.001)
        XCTAssertFalse(store.hasStoredPosition)

        let restored = store.restoredOrigin(contentSize: size, screens: [mainScreen], mainScreen: mainScreen)
        XCTAssertEqual(restored.origin.x, origin.x, accuracy: 0.001)
        XCTAssertEqual(restored.origin.y, origin.y, accuracy: 0.001)
        XCTAssertEqual(restored.screenID, "main-display")
    }

    func testPersistAndRestoreAfterLock() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let size = CGSize(width: 700, height: 280)

        // Simulates position adjustment ON → drag → OFF (persist at lock).
        let dragged = CGPoint(x: 1600, y: 120)
        store.persist(origin: dragged, screenID: "second-display")
        XCTAssertTrue(store.hasStoredPosition)

        // A fresh store (next launch) restores the persisted origin on that screen.
        let relaunched = PanelPositionStore(defaults: defaults)
        let restored = relaunched.restoredOrigin(
            contentSize: size,
            screens: [mainScreen, secondScreen],
            mainScreen: mainScreen
        )
        XCTAssertEqual(restored.origin.x, dragged.x, accuracy: 0.001)
        XCTAssertEqual(restored.origin.y, dragged.y, accuracy: 0.001)
        XCTAssertEqual(restored.screenID, "second-display")
    }

    func testRestoredPositionFallsBackToMainWhenSavedScreenIsGone() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let size = CGSize(width: 700, height: 280)
        store.persist(origin: CGPoint(x: 1700, y: 100), screenID: "second-display")

        let restored = store.restoredOrigin(contentSize: size, screens: [mainScreen], mainScreen: mainScreen)
        XCTAssertEqual(restored.screenID, "main-display")
        // Clamped inside the main screen's visibleFrame (maxX 1512 - 700 = 812).
        XCTAssertEqual(restored.origin.x, 812, accuracy: 0.001)
        XCTAssertEqual(restored.origin.y, 100, accuracy: 0.001)
    }

    func testOffscreenAndOversizedPositionsAreClampedToVisibleFrame() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let visible = CGRect(x: 100, y: 50, width: 800, height: 500)
        let size = CGSize(width: 300, height: 200)

        let negative = store.clamp(origin: CGPoint(x: -500, y: -400), contentSize: size, to: visible)
        XCTAssertEqual(negative.x, 100, accuracy: 0.001)
        XCTAssertEqual(negative.y, 50, accuracy: 0.001)

        let farRight = store.clamp(origin: CGPoint(x: 5000, y: 5000), contentSize: size, to: visible)
        XCTAssertEqual(farRight.x, 600, accuracy: 0.001) // 100 + 800 - 300
        XCTAssertEqual(farRight.y, 350, accuracy: 0.001) // 50 + 500 - 200

        let oversized = store.clamp(origin: CGPoint(x: 300, y: 300), contentSize: CGSize(width: 900, height: 600), to: visible)
        XCTAssertEqual(oversized.x, 100, accuracy: 0.001)
        XCTAssertEqual(oversized.y, 50, accuracy: 0.001)
    }

    func testSavedOriginIsClampedWhenContentSizeChanges() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        store.persist(origin: CGPoint(x: 800, y: 90), screenID: "main-display")
        let restored = store.restoredOrigin(
            contentSize: CGSize(width: 800, height: 300),
            screens: [mainScreen],
            mainScreen: mainScreen
        )
        // 1512 - 800 = 712 max X, so x=800 is clamped to 712.
        XCTAssertEqual(restored.origin.x, 712, accuracy: 0.001)
        XCTAssertEqual(restored.origin.y, 90, accuracy: 0.001)
    }

    func testResetReturnsToDefaultBottomCenter() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let size = CGSize(width: 720, height: 300)
        store.persist(origin: CGPoint(x: 1500, y: 600), screenID: "second-display")
        store.reset()
        XCTAssertFalse(store.hasStoredPosition)
        XCTAssertNil(defaults.object(forKey: SettingsKey.positionX))
        XCTAssertNil(defaults.object(forKey: SettingsKey.positionScreenID))
        let restored = store.restoredOrigin(contentSize: size, screens: [mainScreen, secondScreen], mainScreen: mainScreen)
        XCTAssertEqual(restored.origin.x, 396, accuracy: 0.001)
        XCTAssertEqual(restored.origin.y, 124, accuracy: 0.001)
        XCTAssertEqual(restored.screenID, "main-display")
    }

    func testScreenContainingPointUsesCenterAndNearestFallback() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PanelPositionStore(defaults: defaults)
        let screens = [mainScreen, secondScreen]
        XCTAssertEqual(
            store.screen(containing: CGPoint(x: 100, y: 100), in: screens, mainScreen: mainScreen).id,
            "main-display"
        )
        XCTAssertEqual(
            store.screen(containing: CGPoint(x: 2000, y: 200), in: screens, mainScreen: mainScreen).id,
            "second-display"
        )
        XCTAssertEqual(
            store.screen(containing: CGPoint(x: 1450, y: 300), in: screens, mainScreen: mainScreen).id,
            "main-display"
        )
    }
}
