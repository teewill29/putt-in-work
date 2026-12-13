import Foundation

/// Decides which live checkerboard detections become calibration views.
///
/// Live flow: the app runs the quick detector on recent frames and calls `observe`. When the
/// board has been held still long enough and it shows something new, `observe` returns
/// `.capture`; the app then runs the accurate detector on that frame and calls `accept`.
///
/// Corners are pixel positions, `board.cornerCount` of them, in detector order. The detector may
/// number from either end of the board, so comparisons try both orders.
public struct CalibrationViewCollector: Sendable {
    public struct Config: Equatable, Sendable {
        /// "Held still": mean corner speed between consecutive detections at most this. At
        /// 12 px/s a 1/60 s exposure smears a corner by 0.2 px.
        public var stillMaxSpeedPxPerSec: Double = 12
        /// Mean corner movement always allowed between two detections (detector noise, and the
        /// hand tremor of a board held close to the camera).
        public var stillNoiseFloorPx: Double = 1.5
        /// How long the board must be held still before a view is taken.
        public var stillHoldSec: Double = 0.25
        /// A longer gap between detections restarts the hold (frames were skipped or lost).
        /// Detection on a slow Mac can take several hundred milliseconds per frame.
        public var maxGapSec: Double = 1.0
        /// A new view must move an outer corner by at least this fraction of the image width
        /// from every view already taken (unless it reaches a new coverage cell).
        public var noveltyFraction: Double = 0.04
        public var gridCols: Int = 8
        public var gridRows: Int = 5
        public var minViews: Int = 15
        public var targetViews: Int = 40
        public var minCoverage: Double = 0.85
        /// A view counts as tilted about an axis when one board edge looks at least this much
        /// longer than the opposite one (log ratio; 0.05 ≈ 5 %). Checked in calib_smoke: views
        /// that just pass this pin the focal length; flat ones (≈ 0.01) don't.
        public var tiltCue: Double = 0.05
        /// Tilted views needed about each of the board's two axes. Without them the focal length
        /// is not determined: it trades off against distance while the fit error stays tiny.
        public var minTiltedViewsPerAxis: Int = 3
        public init() {}
    }

    public enum Observation: Equatable, Sendable {
        case noBoard
        case moving
        /// Held still; `progress` 0…1 toward capture.
        case holding(progress: Double)
        /// Still, but too close to a view already taken. Move or tilt the board.
        case alreadyHave
        /// Take this frame: run accurate detection on it and call `accept`.
        case capture
        /// Enough views and coverage were collected.
        case full
    }

    public enum Status: Equatable, Sendable {
        case needViews(have: Int, need: Int)
        case needCoverage(coverage: Double)
        /// Tilted views so far about each axis (left–right, top–bottom), and how many are needed.
        case needTilt(leftRight: Int, topBottom: Int, need: Int)
        case ready
    }

    public let width: Int
    public let height: Int
    public let board: CheckerboardSpec
    public let config: Config
    public private(set) var views: [[Vec2]] = []
    public private(set) var coveredCells: [Bool]

    /// Mean corner speed between the last two detections, for the TV's status line.
    public private(set) var lastMotionPxPerSec: Double?

    private var last: (corners: [Vec2], t: Double)?
    private var stillSince: Double?
    private var capturedThisHold = false

    public init(width: Int, height: Int, board: CheckerboardSpec, config: Config = Config()) {
        self.width = width
        self.height = height
        self.board = board
        self.config = config
        coveredCells = Array(repeating: false, count: config.gridCols * config.gridRows)
    }

    public var coverage: Double {
        Double(coveredCells.filter { $0 }.count) / Double(max(1, coveredCells.count))
    }

    public var status: Status {
        if views.count < config.minViews { return .needViews(have: views.count, need: config.minViews) }
        if coverage < config.minCoverage { return .needCoverage(coverage: coverage) }
        let (lr, tb) = tiltedViewCounts
        if lr < config.minTiltedViewsPerAxis || tb < config.minTiltedViewsPerAxis {
            return .needTilt(leftRight: lr, topBottom: tb, need: config.minTiltedViewsPerAxis)
        }
        return .ready
    }

    /// Views tilted about each board axis (left–right foreshortening, top–bottom).
    public var tiltedViewCounts: (leftRight: Int, topBottom: Int) {
        var lr = 0, tb = 0
        for v in views {
            let (a, b) = tilt(v)
            if abs(a) >= config.tiltCue { lr += 1 }
            if abs(b) >= config.tiltCue { tb += 1 }
        }
        return (lr, tb)
    }

    /// Foreshortening of a view: log of first-column edge length over last-column edge length,
    /// and of first-row edge over last-row edge. Zero for a board facing the camera squarely.
    /// Needs no lens model.
    public func tilt(_ c: [Vec2]) -> (leftRight: Double, topBottom: Double) {
        let n = board.cornerCount, cols = board.cols
        guard c.count == n else { return (0, 0) }
        let firstCol = (c[n - cols] - c[0]).length, lastCol = (c[n - 1] - c[cols - 1]).length
        let firstRow = (c[cols - 1] - c[0]).length, lastRow = (c[n - 1] - c[n - cols]).length
        guard firstCol > 0, lastCol > 0, firstRow > 0, lastRow > 0 else { return (0, 0) }
        return (log(firstCol / lastCol), log(firstRow / lastRow))
    }

    /// Full = enough views and nothing else missing; stop collecting.
    public var isFull: Bool { views.count >= config.targetViews && status == .ready }

    /// Grid cell index for a pixel, or nil outside the image.
    public func cell(of p: Vec2) -> Int? {
        guard p.x >= -0.5, p.y >= -0.5, p.x < Double(width) - 0.5, p.y < Double(height) - 0.5 else { return nil }
        let c = min(config.gridCols - 1, Int((p.x + 0.5) / Double(width) * Double(config.gridCols)))
        let r = min(config.gridRows - 1, Int((p.y + 0.5) / Double(height) * Double(config.gridRows)))
        return r * config.gridCols + c
    }

    public mutating func observe(corners: [Vec2]?, timestampSec t: Double) -> Observation {
        guard let corners, corners.count == board.cornerCount else {
            last = nil
            lastMotionPxPerSec = nil
            stillSince = nil
            capturedThisHold = false
            return .noBoard
        }
        defer { last = (corners, t) }
        let move = last.map { Self.meanMove($0.corners, corners) }
        lastMotionPxPerSec = last.flatMap { prev in move.map { t > prev.t ? $0 / (t - prev.t) : .infinity } }
        guard let prev = last, let move, t > prev.t, t - prev.t <= config.maxGapSec,
              move <= max(config.stillNoiseFloorPx, config.stillMaxSpeedPxPerSec * (t - prev.t)) else {
            stillSince = nil
            capturedThisHold = false
            return .moving
        }
        let since = stillSince ?? prev.t
        stillSince = since
        if isFull { return .full }
        if capturedThisHold { return .alreadyHave }
        let held = t - since
        guard held >= config.stillHoldSec else { return .holding(progress: max(0, min(1, held / config.stillHoldSec))) }
        guard isNovel(corners) else { return .alreadyHave }
        return .capture
    }

    /// Adds an accurately detected view if it's still new. Returns whether it was added.
    @discardableResult
    public mutating func accept(_ corners: [Vec2]) -> Bool {
        capturedThisHold = true
        guard corners.count == board.cornerCount, !isFull, isNovel(corners) else { return false }
        views.append(corners)
        for p in corners { if let c = cell(of: p) { coveredCells[c] = true } }
        return true
    }

    public mutating func removeAll() {
        views = []
        coveredCells = Array(repeating: false, count: coveredCells.count)
        last = nil
        stillSince = nil
        capturedThisHold = false
    }

    func isNovel(_ corners: [Vec2]) -> Bool {
        if corners.contains(where: { cell(of: $0).map { !coveredCells[$0] } ?? false }) { return true }
        // A tilted view about an axis that still needs tilt is always welcome.
        let (lr, tb) = tiltedViewCounts, (a, b) = tilt(corners)
        if (abs(a) >= config.tiltCue && lr < config.minTiltedViewsPerAxis)
            || (abs(b) >= config.tiltCue && tb < config.minTiltedViewsPerAxis) {
            // Still not a near-copy of a view already taken (that adds weight, not information).
            let minMove = config.noveltyFraction * Double(width) / 2
            return views.allSatisfy { Self.outerDistance(outer(corners), outer($0)) >= minMove }
        }
        let minMove = config.noveltyFraction * Double(width)
        let o = outer(corners)
        return views.allSatisfy { Self.outerDistance(o, outer($0)) >= minMove }
    }

    /// The four outer corners, in detector order.
    func outer(_ c: [Vec2]) -> [Vec2] {
        let n = board.cornerCount, cols = board.cols
        return [c[0], c[cols - 1], c[n - cols], c[n - 1]]
    }

    /// Largest outer-corner distance, under the better of the two numbering orders.
    static func outerDistance(_ a: [Vec2], _ b: [Vec2]) -> Double {
        let fwd = zip(a, b).map { ($0 - $1).length }.max() ?? .infinity
        let rev = zip(a, b.reversed()).map { ($0 - $1).length }.max() ?? .infinity
        return min(fwd, rev)
    }

    /// Mean corner movement between two detections, under the better numbering order.
    static func meanMove(_ a: [Vec2], _ b: [Vec2]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        let fwd = zip(a, b).map { ($0 - $1).length }.reduce(0, +)
        let rev = zip(a, b.reversed()).map { ($0 - $1).length }.reduce(0, +)
        return min(fwd, rev) / Double(a.count)
    }
}
