import Foundation

/// A top-down picture of a green's slope, turned so the putt runs up the picture (ball low, cup
/// high): the TV's mini map, a slope heat map in place of the hole map in the owner's reference.
public struct SlopeMap: Sendable, Equatable {
    public let size: Int
    /// Slope in percent per pixel, row 0 at the top; nil off the green.
    public let percent: [Double?]
    public let metersPerPixel: Double
    let center: Vec2
    let up: Vec2

    /// The whole green, `size`×`size` pixels, with the direction ball → cup pointing up.
    public static func make(green: Green, ball: Vec2, cup: Vec2, size: Int = 96) -> SlopeMap {
        let toCup = cup - ball
        let up = toCup.length > 1e-6 ? toCup.normalized : Vec2(1, 0)
        let right = Vec2(up.y, -up.x)
        // Fit the outline (turned) in the square with a small margin.
        var lo = Vec2(Double.infinity, Double.infinity), hi = Vec2(-Double.infinity, -Double.infinity)
        for p in green.outline + [ball, cup] {
            let q = Vec2(p.dot(right), p.dot(up))
            lo = Vec2(min(lo.x, q.x), min(lo.y, q.y))
            hi = Vec2(max(hi.x, q.x), max(hi.y, q.y))
        }
        let span = max(hi.x - lo.x, hi.y - lo.y, 0.5) * 1.08
        let mid = (lo + hi) * 0.5
        let center = right * mid.x + up * mid.y
        let mpp = span / Double(size)
        var percent: [Double?] = []
        percent.reserveCapacity(size * size)
        let skeleton = SlopeMap(size: size, percent: [], metersPerPixel: mpp, center: center, up: up)
        for j in 0..<size {
            for i in 0..<size {
                let p = skeleton.greenPoint(x: Double(i) + 0.5, y: Double(j) + 0.5)
                percent.append(green.contains(p) ? green.gradient(at: p).length * 100 : nil)
            }
        }
        return SlopeMap(size: size, percent: percent, metersPerPixel: mpp, center: center, up: up)
    }

    var right: Vec2 { Vec2(up.y, -up.x) }

    /// Picture position (pixels, x right, y down) of a green point.
    public func pixel(of p: Vec2) -> (x: Double, y: Double) {
        let d = p - center
        return (Double(size) / 2 + d.dot(right) / metersPerPixel, Double(size) / 2 - d.dot(up) / metersPerPixel)
    }

    /// Green point at a picture position.
    public func greenPoint(x: Double, y: Double) -> Vec2 {
        center + right * ((x - Double(size) / 2) * metersPerPixel) + up * ((Double(size) / 2 - y) * metersPerPixel)
    }
}

/// The slope under the ball, split along the line to the cup and across it.
public struct LieSlope: Sendable, Equatable {
    /// Percent; + uphill toward the cup.
    public var upPercent: Double
    /// Percent; + when the ground is higher on the left, so the ball falls left to right.
    public var leftHighPercent: Double

    public init(green: Green, ball: Vec2, cup: Vec2) {
        let toCup = cup - ball
        let u = toCup.length > 1e-6 ? toCup.normalized : Vec2(1, 0)
        let n = Vec2(-u.y, u.x)
        let g = green.gradient(at: ball)
        upPercent = g.dot(u) * 100
        leftHighPercent = g.dot(n) * 100
    }
}
