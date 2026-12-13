import Foundation

/// Statistics over a run of real frame timestamps (CLAUDE.md rule 2: never assume spacing).
public struct FrameTimingStats: Equatable, Sendable {
    /// Frames seen.
    public var frameCount: Int
    /// Median interval between consecutive frames, seconds.
    public var medianIntervalSec: Double
    /// Frame rate from the median interval (robust to occasional gaps).
    public var medianFps: Double
    /// Frame rate actually delivered: (frames − 1) / elapsed time.
    public var deliveredFps: Double
    /// Standard deviation of intervals, seconds.
    public var intervalJitterSec: Double
    /// Missing frames inferred from gaps: a gap of ~k median intervals counts k − 1.
    public var inferredDrops: Int
    /// Gaps longer than 1.5 median intervals.
    public var gapCount: Int
    /// Timestamps that went backwards or repeated.
    public var nonIncreasingCount: Int

    /// Analyze timestamps in delivery order. Returns nil with fewer than 3 frames.
    public static func analyze(_ timestampsSec: [Double]) -> FrameTimingStats? {
        guard timestampsSec.count >= 3 else { return nil }
        var intervals: [Double] = []
        intervals.reserveCapacity(timestampsSec.count - 1)
        var nonIncreasing = 0
        for (a, b) in zip(timestampsSec, timestampsSec.dropFirst()) {
            let d = b - a
            if d <= 0 { nonIncreasing += 1 } else { intervals.append(d) }
        }
        guard intervals.count >= 2 else { return nil }
        let sorted = intervals.sorted()
        let mid = sorted.count / 2
        let median = sorted.count % 2 == 1 ? sorted[mid] : 0.5 * (sorted[mid - 1] + sorted[mid])
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        let variance = intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)

        var drops = 0, gaps = 0
        for d in intervals where d > 1.5 * median {
            gaps += 1
            drops += max(1, Int((d / median).rounded()) - 1)
        }
        let elapsed = (timestampsSec.max() ?? 0) - (timestampsSec.min() ?? 0)
        return FrameTimingStats(
            frameCount: timestampsSec.count,
            medianIntervalSec: median,
            medianFps: 1 / median,
            deliveredFps: elapsed > 0 ? Double(timestampsSec.count - 1) / elapsed : 0,
            intervalJitterSec: variance.squareRoot(),
            inferredDrops: drops,
            gapCount: gaps,
            nonIncreasingCount: nonIncreasing
        )
    }
}

/// Rolling timing monitor for a live source: feed every delivered frame's timestamp, and
/// every drop the capture API reports. Not thread-safe: use from one queue.
public struct FrameTimingMonitor: Sendable {
    public let windowSize: Int
    public private(set) var totalFrames = 0
    /// Drops reported by the capture API (AVCaptureVideoDataOutput didDrop).
    public private(set) var reportedDrops = 0
    private var window: [Double] = []

    public init(windowSize: Int = 120) {
        precondition(windowSize >= 3)
        self.windowSize = windowSize
    }

    public mutating func frameDelivered(timestampSec: Double) {
        totalFrames += 1
        window.append(timestampSec)
        if window.count > windowSize { window.removeFirst(window.count - windowSize) }
    }

    public mutating func frameDropped() { reportedDrops += 1 }

    public mutating func reset() {
        totalFrames = 0
        reportedDrops = 0
        window.removeAll()
    }

    /// Stats over the most recent `windowSize` frames.
    public var recent: FrameTimingStats? { FrameTimingStats.analyze(window) }
}

/// The test screen's stopwatch check (TRACKING.md §4): film a millisecond stopwatch, read it
/// on two or more frames, and compare elapsed stopwatch time with elapsed frame timestamps.
public enum StopwatchTimingCheck {
    public struct Result: Equatable, Sendable {
        /// (frame elapsed − stopwatch elapsed) / stopwatch elapsed, from a least-squares fit.
        public var scaleError: Double
        /// Largest single-reading residual after the fit, seconds (reading mistakes show here).
        public var worstResidualSec: Double
        public var passed: Bool
    }

    /// Pairs of (frame timestamp, stopwatch reading), seconds. Needs ≥ 2 pairs spanning ≥ 5 s.
    /// Pass = scale error within 1%.
    public static func evaluate(_ pairs: [(frameSec: Double, stopwatchSec: Double)], tolerance: Double = 0.01) -> Result? {
        guard pairs.count >= 2 else { return nil }
        let n = Double(pairs.count)
        let mx = pairs.map(\.stopwatchSec).reduce(0, +) / n
        let my = pairs.map(\.frameSec).reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for p in pairs {
            sxx += (p.stopwatchSec - mx) * (p.stopwatchSec - mx)
            sxy += (p.stopwatchSec - mx) * (p.frameSec - my)
        }
        let span = (pairs.map(\.stopwatchSec).max() ?? 0) - (pairs.map(\.stopwatchSec).min() ?? 0)
        guard sxx > 0, span >= 5 else { return nil }
        let slope = sxy / sxx
        let intercept = my - slope * mx
        let worst = pairs.map { abs($0.frameSec - (intercept + slope * $0.stopwatchSec)) }.max() ?? 0
        let err = slope - 1
        return Result(scaleError: err, worstResidualSec: worst, passed: abs(err) <= tolerance)
    }
}
