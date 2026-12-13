import Foundation

/// What the roll simulator needs to know about the ground at a point.
/// Phase 1 uses `FlatSurface`. Phase 2 adds a height-map green conforming to this.
public protocol Surface: Sendable {
    /// Rolling resistance at `p`, m/s² (e.g. fringe is higher than green).
    func rollingResistanceMps2(at p: Vec2) -> Double
    /// Height gradient ∇h at `p` (dimensionless, m per m).
    func gradient(at p: Vec2) -> Vec2
}

/// A flat surface with one rolling resistance everywhere.
public struct FlatSurface: Surface {
    public let rollingResistanceMps2: Double

    public init(rollingResistanceMps2: Double) {
        precondition(rollingResistanceMps2 > 0, "rolling resistance must be positive")
        self.rollingResistanceMps2 = rollingResistanceMps2
    }

    public init(stimpFt: Double) {
        self.init(rollingResistanceMps2: GreenSpeed.rollingResistanceMps2(stimpFt: stimpFt))
    }

    public func rollingResistanceMps2(at p: Vec2) -> Double { rollingResistanceMps2 }
    public func gradient(at p: Vec2) -> Vec2 { .zero }
}
