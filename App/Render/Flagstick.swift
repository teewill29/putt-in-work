import AppKit
import SceneKit

/// The flagstick (owner's reference photo, builds 70–72): a varnished wooden stick with brass
/// ferrules and a black tip into the cup, and a two-tier pennant, yellow over black, that
/// flutters in a breeze. Build 72 dresses it in the photo itself: the pennant cut out of it
/// (crest painted out) as the cloth, and its wood grain wrapped round the shaft. Build 72
/// adds the owner's second photo: a white flag with a black hem and sleeve on a lighter stick
/// with black ferrules. Each course flies one of the two. The wind only moves the flag: on a
/// putting green it does nothing measurable to the ball, so the physics ignores it.
@MainActor
enum Flagstick {
    static let heightM = 2.13

    struct Part { var from: Double; var to: Double; var radius: Double; var color: NSColor; var rough: Double; var metal: Double; var wood = false }

    /// One flag and stick, both from the owner's photos.
    struct Design {
        var pennant: String
        var wood: String
        var flagWidthM: Double
        var flagHeightM: Double
        var parts: [Part]
    }

    private static let r = 0.0085
    private static let black = NSColor(white: 0.06, alpha: 1)
    private static let brass = NSColor(calibratedRed: 0.78, green: 0.60, blue: 0.24, alpha: 1)
    private static let oak = NSColor(calibratedRed: 0.60, green: 0.33, blue: 0.12, alpha: 1)

    static let designs: [Design] = [
        // 0: yellow-over-black pennant, dark wood, brass ferrules.
        Design(pennant: "flag-pennant", wood: "flag-wood", flagWidthM: 0.5, flagHeightM: 0.52, parts: [
            Part(from: 0, to: 0.22, radius: r * 0.8, color: black, rough: 0.5, metal: 0),
            Part(from: 0.22, to: 0.30, radius: r * 1.08, color: brass, rough: 0.3, metal: 1),
            Part(from: 0.30, to: heightM - 0.50, radius: r, color: oak, rough: 0.45, metal: 0, wood: true),
            Part(from: heightM - 0.50, to: heightM - 0.43, radius: r * 1.05, color: brass, rough: 0.3, metal: 1),
            Part(from: heightM - 0.43, to: heightM, radius: r * 0.45, color: black, rough: 0.5, metal: 0),
        ]),
        // 1: white flag, black hem and sleeve (20 x 15 in), light wood, black ferrules, a long
        // black rod down into the cup (proportions measured off the photo).
        Design(pennant: "flag-white", wood: "flag-wood-light", flagWidthM: 0.51, flagHeightM: 0.40, parts: [
            Part(from: 0, to: 0.40, radius: r * 0.55, color: black, rough: 0.5, metal: 0),
            Part(from: 0.40, to: 0.49, radius: r * 1.08, color: black, rough: 0.4, metal: 0),
            Part(from: 0.49, to: 1.56, radius: r, color: oak, rough: 0.45, metal: 0, wood: true),
            Part(from: 1.56, to: 1.68, radius: r * 1.08, color: black, rough: 0.4, metal: 0),
            Part(from: 1.68, to: heightM, radius: r * 0.55, color: black, rough: 0.5, metal: 0),
        ]),
    ]

    /// Which flag a green flies: fixed per course so a hole always looks the same.
    static func designIndex(forGreenID id: String, seed: UInt64?) -> Int {
        let l = id.lowercased()
        if l.contains("ridge") || l.contains("meadow") || l.contains("texas") { return 0 }
        if l.contains("hollow") || l.contains("sundown") { return 1 }
        if l.hasPrefix("course-") { return Int((seed ?? 0) % UInt64(designs.count)) }
        return 1
    }

    /// `root` goes on the cup; turn `wind` about y to set which way the flag blows.
    static func build(design index: Int = 0) -> (root: SCNNode, wind: SCNNode) {
        let d = designs[designs.indices.contains(index) ? index : 0]
        let flagWidthM = d.flagWidthM
        let flagHeightM = d.flagHeightM
        let root = SCNNode()
        for p in d.parts {
            let cyl = SCNCylinder(radius: CGFloat(p.radius), height: CGFloat(p.to - p.from))
            cyl.radialSegmentCount = 16
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            if p.wood, let wood = Scenery.photo(d.wood) {
                m.diffuse.contents = wood
                m.diffuse.wrapT = .repeat
                m.diffuse.contentsTransform = SCNMatrix4MakeScale(1, CGFloat((p.to - p.from) / 1.1), 1)
            } else {
                m.diffuse.contents = p.color
            }
            m.roughness.contents = NSNumber(value: p.rough)
            m.metalness.contents = NSNumber(value: p.metal)
            cyl.materials = [m]
            let n = SCNNode(geometry: cyl)
            n.position = SCNVector3(0, CGFloat((p.from + p.to) / 2), 0)
            n.castsShadow = true
            root.addChildNode(n)
        }

        // The flag: a grid from the stick outward (+x). It waves by morphing between four
        // precomputed wave shapes (build 73; build 71's custom vertex shader hung CI's GPU), the
        // weights animated round a circle so the wave travels out along the cloth.
        let tex: NSImage = Scenery.photo(d.pennant, ext: "png") ?? pennant()
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = tex
        // A little self-light so the shaded side never goes black on the TV (build 38).
        m.emission.contents = tex
        m.emission.intensity = 0.35
        m.isDoubleSided = true
        m.blendMode = .replace
        m.shaderModifiers = [
            .fragment: """
            if (_output.color.a < 0.5) discard_fragment();
            _output.color.a = 1.0;
            """,
        ]
        let base = cloth(width: flagWidthM, height: flagHeightM, wave: { _, _ in 0 })
        base.materials = [m]
        // Targets carry √2 the amplitude and weights 1/√2, so the weights never sum past 1
        // (the morpher's normalized mode: base + Σ w·(target − base)).
        let k = 9.0, ky = 2.0, amp = 0.05 * 2.0.squareRoot()
        let targets = [
            cloth(width: flagWidthM, height: flagHeightM, wave: { u, y in amp * u * sin(u * k + y * ky) }),
            cloth(width: flagWidthM, height: flagHeightM, wave: { u, y in amp * u * cos(u * k + y * ky) }),
            cloth(width: flagWidthM, height: flagHeightM, wave: { u, y in -amp * u * sin(u * k + y * ky) }),
            cloth(width: flagWidthM, height: flagHeightM, wave: { u, y in -amp * u * cos(u * k + y * ky) }),
        ]
        let morpher = SCNMorpher()
        morpher.calculationMode = .normalized
        morpher.targets = targets
        let flag = SCNNode(geometry: base)
        flag.morpher = morpher
        flag.castsShadow = true
        // sin(a - wt) = sin(a)cos(wt) - cos(a)sin(wt): the four non-negative weights.
        let period = 0.95, steps = 24
        for i in 0..<4 {
            let anim = CAKeyframeAnimation(keyPath: "morpher.weights[\(i)]")
            anim.values = (0...steps).map { j -> NSNumber in
                let th = 2 * Double.pi * Double(j) / Double(steps)
                let w: Double
                switch i {
                case 0: w = max(0, cos(th))
                case 1: w = max(0, -sin(th))
                case 2: w = max(0, -cos(th))
                default: w = max(0, sin(th))
                }
                return NSNumber(value: w / 2.0.squareRoot())
            }
            anim.duration = period
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            flag.addAnimation(SCNAnimation(caAnimation: anim), forKey: "wave\(i)")
        }

        let wind = SCNNode()
        wind.position = SCNVector3(0, CGFloat(heightM - 0.03 - flagHeightM / 2), 0)
        let sway = SCNNode()
        sway.addChildNode(flag)
        wind.addChildNode(sway)
        // Gusts swing it a little either side of the wind; the running action also keeps
        // SceneKit drawing frames, so the cloth keeps moving.
        sway.runAction(.repeatForever(.sequence([
            .rotateTo(x: 0, y: 0.18, z: 0, duration: 2.1, usesShortestUnitArc: true),
            .rotateTo(x: 0, y: -0.12, z: 0, duration: 2.6, usesShortestUnitArc: true),
        ])))
        root.addChildNode(wind)
        return (root, wind)
    }

    /// The cloth as a grid, stick edge at x = 0, droop toward the fly end, plus `wave(u, y)` in z
    /// (u = 0 at the stick, 1 at the fly; y in meters). Texture v = 0 at the top.
    private static func cloth(width w: Double, height h: Double, wave: (Double, Double) -> Double) -> SCNGeometry {
        let nx = 24, ny = 10
        var pos: [SCNVector3] = [], nrm: [SCNVector3] = [], uv: [CGPoint] = []
        for j in 0...ny {
            for i in 0...nx {
                let u = Double(i) / Double(nx)
                let y = h / 2 - h * Double(j) / Double(ny)
                let z = wave(u, y)
                pos.append(SCNVector3(CGFloat(u * w), CGFloat(y - 0.035 * u * u), CGFloat(z)))
                // Normal from the slope of the wave, by finite differences.
                let e = 1e-3
                let dzdx = (wave(min(1, u + e), y) - wave(max(0, u - e), y)) / ((min(1, u + e) - max(0, u - e)) * w)
                let dzdy = (wave(u, y + e) - wave(u, y - e)) / (2 * e)
                let len = (dzdx * dzdx + dzdy * dzdy + 1).squareRoot()
                nrm.append(SCNVector3(CGFloat(-dzdx / len), CGFloat(-dzdy / len), CGFloat(1 / len)))
                uv.append(CGPoint(x: u, y: Double(j) / Double(ny)))
            }
        }
        var idx: [Int32] = []
        for j in 0..<ny {
            for i in 0..<nx {
                let a = Int32(j * (nx + 1) + i), b = a + 1, c = a + Int32(nx + 1), d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nrm),
                                     SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    /// Wind direction: across the line from ball to cup (`viewYaw`, the same yaw convention),
    /// so the flag shows its face to the golfer, never edge-on. Which side and the few degrees
    /// off square come from the green's seed, so a hole always looks the same.
    static func windYaw(seed: UInt64?, viewYaw: Double) -> Double {
        let s = seed ?? 3
        let side = s % 2 == 0 ? Double.pi / 2 : -Double.pi / 2
        let jitter = Double(Int((s / 2) % 61) - 30) / 100
        return viewYaw + side + jitter
    }

    /// Yellow pennant over a black one, the stick side at u = 0 (left). Transparent elsewhere.
    private static func pennant() -> NSImage {
        let n = 512
        return Textures.image(n, n) { c in
            let s = CGFloat(n)
            // CG's y runs up: the top of the flag is y = s.
            func p(_ x: CGFloat, _ yFromTop: CGFloat) -> CGPoint { CGPoint(x: x * s, y: s - yFromTop * s) }
            let black = CGMutablePath()
            black.addLines(between: [p(0, 0.50), p(0.10, 0.50), p(0.94, 0.98), p(0, 0.98)])
            black.closeSubpath()
            c.setFillColor(NSColor(white: 0.07, alpha: 1).cgColor)
            c.addPath(black)
            c.fillPath()
            let yellow = CGMutablePath()
            yellow.addLines(between: [p(0, 0.0), p(1.0, 0.30), p(0, 0.58)])
            yellow.closeSubpath()
            c.setFillColor(NSColor(calibratedRed: 0.98, green: 0.86, blue: 0.10, alpha: 1).cgColor)
            c.addPath(yellow)
            c.fillPath()
            // Hems: a slightly darker line along the free edges.
            c.setStrokeColor(NSColor(calibratedRed: 0.80, green: 0.66, blue: 0.05, alpha: 1).cgColor)
            c.setLineWidth(5)
            c.move(to: p(0, 0.0)); c.addLine(to: p(1.0, 0.30)); c.addLine(to: p(0, 0.58))
            c.strokePath()
            // The sleeve round the rod.
            c.setFillColor(NSColor(white: 0.1, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0.02 * s, width: 0.035 * s, height: 0.98 * s))
        }
    }
}
