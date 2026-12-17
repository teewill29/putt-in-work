import AppKit
import SceneKit

/// The flagstick (owner's reference photo, builds 70–72): a varnished wooden stick with brass
/// ferrules and a black tip into the cup, and a two-tier pennant, yellow over black, that
/// flutters in a breeze. Build 72 dresses it in the photo itself: the pennant cut out of it
/// (crest painted out) as the cloth, and its wood grain wrapped round the shaft. The wind only moves the flag: on a putting green it does nothing
/// measurable to the ball, so the physics ignores it.
@MainActor
enum Flagstick {
    static let heightM = 2.13
    static let flagWidthM = 0.5
    static let flagHeightM = 0.52

    /// `root` goes on the cup; turn `wind` about y to set which way the flag blows.
    static func build() -> (root: SCNNode, wind: SCNNode) {
        let root = SCNNode()
        let r = 0.0085
        // Shaft: black tip, brass ferrule, wood, brass ferrule, thin black rod for the flag.
        let parts: [(from: Double, to: Double, radius: Double, color: NSColor, rough: Double, metal: Double)] = [
            (0, 0.22, r * 0.8, NSColor(white: 0.06, alpha: 1), 0.5, 0),
            (0.22, 0.30, r * 1.08, NSColor(calibratedRed: 0.78, green: 0.60, blue: 0.24, alpha: 1), 0.3, 1),
            (0.30, heightM - 0.50, r, NSColor(calibratedRed: 0.60, green: 0.33, blue: 0.12, alpha: 1), 0.45, 0),
            (heightM - 0.50, heightM - 0.43, r * 1.05, NSColor(calibratedRed: 0.78, green: 0.60, blue: 0.24, alpha: 1), 0.3, 1),
            (heightM - 0.43, heightM, r * 0.45, NSColor(white: 0.06, alpha: 1), 0.5, 0),
        ]
        for p in parts {
            let cyl = SCNCylinder(radius: CGFloat(p.radius), height: CGFloat(p.to - p.from))
            cyl.radialSegmentCount = 16
            let m = SCNMaterial()
            m.lightingModel = .physicallyBased
            if p.metal == 0, p.radius == r, let wood = Scenery.photo("flag-wood") {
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

        // The flag: a finely divided plane from the stick outward (+x), waved in the vertex
        // shader, the pennant shapes cut out of a texture.
        let plane = SCNPlane(width: CGFloat(flagWidthM), height: CGFloat(flagHeightM))
        plane.widthSegmentCount = 24
        plane.heightSegmentCount = 10
        let m = SCNMaterial()
        m.lightingModel = .lambert
        let tex: NSImage = Scenery.photo("flag-pennant", ext: "png") ?? pennant()
        m.diffuse.contents = tex
        // A little self-light so the shaded side never goes black on the TV (build 38).
        m.emission.contents = tex
        m.emission.intensity = 0.35
        m.isDoubleSided = true
        m.blendMode = .replace
        m.setValue(NSNumber(value: Float(flagWidthM)), forKey: "flagWidth")
        m.shaderModifiers = [
            .geometry: """
            #pragma arguments
            float flagWidth;
            #pragma body
            float u = clamp((_geometry.position.x + flagWidth * 0.5) / flagWidth, 0.0, 1.0);
            float t = scn_frame.time;
            float y = _geometry.position.y;
            float a1 = u * 9.0 - t * 6.5 + y * 2.0;
            float a2 = u * 17.0 - t * 10.0 + y * 5.0;
            float amp = 0.05 * u;
            _geometry.position.z += amp * sin(a1) + 0.4 * amp * sin(a2);
            _geometry.position.y -= 0.035 * u * u;
            float dz = 0.05 * (sin(a1) + 0.4 * sin(a2)) / flagWidth + amp * (9.0 * cos(a1) + 6.8 * cos(a2)) / flagWidth;
            _geometry.normal = normalize(float3(-dz, 0.0, 1.0));
            """,
            .fragment: """
            if (_output.color.a < 0.5) discard_fragment();
            _output.color.a = 1.0;
            """,
        ]
        plane.materials = [m]
        let flag = SCNNode(geometry: plane)
        flag.position = SCNVector3(CGFloat(flagWidthM / 2), 0, 0)
        flag.castsShadow = true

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

    /// Wind direction for a green: steady per green (from its seed), so a hole always looks
    /// the same.
    static func windYaw(seed: UInt64?) -> Double { Double((seed ?? 3) % 628) / 100 }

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
