import XCTest
@testable import KeyOverlayCore

final class CornixSourceClassifierTests: XCTestCase {
    func testBaselineAndReportDeltaClassifyCornixThenMagic() {
        var classifier = CornixKeyboardSourceClassifier(attributionWindow: 0.02)
        classifier.resetBaseline(sample: CornixReportCounterSample(serviceID: 1, reportCount: 100))

        // No report since baseline → another keyboard.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 100), now: 1.0),
            .magic
        )
        XCTAssertEqual(classifier.lastDelta, 0)

        // One new Cornix report → Cornix.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 101), now: 1.05),
            .cornix
        )
        XCTAssertEqual(classifier.lastDelta, 1)

        // A second virtual event from the same physical report within the tiny
        // attribution window stays Cornix.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 101), now: 1.06),
            .cornix
        )
        XCTAssertEqual(classifier.lastDelta, 0)

        // After the window with no counter change → Magic.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 101), now: 1.10),
            .magic
        )

        // Simultaneous jump of >1 report is still Cornix.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 103), now: 1.20),
            .cornix
        )
        XCTAssertEqual(classifier.lastDelta, 2)
    }

    func testMissingCounterIsUnknownAndCounterResetHandled() {
        var classifier = CornixKeyboardSourceClassifier()
        classifier.resetBaseline(sample: CornixReportCounterSample(serviceID: 1, reportCount: 50))
        XCTAssertEqual(classifier.classify(sample: nil, now: 1.0), .unknown)

        // Counter drops without a new service id: do not invent a Cornix press.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 0), now: 1.1),
            .magic
        )
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 1, reportCount: 0), now: 1.2),
            .magic
        )
    }

    func testNewServiceReconnectWithNonZeroCountClassifiesCornix() {
        var classifier = CornixKeyboardSourceClassifier()
        classifier.resetBaseline(sample: CornixReportCounterSample(serviceID: 10, reportCount: 200))

        // Reconnected device (new registry id) with 0 reports so far → Magic.
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 11, reportCount: 0), now: 2.0),
            .magic
        )
        XCTAssertEqual(
            classifier.classify(sample: CornixReportCounterSample(serviceID: 11, reportCount: 1), now: 2.1),
            .cornix
        )

        // Reconnected and the very first observed event already has a report.
        var classifier2 = CornixKeyboardSourceClassifier()
        classifier2.resetBaseline(sample: nil)
        XCTAssertEqual(
            classifier2.classify(sample: CornixReportCounterSample(serviceID: 12, reportCount: 1), now: 3.0),
            .cornix
        )
    }
}
