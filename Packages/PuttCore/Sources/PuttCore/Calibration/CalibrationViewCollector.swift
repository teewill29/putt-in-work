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
        /// Corner movement between consecutive detections that still counts as "held still".
        public var stillMaxMovePx: Double = 2.0
        /// How long the board must be held still before a view is taken.
        public var stillHoldSec: Double = 0.4
        /// A longer gap between detections restarts the hold (frames were skipped or lost).
        public var maxGapSec: Double = 0.5
        /// A new view must move an outer corner by at least this fraction of the image width
        /// from every view already taken (unless it reaches a new coverage cell).
        public var noveltyFraction: Double = 0.04
        public var gridCols: Int = 8
        public var gridRows: Int = 5
        public var minViews: Int = 15
        public var targetViews: Int = 40
        public var minCoverage: Double = 0.85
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
        case ready
    }

    public let width: Int
    public let height: Int
    public let board: CheckerboardSpec
    public let config: Config
    public private(set) var views: [[Vec2]] = []
    public private(set) var coveredCells: [Bool]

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
        return .ready
    }

    public var isFull: Bool { views.count >= config.targetViews && coverage >= config.minCoverage }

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
            stillSince = nil
            capturedThisHold = false
            return .noBoard
        }
        defer { last = (corners, t) }
        guard let prev = last, t > prev.t, t - prev.t <= config.maxGapSec,
              Self.maxMove(prev.corners, corners) <= config.stillMaxMovePx else {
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

    /// Largest corner movement between two detections, under the better numbering order.
    static func maxMove(_ a: [Vec2], _ b: [Vec2]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        let fwd = zip(a, b).map { ($0 - $1).length }.max()!
        let rev = zip(a, b.reversed()).map { ($0 - $1).length }.max()!
        return min(fwd, rev)
    }
}
