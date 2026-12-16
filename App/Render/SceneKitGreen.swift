import AppKit
import PuttCore
import SceneKit

/// The flat practice green in SceneKit (SPEC.md "Look on the TV"): grid every foot (heavier
/// every 5 ft), cup and flag, the ball rolling with its real speed, the path left on the green.
/// Camera behind the ball looking at the hole. Our own look; GSPro is only the reference for
/// the conventions.
@MainActor
final class SceneKitGreen: GreenRenderer {
    let scnView: SCNView
    var view: NSView { scnView }

    private let scene = SCNScene()
    private let camera = SCNNode()
    private let ball = SCNNode()       // position on the green
    private let ballSpin = SCNNode()   // rolling rotation
    private let cup = SCNNode()        // cup + flag
    private var green: SCNNode?
    private var aimLine: SCNNode?
    private var trail: SCNNode?
    private var targetM = 3.0

    private static let foot = Units.metersPerFoot

    init() {
        scnView = SCNView(frame: .zero, options: nil)
        scnView.scene = scene
        scnView.antialiasingMode = .multisampling4X
        scnView.preferredFramesPerSecond = 60
        scnView.rendersContinuously = false
        scnView.allowsCameraControl = false
        scnView.backgroundColor = NSColor(calibratedRed: 0.42, green: 0.62, blue: 0.86, alpha: 1)
        scene.background.contents = Self.skyImage()

        let cam = SCNCamera()
        cam.fieldOfView = 36
        cam.zNear = 0.03
        cam.zFar = 300
        camera.camera = cam
        scene.rootNode.addChildNode(camera)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light!.type = .ambient
        ambient.light!.intensity = 550
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 750
        sun.eulerAngles = SCNVector3(-1.0, 0.5, 0)
        scene.rootNode.addChildNode(sun)

        // Surroundings: darker rough out to the horizon.
        let floor = SCNFloor()
        floor.reflectivity = 0
        let fm = SCNMaterial()
        fm.diffuse.contents = NSColor(calibratedRed: 0.13, green: 0.33, blue: 0.14, alpha: 1)
        fm.lightingModel = .lambert
        floor.materials = [fm]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position = SCNVector3(0, -0.004, 0)
        scene.rootNode.addChildNode(floorNode)

        // Ball: white with a dark line around it so the roll shows.
        let sphere = SCNSphere(radius: CGFloat(Ball.radiusM))
        sphere.segmentCount = 36
        let bm = SCNMaterial()
        bm.diffuse.contents = Self.ballImage()
        bm.specular.contents = NSColor(white: 0.6, alpha: 1)
        bm.shininess = 0.4
        bm.lightingModel = .blinn
        sphere.materials = [bm]
        ballSpin.geometry = sphere
        ballSpin.position = SCNVector3(0, CGFloat(Ball.radiusM), 0)
        ball.addChildNode(ballSpin)
        let shadow = SCNNode(geometry: SCNPlane(width: CGFloat(Ball.diameterM * 1.7), height: CGFloat(Ball.diameterM * 1.7)))
        let sm = SCNMaterial()
        sm.diffuse.contents = Self.blobShadowImage()
        sm.lightingModel = .constant
        sm.writesToDepthBuffer = false
        shadow.geometry!.materials = [sm]
        shadow.eulerAngles.x = -.pi / 2
        shadow.position = SCNVector3(0.006, 0.0015, 0.004)
        ball.addChildNode(shadow)
        scene.rootNode.addChildNode(ball)

        // Cup: dark hole with a white liner edge, flagstick 7 ft, flag.
        let hole = SCNNode(geometry: SCNCylinder(radius: CGFloat(Cup.radiusM), height: 0.002))
        hole.geometry!.firstMaterial = Self.flat(NSColor(white: 0.04, alpha: 1))
        hole.position = SCNVector3(0, 0.0008, 0)
        cup.addChildNode(hole)
        let liner = SCNNode(geometry: SCNTube(innerRadius: CGFloat(Cup.radiusM - 0.006), outerRadius: CGFloat(Cup.radiusM), height: 0.002))
        liner.geometry!.firstMaterial = Self.flat(NSColor(white: 0.92, alpha: 1))
        liner.position = SCNVector3(0, 0.0012, 0)
        cup.addChildNode(liner)
        let stickH = 2.13
        let stick = SCNNode(geometry: SCNCylinder(radius: 0.0065, height: CGFloat(stickH)))
        stick.geometry!.firstMaterial = Self.lit(NSColor(calibratedRed: 0.98, green: 0.86, blue: 0.2, alpha: 1))
        stick.position = SCNVector3(0, CGFloat(stickH / 2), 0)
        cup.addChildNode(stick)
        let flag = SCNNode(geometry: SCNPlane(width: 0.5, height: 0.34))
        let flagM = Self.lit(NSColor(calibratedRed: 0.86, green: 0.1, blue: 0.12, alpha: 1))
        flagM.isDoubleSided = true
        flag.geometry!.firstMaterial = flagM
        flag.position = SCNVector3(-0.25, CGFloat(stickH - 0.19), 0)
        flag.eulerAngles.y = 0.35
        cup.addChildNode(flag)
        scene.rootNode.addChildNode(cup)

        setUp(targetM: Units.meters(fromFeet: 10), stimpFt: 10)
    }

    // MARK: GreenRenderer

    func setUp(targetM: Double, stimpFt: Double) {
        self.targetM = targetM
        ball.removeAllActions()
        ballSpin.removeAllActions()
        ball.position = Self.scn(.zero)
        ball.isHidden = false
        ballSpin.rotation = SCNVector4(0, 1, 0, 0)
        ballSpin.position = SCNVector3(0, CGFloat(Ball.radiusM), 0)
        cup.position = Self.scn(Vec2(targetM, 0))
        trail?.removeFromParentNode()
        trail = nil
        buildGreen(targetM: targetM)
        aimLine?.removeFromParentNode()
        aimLine = Self.ribbon([Vec2(0.05, 0), Vec2(targetM - Cup.radiusM - 0.03, 0)], width: 0.008,
                              color: NSColor(white: 1, alpha: 0.35), height: 0.0016)
        scene.rootNode.addChildNode(aimLine!)
        placeCamera(targetM: targetM)
        scnView.setNeedsDisplay(scnView.bounds)
    }

    func play(_ putt: DrillPutt, done: @escaping () -> Void) {
        let samples = putt.roll.samples
        guard let last = samples.last, last.timeSec > 0 else { done(); return }
        aimLine?.removeFromParentNode()
        aimLine = nil
        // Precompute path length at each sample for the rolling rotation.
        var cum = [0.0]
        for i in 1..<samples.count { cum.append(cum[i - 1] + (samples[i].position - samples[i - 1].position).length) }
        let s = cum
        let dir = Vec2.unit(angleRad: putt.startLineRad)
        let d3 = Self.scn(dir)
        // Rolling: rotate about up × direction by distance / radius.
        let axis = SCNVector3(-d3.z, 0, d3.x)
        let times = samples.map(\.timeSec)
        let positions = samples.map(\.position)
        let duration = last.timeSec
        let r = Ball.radiusM
        let roll = SCNAction.customAction(duration: duration) { node, elapsed in
            let t = Double(elapsed)
            var i = 0
            var lo = 0, hi = times.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if times[mid] <= t { lo = mid } else { hi = mid - 1 } }
            i = min(lo, times.count - 2)
            let span = max(times[i + 1] - times[i], 1e-9)
            let f = min(1, max(0, (t - times[i]) / span))
            let p = positions[i] + (positions[i + 1] - positions[i]) * f
            let dist = s[i] + (s[i + 1] - s[i]) * f
            node.position = SCNVector3(CGFloat(-p.y), 0, CGFloat(-p.x))
            node.childNodes.first?.rotation = SCNVector4(axis.x, axis.y, axis.z, CGFloat(dist / r))
        }
        var actions: [SCNAction] = [roll]
        if putt.holed {
            let drop = SCNAction.customAction(duration: 0.18) { node, elapsed in
                node.childNodes.first?.position = SCNVector3(0, CGFloat(r - 0.06 * Double(elapsed) / 0.18), 0)
            }
            actions += [drop, SCNAction.hide()]
        }
        scnView.rendersContinuously = true
        ball.runAction(SCNAction.sequence(actions)) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.scnView.rendersContinuously = false
                self.trail?.removeFromParentNode()
                self.trail = Self.ribbon(positions, width: 0.012, color: NSColor(calibratedRed: 1, green: 0.85, blue: 0.2, alpha: 0.75),
                                         height: 0.0018)
                self.scene.rootNode.addChildNode(self.trail!)
                self.scnView.setNeedsDisplay(self.scnView.bounds)
                done()
            }
        }
    }

    // MARK: Scene pieces

    private func buildGreen(targetM: Double) {
        green?.removeFromParentNode()
        let five = 5 * Self.foot
        let x0 = -2 * five
        let x1 = (ceil((targetM + Units.meters(fromFeet: 15)) / five)) * five
        let halfW = 4 * five
        let plane = SCNPlane(width: CGFloat(2 * halfW), height: CGFloat(x1 - x0))
        plane.cornerRadius = CGFloat(min(halfW, (x1 - x0) / 2) * 0.6)
        let m = SCNMaterial()
        m.diffuse.contents = Self.gridTile()
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(CGFloat(2 * halfW / five), CGFloat((x1 - x0) / five), 1)
        m.lightingModel = .lambert
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.position = Self.scn(Vec2((x0 + x1) / 2, 0))
        scene.rootNode.addChildNode(node)
        green = node
    }

    private func placeCamera(targetM: Double) {
        let back = 1.1 + 0.12 * targetM
        let height = 0.75 + 0.09 * targetM
        camera.position = Self.scn(Vec2(-back, 0), height)
        camera.look(at: Self.scn(Vec2(targetM * 0.55, 0)))
    }

    // MARK: Helpers

    /// Green frame (x toward the hole, y left) to SceneKit (y up, camera looks down −z).
    static func scn(_ p: Vec2, _ h: Double = 0) -> SCNVector3 { SCNVector3(CGFloat(-p.y), CGFloat(h), CGFloat(-p.x)) }

    private static func flat(_ c: NSColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = c
        m.lightingModel = .constant
        return m
    }

    private static func lit(_ c: NSColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = c
        m.lightingModel = .lambert
        return m
    }

    /// A flat strip along `points`, `width` meters wide, just above the green.
    static func ribbon(_ points: [Vec2], width: Double, color: NSColor, height: Double) -> SCNNode {
        var pts: [Vec2] = []
        for p in points where pts.last.map({ (p - $0).length > 0.01 }) ?? true { pts.append(p) }
        if let l = points.last, pts.last != l { pts.append(l) }
        guard pts.count >= 2 else { return SCNNode() }
        var verts: [SCNVector3] = []
        var idx: [Int32] = []
        for i in pts.indices {
            let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
            let d = (b - a).normalized
            let n = Vec2(-d.y, d.x) * (width / 2)
            verts.append(scn(pts[i] + n, height))
            verts.append(scn(pts[i] - n, height))
            if i > 0 {
                let k = Int32(2 * i)
                idx += [k - 2, k - 1, k, k - 1, k + 1, k]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = flat(color)
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        geo.materials = [m]
        return SCNNode(geometry: geo)
    }

    private static func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> NSImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(ctx)
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: w, height: h))
    }

    /// One 5 ft square of green: a line every foot, a heavier one on the 5 ft edges.
    private static func gridTile() -> NSImage {
        let n = 640
        return image(n, n) { c in
            c.setFillColor(NSColor(calibratedRed: 0.24, green: 0.56, blue: 0.27, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            // Mowing stripes, 5 ft wide alternating in the other direction is too busy: subtle bands.
            c.setFillColor(NSColor(calibratedRed: 0.27, green: 0.60, blue: 0.30, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: n / 2, height: n))
            c.setFillColor(NSColor(white: 1, alpha: 0.16).cgColor)
            let step = CGFloat(n) / 5
            for k in 1..<5 {
                let v = CGFloat(k) * step
                c.fill(CGRect(x: v - 1.5, y: 0, width: 3, height: CGFloat(n)))
                c.fill(CGRect(x: 0, y: v - 1.5, width: CGFloat(n), height: 3))
            }
            c.setFillColor(NSColor(white: 1, alpha: 0.34).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 3, height: CGFloat(n)))
            c.fill(CGRect(x: CGFloat(n) - 3, y: 0, width: 3, height: CGFloat(n)))
            c.fill(CGRect(x: 0, y: 0, width: CGFloat(n), height: 3))
            c.fill(CGRect(x: 0, y: CGFloat(n) - 3, width: CGFloat(n), height: 3))
        }
    }

    private static func ballImage() -> NSImage {
        image(256, 128) { c in
            c.setFillColor(NSColor(white: 0.97, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 256, height: 128))
            c.setFillColor(NSColor(calibratedRed: 0.1, green: 0.1, blue: 0.12, alpha: 1).cgColor)
            c.fill(CGRect(x: 60, y: 0, width: 8, height: 128))
            c.fill(CGRect(x: 188, y: 0, width: 8, height: 128))
        }
    }

    private static func blobShadowImage() -> NSImage {
        image(64, 64) { c in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [NSColor(white: 0, alpha: 0.55).cgColor, NSColor(white: 0, alpha: 0).cgColor] as CFArray,
                               locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32),
                                 endRadius: 32, options: [])
        }
    }

    private static func skyImage() -> NSImage {
        image(4, 256) { c in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [NSColor(calibratedRed: 0.78, green: 0.87, blue: 0.95, alpha: 1).cgColor,
                                        NSColor(calibratedRed: 0.30, green: 0.52, blue: 0.82, alpha: 1).cgColor] as CFArray,
                               locations: [0, 1])!
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: 256), options: [])
        }
    }
}
