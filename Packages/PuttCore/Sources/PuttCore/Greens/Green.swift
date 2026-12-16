import Foundation

/// A putting green (PHYSICS.md sections 2, 4 and 7): outline, height map, cup spots and speed.
/// It is the `Surface` the roll simulator runs on: the green's rolling resistance inside the
/// outline, `fringeMultiplier` × that outside, slope from the height map everywhere.
public struct Green: Surface, Equatable {
    public var name: String
    public var seed: UInt64?
    public var stimpFt: Double
    /// Polygon, green frame, meters.
    public var outline: [Vec2]
    public var heights: HeightGrid
    public var cups: [Vec2]
    public var fringeMultiplier: Double

    public init(name: String, seed: UInt64? = nil, stimpFt: Double, outline: [Vec2], heights: HeightGrid, cups: [Vec2],
                fringeMultiplier: Double = 3) {
        self.name = name
        self.seed = seed
        self.stimpFt = stimpFt
        self.outline = outline
        self.heights = heights
        self.cups = cups
        self.fringeMultiplier = fringeMultiplier
    }

    public var rollingResistanceOnGreenMps2: Double { GreenSpeed.rollingResistanceMps2(stimpFt: stimpFt) }

    public func rollingResistanceMps2(at p: Vec2) -> Double {
        rollingResistanceOnGreenMps2 * (contains(p) ? 1 : fringeMultiplier)
    }

    public func gradient(at p: Vec2) -> Vec2 { heights.gradient(at: p) }
    public func height(at p: Vec2) -> Double { heights.height(at: p) }

    /// Even-odd point in polygon.
    public func contains(_ p: Vec2) -> Bool { Self.polygon(outline, contains: p) }

    public static func polygon(_ poly: [Vec2], contains p: Vec2) -> Bool {
        guard poly.count >= 3 else { return false }
        var inside = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Nearest point on the outline, and the distance to it.
    public func nearestEdgePoint(to p: Vec2) -> (point: Vec2, distanceM: Double) {
        var best = outline.first ?? p
        var bestD = Double.infinity
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let ab = b - a
            let t = ab.dot(ab) > 0 ? min(1, max(0, (p - a).dot(ab) / ab.dot(ab))) : 0
            let q = a + ab * t
            let d = (p - q).length
            if d < bestD { bestD = d; best = q }
        }
        return (best, bestD)
    }

    /// Signed distance inside the outline (positive inside).
    public func insetDistance(_ p: Vec2) -> Double {
        let d = nearestEdgePoint(to: p).distanceM
        return contains(p) ? d : -d
    }

    public var areaM2: Double {
        var a = 0.0
        for i in outline.indices {
            let p = outline[i], q = outline[(i + 1) % outline.count]
            a += p.x * q.y - q.x * p.y
        }
        return abs(a) / 2
    }

    /// Rise from `a` to `b` (meters, positive = uphill).
    public func rise(from a: Vec2, to b: Vec2) -> Double { height(at: b) - height(at: a) }
}

// MARK: - File format (PHYSICS.md section 7)

extension Green: Codable {
    private enum Keys: String, CodingKey { case version, name, seed, stimp, outline, grid, cups, fringeMultiplier }
    private enum GridKeys: String, CodingKey { case originM, cellSizeM, cols, rows, heightsM }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: c, debugDescription: "Unknown green version \(version)")
        }
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Green"
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed)
        stimpFt = try c.decodeIfPresent(Double.self, forKey: .stimp) ?? 10
        outline = try c.decode([[Double]].self, forKey: .outline).map { Vec2($0[0], $0[1]) }
        cups = try c.decodeIfPresent([[Double]].self, forKey: .cups)?.map { Vec2($0[0], $0[1]) } ?? []
        fringeMultiplier = try c.decodeIfPresent(Double.self, forKey: .fringeMultiplier) ?? 3
        let g = try c.nestedContainer(keyedBy: GridKeys.self, forKey: .grid)
        let o = try g.decode([Double].self, forKey: .originM)
        let cols = try g.decode(Int.self, forKey: .cols), rows = try g.decode(Int.self, forKey: .rows)
        let b64 = try g.decode(String.self, forKey: .heightsM)
        guard let data = Data(base64Encoded: b64), data.count == cols * rows * 4, cols >= 2, rows >= 2 else {
            throw DecodingError.dataCorruptedError(forKey: .heightsM, in: g,
                                                   debugDescription: "heightsM must be \(cols)×\(rows) little-endian Float32, base64")
        }
        var hs = [Float](repeating: 0, count: cols * rows)
        data.withUnsafeBytes { buf in
            for k in 0..<(cols * rows) {
                hs[k] = Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: 4 * k, as: UInt32.self)))
            }
        }
        heights = HeightGrid(origin: Vec2(o[0], o[1]), cellSizeM: try g.decode(Double.self, forKey: .cellSizeM),
                             cols: cols, rows: rows, heightsM: hs)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(1, forKey: .version)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(seed, forKey: .seed)
        try c.encode(stimpFt, forKey: .stimp)
        try c.encode(outline.map { [$0.x, $0.y] }, forKey: .outline)
        try c.encode(cups.map { [$0.x, $0.y] }, forKey: .cups)
        try c.encode(fringeMultiplier, forKey: .fringeMultiplier)
        var g = c.nestedContainer(keyedBy: GridKeys.self, forKey: .grid)
        try g.encode([heights.origin.x, heights.origin.y], forKey: .originM)
        try g.encode(heights.cellSizeM, forKey: .cellSizeM)
        try g.encode(heights.cols, forKey: .cols)
        try g.encode(heights.rows, forKey: .rows)
        var data = Data(capacity: heights.heightsM.count * 4)
        for h in heights.heightsM {
            var le = h.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        try g.encode(data.base64EncodedString(), forKey: .heightsM)
    }
}
