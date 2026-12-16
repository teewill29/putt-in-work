import AppKit
import PuttCore

/// What the TV view needs from a renderer (CLAUDE.md: rendering stays behind a protocol so
/// SceneKit can be swapped later). Positions are in the green frame: x toward the hole, y left,
/// meters, start spot at the origin.
@MainActor
protocol GreenRenderer: AnyObject {
    var view: NSView { get }
    /// A fresh hole: ball on the start spot, cup and flag at `targetM`.
    func setUp(targetM: Double, stimpFt: Double)
    /// Rolls the ball along the simulated path in real time, then calls `done`.
    func play(_ putt: DrillPutt, done: @escaping () -> Void)
}
