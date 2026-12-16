import AppKit
import PuttCore

/// What the TV view needs from a renderer (CLAUDE.md: rendering stays behind a protocol so
/// SceneKit can be swapped later). Positions are in the green frame: x, y on the green plane,
/// meters; heights come from the green.
@MainActor
protocol GreenRenderer: AnyObject {
    var view: NSView { get }
    /// Builds the terrain for `green` (skipped when `id` is the one already shown).
    func load(green: Green, id: String)
    /// Ball at rest at `ball`, cup and flag at `cup`, aim marker at `aim`, camera behind the ball.
    func place(ball: Vec2, cup: Vec2, aim: Vec2)
    func setAim(_ aim: Vec2)
    /// The slope grid with dashes flowing downhill (SPEC.md "Look on the TV"), toggled by the golfer.
    var slopeGridVisible: Bool { get set }
    /// A ring around the cup (the climb ladder's zone), or nil for none. Set before `place`.
    var zoneRadiusM: Double? { get set }
    /// Rolls the ball along the simulated path in real time, then calls `done`.
    func play(_ roll: RollResult, done: @escaping () -> Void)
    /// The point on the green under `viewPoint` (in `view`'s coordinates), for click to aim.
    func greenPoint(atViewPoint viewPoint: CGPoint) -> Vec2?
    /// Course select: the hole from the air, pin and ball in view (grid hidden until the next `place`).
    func showOverview(ball: Vec2, cup: Vec2)
    /// A green point's place on screen once the camera settles (overview or play view), as fractions of the view (0,0 = top left).
    func screenPoint(of p: Vec2, aspect: Double) -> CGPoint?
    /// The same for a point `heightM` above the green (the top of the aim pole).
    func screenPoint(of p: Vec2, heightM: Double, aspect: Double) -> CGPoint?
}
