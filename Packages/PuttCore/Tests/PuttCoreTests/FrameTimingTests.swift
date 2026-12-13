import XCTest
@testable import PuttCore

final class FrameTimingStatsTests: XCTestCase {
    func testSteady60() {
        let ts = (0..<120).map { Double($0) / 59.94 }
        let s = try! XCTUnwrap(FrameTimingStats.analyze(ts))
        XCTAssertEqual(s.medianFps, 59.94, accuracy: 1e-6)
        XCTAssertEqual(s.deliveredFps, 59.94, accuracy: 1e-6)
        XCTAssertEqual(s.inferredDrops, 0)
        XCTAssertEqual(s.gapCount, 0)
        XCTAssertEqual(s.intervalJitterSec, 0, accuracy: 1e-12)
    }

    func testInfersDroppedFrames() {
        // 30 fps with frame 10 missing (one gap of 2) and frames 20–22 missing (one gap of 4).
        let missing: Set<Int> = [10, 20, 21, 22]
        let ts = (0..<60).filter { !missing.contains($0) }.map { Double($0) / 30 }
        let s = try! XCTUnwrap(FrameTimingStats.analyze(ts))
        XCTAssertEqual(s.medianFps, 30, accuracy: 1e-9)
        XCTAssertEqual(s.gapCount, 2)
        XCTAssertEqual(s.inferredDrops, 4)
        XCTAssertEqual(s.deliveredFps, Double(ts.count - 1) / (59.0 / 30), accuracy: 1e-9)
        XCTAssertLessThan(s.deliveredFps, s.medianFps)
    }

    func testJitterDoesNotCountAsDrops() {
        var rng = SystemRandomNumberGenerator()
        let ts = (0..<200).map { Double($0) / 60 + Double.random(in: -0.002...0.002, using: &rng) }
        let s = try! XCTUnwrap(FrameTimingStats.analyze(ts))
        XCTAssertEqual(s.inferredDrops, 0)
        XCTAssertEqual(s.medianFps, 60, accuracy: 1.5)
        XCTAssertGreaterThan(s.intervalJitterSec, 0)
    }

    func testNonIncreasingAndTooFew() {
        XCTAssertNil(FrameTimingStats.analyze([0, 1]))
        let s = try! XCTUnwrap(FrameTimingStats.analyze([0, 0.1, 0.1, 0.2, 0.15, 0.3]))
        XCTAssertEqual(s.nonIncreasingCount, 2)
    }
}

final class FrameTimingMonitorTests: XCTestCase {
    func testWindowAndCounters() {
        var m = FrameTimingMonitor(windowSize: 30)
        for i in 0..<100 { m.frameDelivered(timestampSec: Double(i) / 30) }
        m.frameDropped()
        XCTAssertEqual(m.totalFrames, 100)
        XCTAssertEqual(m.reportedDrops, 1)
        XCTAssertEqual(m.recent?.frameCount, 30)
        XCTAssertEqual(m.recent?.medianFps ?? 0, 30, accuracy: 1e-9)
        m.reset()
        XCTAssertEqual(m.totalFrames, 0)
        XCTAssertNil(m.recent)
    }
}

final class StopwatchTimingCheckTests: XCTestCase {
    func testExactClockPasses() {
        let pairs = [(frameSec: 100.0, stopwatchSec: 3.215), (frameSec: 105.0, stopwatchSec: 8.215), (frameSec: 110.0, stopwatchSec: 13.215)]
        let r = try! XCTUnwrap(StopwatchTimingCheck.evaluate(pairs))
        XCTAssertEqual(r.scaleError, 0, accuracy: 1e-12)
        XCTAssertTrue(r.passed)
    }

    func testTwoPercentSlowFails() {
        // Frame clock runs 2% fast relative to the stopwatch.
        let pairs = [(frameSec: 0.0, stopwatchSec: 0.0), (frameSec: 10.2, stopwatchSec: 10.0)]
        let r = try! XCTUnwrap(StopwatchTimingCheck.evaluate(pairs))
        XCTAssertEqual(r.scaleError, 0.02, accuracy: 1e-9)
        XCTAssertFalse(r.passed)
    }

    func testReadingMistakeShowsInResidual() {
        let pairs = [(frameSec: 0.0, stopwatchSec: 0.0), (frameSec: 5.0, stopwatchSec: 5.0), (frameSec: 10.0, stopwatchSec: 10.1)]
        let r = try! XCTUnwrap(StopwatchTimingCheck.evaluate(pairs))
        XCTAssertGreaterThan(r.worstResidualSec, 0.02)
    }

    func testNeedsSpan() {
        XCTAssertNil(StopwatchTimingCheck.evaluate([(frameSec: 0, stopwatchSec: 0), (frameSec: 2, stopwatchSec: 2)]))
        XCTAssertNil(StopwatchTimingCheck.evaluate([(frameSec: 0, stopwatchSec: 0)]))
    }
}
