import Foundation

// Deliberately self-contained: PuttFixtures shares no math with PuttCore, so a bug in the
// tracker's camera model can't be mirrored here and pass its own tests.

public struct Vec3: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    public var length: Double { dot(self).squareRoot() }
    public var normalized: Vec3 { self * (1 / length) }
}

/// Row-major 3×3 matrix.
public struct Mat3: Equatable, Codable, Sendable {
    public var m: [Double]  // 9 values, row-major

    public init(rows m: [Double]) {
        precondition(m.count == 9)
        self.m = m
    }

    public static let identity = Mat3(rows: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    public func apply(_ v: Vec3) -> Vec3 {
        Vec3(m[0] * v.x + m[1] * v.y + m[2] * v.z,
             m[3] * v.x + m[4] * v.y + m[5] * v.z,
             m[6] * v.x + m[7] * v.y + m[8] * v.z)
    }

    public var transposed: Mat3 { Mat3(rows: [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]) }

    public static func * (a: Mat3, b: Mat3) -> Mat3 {
        var r = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { r[i * 3 + j] += a.m[i * 3 + k] * b.m[k * 3 + j] } } }
        return Mat3(rows: r)
    }

    public static func rotX(_ a: Double) -> Mat3 { Mat3(rows: [1, 0, 0, 0, cos(a), -sin(a), 0, sin(a), cos(a)]) }
    public static func rotY(_ a: Double) -> Mat3 { Mat3(rows: [cos(a), 0, sin(a), 0, 1, 0, -sin(a), 0, cos(a)]) }
    public static func rotZ(_ a: Double) -> Mat3 { Mat3(rows: [cos(a), -sin(a), 0, sin(a), cos(a), 0, 0, 0, 1]) }
}

/// SplitMix64: small, fast, seedable, identical on every platform.
public struct FixtureRNG: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    public mutating func uniform() -> Double { Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0) }

    /// Standard normal (Box–Muller).
    public mutating func gaussian() -> Double {
        let u1 = max(uniform(), 1e-300)
        let u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

/// Stateless hash noise in [0, 1) for a 2D integer lattice point.
func latticeHash(_ x: Int, _ y: Int, _ seed: UInt64) -> Double {
    var h = UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15
    h ^= UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F
    h ^= seed &* 0x1656_67B1_9E37_79F9
    h = (h ^ (h >> 33)) &* 0xFF51_AFD7_ED55_8CCD
    h = (h ^ (h >> 33)) &* 0xC4CE_B9FE_1A85_EC53
    h ^= h >> 33
    return Double(h >> 11) * (1.0 / 9_007_199_254_740_992.0)
}

/// Smooth value noise in [0, 1) with features about `scale` units across.
func valueNoise(_ x: Double, _ y: Double, scale: Double, seed: UInt64) -> Double {
    let fx = x / scale, fy = y / scale
    let x0 = Int(floor(fx)), y0 = Int(floor(fy))
    let tx = fx - Double(x0), ty = fy - Double(y0)
    let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
    let a = latticeHash(x0, y0, seed), b = latticeHash(x0 + 1, y0, seed)
    let c = latticeHash(x0, y0 + 1, seed), d = latticeHash(x0 + 1, y0 + 1, seed)
    return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy
}
