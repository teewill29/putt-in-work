import AppKit
import Metal
import OpenGL.GL
import PuttCore
import SceneKit
import simd

/// The green in SceneKit, aiming at realism (SPEC.md Phase 2 decisions): height-mapped turf with
/// a grass texture, collar and rough, physically based lighting with soft sun
/// shadows, a dimpled ball, cup with liner, flagstick, a tree line on the horizon. Optional
/// slope grid with dashes flowing downhill. Camera behind the ball looking at the hole.
@MainActor
final class SceneKitGreen: GreenRenderer {
    let scnView: SCNView
    var view: NSView { scnView }

    private let scene = SCNScene()
    private let camera = SCNNode()
    private let sun = SCNNode()
    private let fillLight = SCNLight()
    private var lookIndex = -1
    private let ball = SCNNode()       // position on the green
    private let ballSpin = SCNNode()   // rolling rotation
    private let cupNode = SCNNode()
    private let flagNode = SCNNode()
    private var flagWind = SCNNode()
    private var flagDesign = -1
    private let aimNode = SCNNode()
    private var terrain: SCNNode?
    private var gridNode: SCNNode?
    private var aimLine: SCNNode?
    private var trail: SCNNode?
    private var floorNode = SCNNode()
    private var surroundings: SCNNode?
    /// The realistic look's ground around the green (the camera stays above it).
    private var outerHeight: ((Vec2) -> Double)?
    private var green: Green?
    private var greenID = ""
    private var ballPos = Vec2.zero
    private var cupPos = Vec2.zero
    private var flowing = false
    /// The camera glides to the next putt on the same green instead of cutting (off for snapshots).
    var animatesCamera = true
    private var newGreen = true
    private var gliding = false
    private var cameraPlaced = false
    /// Course select: camera up in the air over the hole, grid and aim line hidden.
    private var overview = false
    private var overviewEye = SIMD3<Double>(0, 0, 0)
    private var overviewTarget = SIMD3<Double>(0, 0, 0)
    /// Heights are drawn this many times taller than they are, so a 2 % slope shows in the
    /// shading and the grid's drape (physics, numbers and the ball's path use the true heights).
    static let relief = 2.0
    /// Aim pole height: the flagstick's, so the card reads at the same height over either.
    static let aimPoleM = 2.13
    /// The camera starts following a rolling ball this long after the strike.
    static let followDelaySec = 0.6
    /// Where the slope grid is squared up: the ball, and the direction of the aim.
    private var gridAxis: (origin: Vec2, dir: Vec2)?
    private var gridGeneration = 0
    /// Course select's aerial: no grid to build (it's hidden there).
    private var buildingOverview = false
    private var aimPos = Vec2.zero
    private var gridFlows = false

    private var zoneNode: SCNNode?
    private var markingsNode: SCNNode?
    private var markings: [GreenMarking] = []
    var showsCup = true { didSet { cupNode.isHidden = !showsCup; scnView.setNeedsDisplay(scnView.bounds) } }
    var showsFlag = true { didSet { flagNode.isHidden = !showsFlag; scnView.setNeedsDisplay(scnView.bounds) } }
    var framePoints: [Vec2] = []

    func setMarkings(_ marks: [GreenMarking]) {
        markings = marks
        buildMarkings()
    }

    private func buildMarkings() {
        markingsNode?.removeFromParentNode()
        markingsNode = nil
        guard green != nil, !markings.isEmpty else { scnView.setNeedsDisplay(scnView.bounds); return }
        let root = SCNNode()
        for m in markings {
            switch m {
            case .ring(let c, let r, let color, let w):
                let pts = (0...120).map { c + Vec2.unit(angleRad: Double($0) / 120 * 2 * Double.pi) * r }
                root.addChildNode(ribbon(pts, width: w, color: color, lift: 0.011))
            case .dot(let c, let r, let color):
                let n = SCNNode(geometry: SCNCylinder(radius: CGFloat(r), height: 0.002))
                n.geometry!.firstMaterial = Self.unlit(color)
                n.position = pos(c, 0.004)
                orient(n, at: c)
                root.addChildNode(n)
            case .cup(let c, let rim):
                let decal = SCNNode(geometry: SCNCylinder(radius: CGFloat(Cup.radiusM + 0.004), height: 0.001))
                let dm = SCNMaterial()
                dm.diffuse.contents = Textures.cupDecal()
                dm.lightingModel = .constant
                decal.geometry!.materials = [dm, dm, dm]
                let holder = SCNNode()
                decal.position = SCNVector3(0, 0.0015, 0)
                holder.addChildNode(decal)
                if let rim {
                    let t = SCNNode(geometry: SCNTorus(ringRadius: CGFloat(Cup.radiusM + 0.012), pipeRadius: 0.008))
                    t.geometry!.firstMaterial = Self.pbr(rim, rough: 0.35)
                    t.position = SCNVector3(0, 0.004, 0)
                    t.castsShadow = true
                    holder.addChildNode(t)
                }
                holder.position = pos(c)
                orient(holder, at: c)
                root.addChildNode(holder)
            case .decal(let image, let c, let size):
                let plane = SCNPlane(width: size.width, height: size.height)
                let pm = SCNMaterial()
                pm.diffuse.contents = image
                pm.lightingModel = .lambert
                pm.isDoubleSided = true
                pm.transparencyMode = .aOne
                pm.writesToDepthBuffer = false
                plane.materials = [pm]
                let n = SCNNode(geometry: plane)
                // Lay it flat (plane faces +z; tip it to face up), the image's top toward −z (= +x, away).
                n.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
                n.position = pos(c, 0.003)
                n.renderingOrder = 3
                root.addChildNode(n)
            case .ball(let c):
                let n = SCNNode(geometry: ballSpin.geometry?.copy() as? SCNGeometry)
                n.castsShadow = true
                n.position = pos(c, Ball.radiusM)
                root.addChildNode(n)
            }
        }
        scene.rootNode.addChildNode(root)
        markingsNode = root
        scnView.setNeedsDisplay(scnView.bounds)
    }
    /// The ring around the cup (climb zone, or the round's gimme circle), draped on the turf.
    var zoneRadiusM: Double? { didSet { buildZoneRing() } }

    private func buildZoneRing() {
        zoneNode?.removeFromParentNode()
        zoneNode = nil
        guard let r = zoneRadiusM, r > 0, green != nil else { return }
        let pts = (0...96).map { cupPos + Vec2.unit(angleRad: Double($0) / 96 * 2 * Double.pi) * r }
        let ring = ribbon(pts, width: 0.03, color: NSColor(white: 1, alpha: 0.8), lift: 0.012)
        scene.rootNode.addChildNode(ring)
        zoneNode = ring
    }

    var slopeGridVisible = true {
        didSet { gridNode?.isHidden = !slopeGridVisible; updateRenderLoop() }
    }

    init() {
        scnView = SCNView(frame: .zero, options: nil)
        scnView.scene = scene
        let scale = NSScreen.main?.backingScaleFactor ?? 1
        scnView.antialiasingMode = scale > 1 ? .multisampling2X : .multisampling4X
        scnView.preferredFramesPerSecond = 60
        scnView.rendersContinuously = false
        scnView.allowsCameraControl = false
        scnView.backgroundColor = NSColor(calibratedRed: 0.55, green: 0.72, blue: 0.92, alpha: 1)
        let sky: Any = Scenery.realistic ? (Scenery.sky() as Any) : (Textures.sky() as Any)
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        if Scenery.realistic { Scenery.applyAtmosphere(to: scene) }
        scene.lightingEnvironment.intensity = 1.0  // the ball only: turf is Lambert

        let cam = SCNCamera()
        cam.fieldOfView = 40
        cam.zNear = 0.05
        cam.zFar = 400
        camera.camera = cam
        scene.rootNode.addChildNode(camera)

        // Sky light: soft fill so the shaded side of a slope isn't black.
        let fill = fillLight
        fill.type = .ambient
        fill.intensity = 330
        fill.color = NSColor(calibratedRed: 0.92, green: 0.95, blue: 1, alpha: 1)
        let fillNode = SCNNode()
        fillNode.light = fill
        scene.rootNode.addChildNode(fillNode)

        // Sun: 35° up and from the side, so slopes facing it are lighter and slopes facing away
        // darker (that, the relief and the grid are how the break shows). Soft shadows.
        let light = SCNLight()
        light.type = .directional
        light.intensity = 1000
        light.color = NSColor(calibratedRed: 1, green: 0.97, blue: 0.9, alpha: 1)
        light.castsShadow = true
        light.automaticallyAdjustsShadowProjection = true
        light.maximumShadowDistance = 30
        light.shadowCascadeCount = 2
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 8
        light.shadowRadius = 3
        light.shadowColor = NSColor(white: 0, alpha: 0.5)
        light.shadowMode = .forward
        sun.light = light
        sun.eulerAngles = SCNVector3(-0.61, 0.9, 0)
        scene.rootNode.addChildNode(sun)

        // Distant rough and a ring of trees on the horizon (simple look; the realistic one builds
        // its ground, trees and backdrop per green in load()).
        if !Scenery.realistic {
        let floor = SCNFloor()
        floor.reflectivity = 0
        let fm = Self.turfMaterial(tint: NSColor(calibratedRed: 0.60, green: 0.74, blue: 0.42, alpha: 1), tileM: 1.5)
        floor.materials = [fm]
        floorNode = SCNNode(geometry: floor)
        scene.rootNode.addChildNode(floorNode)
        let trees = SCNCylinder(radius: 110, height: 26)
        trees.radialSegmentCount = 96
        let tm = SCNMaterial()
        tm.diffuse.contents = Textures.treeLine()
        tm.diffuse.wrapS = .repeat
        tm.diffuse.contentsTransform = SCNMatrix4MakeScale(4, 1, 1)
        tm.lightingModel = .constant
        tm.isDoubleSided = true
        tm.transparencyMode = .aOne
        tm.writesToDepthBuffer = false
        trees.materials = [tm, Self.clear(), Self.clear()]
        let treeNode = SCNNode(geometry: trees)
        treeNode.position = SCNVector3(0, 10, 0)
        treeNode.renderingOrder = -10
        scene.rootNode.addChildNode(treeNode)
        }

        // Ball: white, dimpled, a soft sheen.
        let sphere = SCNSphere(radius: CGFloat(Ball.radiusM))
        sphere.segmentCount = 48
        let bm = SCNMaterial()
        bm.lightingModel = .physicallyBased
        bm.diffuse.contents = NSColor(white: 0.96, alpha: 1)
        bm.roughness.contents = NSNumber(value: 0.32)
        bm.metalness.contents = NSNumber(value: 0)
        bm.normal.contents = Textures.ballDimples()
        bm.normal.intensity = 0.8
        sphere.materials = [bm]
        ballSpin.geometry = sphere
        ballSpin.castsShadow = true
        ballSpin.position = SCNVector3(0, CGFloat(Ball.radiusM), 0)
        ball.addChildNode(ballSpin)
        scene.rootNode.addChildNode(ball)

        // Cup: decal following the slope, a dark shaft beneath it.
        let decal = SCNNode(geometry: SCNCylinder(radius: CGFloat(Cup.radiusM + 0.004), height: 0.001))
        let dm = SCNMaterial()
        dm.diffuse.contents = Textures.cupDecal()
        dm.lightingModel = .constant
        decal.geometry!.materials = [dm, dm, dm]
        decal.position = SCNVector3(0, 0.0015, 0)
        cupNode.addChildNode(decal)
        scene.rootNode.addChildNode(cupNode)

        // Flagstick 7 ft, from the owner's photos, the flag waving in the green's breeze
        // (Flagstick.swift). Each course flies its own design; load() swaps it.
        setFlag(design: 0)
        scene.rootNode.addChildNode(flagNode)

        // Aim marker (owner, after build 45, like GSPro): a thin white pole stuck in the green at
        // the aim point, as tall as the flagstick; the TV's distance card sits on top of it. No
        // line from the ball and no circle on the green.
        let pole = SCNNode(geometry: SCNCylinder(radius: 0.008, height: CGFloat(Self.aimPoleM)))
        pole.geometry!.firstMaterial = Self.unlit(NSColor(white: 1, alpha: 0.95))
        pole.position = SCNVector3(0, CGFloat(Self.aimPoleM / 2), 0)
        aimNode.addChildNode(pole)
        let foot = SCNNode(geometry: SCNCylinder(radius: 0.02, height: 0.004))
        foot.geometry!.firstMaterial = Self.unlit(NSColor(white: 1, alpha: 0.95))
        aimNode.addChildNode(foot)
        scene.rootNode.addChildNode(aimNode)
    }

    private func setFlag(design i: Int) {
        guard i != flagDesign else { return }
        flagDesign = i
        flagNode.childNodes.forEach { $0.removeFromParentNode() }
        let stick = Flagstick.build(design: i)
        flagNode.addChildNode(stick.root)
        flagWind = stick.wind
    }

    /// The course's sky, haze and light (realistic look only).
    private func applyLook(_ i: Int) {
        guard i != lookIndex, Scenery.looks.indices.contains(i) else { return }
        lookIndex = i
        let look = Scenery.looks[i]
        Scenery.current = look
        let sky = Scenery.skyImage(look)
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        Scenery.applyAtmosphere(to: scene, haze: look.haze, panorama: look.panorama)
        if let l = sun.light {
            l.color = NSColor(calibratedRed: look.sun.0, green: look.sun.1, blue: look.sun.2, alpha: 1)
            l.intensity = CGFloat(look.sunIntensity)
        }
        fillLight.color = NSColor(calibratedRed: look.fill.0, green: look.fill.1, blue: look.fill.2, alpha: 1)
        fillLight.intensity = CGFloat(look.fillIntensity)
    }

    // MARK: GreenRenderer

    func load(green g: Green, id: String) {
        guard id != greenID else { return }
        greenID = id
        green = g
        terrain?.removeFromParentNode()
        gridNode?.removeFromParentNode()
        trail?.removeFromParentNode()
        trail = nil
        newGreen = true
        cameraPlaced = false
        if Scenery.realistic { applyLook(Scenery.lookIndex(forGreenID: id, seed: g.seed)) }
        setFlag(design: Flagstick.designIndex(forGreenID: id, seed: g.seed))
        let t = buildTerrain(g)
        scene.rootNode.addChildNode(t.node)
        terrain = t.node
        floorNode.position = SCNVector3(0, CGFloat(t.baseHeight - 0.02), 0)
        surroundings?.removeFromParentNode()
        let around = Surroundings.build(green: g, baseHeight: t.baseHeight - 0.02, groundHeight: t.groundHeight,
                                        realistic: Scenery.realistic)
        if Scenery.realistic {
            let outer = Scenery.outerGround(green: g, baseHeight: t.baseHeight)
            around.addChildNode(outer.node)
            around.addChildNode(Scenery.vegetation(green: g, height: outer.height))
            if !Scenery.current.panorama { around.addChildNode(Scenery.backdrop(baseHeight: t.baseHeight)) }
            outerHeight = outer.height
        } else {
            outerHeight = nil
        }
        scene.rootNode.addChildNode(around)
        surroundings = around
        gridNode = nil
        gridAxis = nil
        buildMarkings()
        updateRenderLoop()
    }

    func place(ball b: Vec2, cup c: Vec2, aim: Vec2) {
        if overview {
            // Leaving the course-select aerial: grid back as the golfer set it.
            overview = false
            gridNode?.isHidden = !slopeGridVisible
        }
        ballPos = b
        cupPos = c
        ball.removeAllActions()
        ball.isHidden = false
        ballSpin.position = SCNVector3(0, CGFloat(Ball.radiusM), 0)
        ball.position = pos(b)
        trail?.removeFromParentNode()
        trail = nil
        cupNode.position = pos(c)
        orient(cupNode, at: c)
        flagNode.position = pos(c)
        // The flag flies across the golfer's view so its whole face shows (owner, build 72:
        // Hollow's flag blew straight at the camera and read as a sliver).
        let pb = pos(b), pc = pos(c)
        let dx = Double(pc.x - pb.x), dz = Double(pc.z - pb.z)
        if dx * dx + dz * dz > 1e-6 {
            flagWind.eulerAngles.y = CGFloat(Flagstick.windYaw(seed: green?.seed, viewYaw: atan2(-dz, dx)))
        }
        buildZoneRing()
        showAim(aim)
        squareGrid()
        if animatesCamera && !newGreen {
            // Glide behind the new lie, like a sim walking the golfer to the ball.
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 1.2
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            placeCamera()
            SCNTransaction.commit()
            gliding = true
            updateRenderLoop()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                self?.gliding = false
                self?.updateRenderLoop()
            }
        } else {
            placeCamera()
        }
        newGreen = false
        scnView.setNeedsDisplay(scnView.bounds)
    }

    func setAim(_ aim: Vec2) {
        showAim(aim)
        // The grid squares up to the new aim line once the golfer stops nudging (rebuilding it on
        // every step would cost the slow Mac frames).
        gridGeneration += 1
        let gen = gridGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.gridGeneration == gen else { return }
            self.squareGrid()
        }
    }

    private func showAim(_ aim: Vec2) {
        aimPos = aim
        aimNode.position = pos(aim)
        // Straight up, not tilted with the slope: it's a pole.
        aimNode.isHidden = overview || (aim - cupPos).length < 0.005
        aimLine?.removeFromParentNode()
        aimLine = nil
        scnView.setNeedsDisplay(scnView.bounds)
    }

    /// Rebuilds the slope grid squared to the line from the ball to the aim (GSPro style).
    private func squareGrid() {
        guard let g = green, !buildingOverview else { return }
        let d = aimPos - ballPos
        let toCup = cupPos - ballPos
        let dir: Vec2 = d.length > 0.05 ? d.normalized : (toCup.length > 0.05 ? toCup.normalized : Vec2(1, 0))
        if let a = gridAxis, (a.origin - ballPos).length < 0.005, abs(a.dir.x * dir.y - a.dir.y * dir.x) < 0.0005, a.dir.dot(dir) > 0,
           gridNode != nil { return }
        gridAxis = (ballPos, dir)
        gridNode?.removeFromParentNode()
        let grid = buildSlopeGrid(g, origin: ballPos, along: dir)
        grid.isHidden = !slopeGridVisible || overview
        scene.rootNode.addChildNode(grid)
        gridNode = grid
        updateRenderLoop()
        scnView.setNeedsDisplay(scnView.bounds)
    }

    func play(_ roll: RollResult, done: @escaping () -> Void) {
        let samples = roll.samples
        guard let last = samples.last, last.timeSec > 0, let g = green else { done(); return }
        aimLine?.removeFromParentNode()
        aimLine = nil
        aimNode.isHidden = true
        var cum = [0.0]
        for i in 1..<samples.count { cum.append(cum[i - 1] + (samples[i].position - samples[i - 1].position).length) }
        let s = cum
        let times = samples.map(\.timeSec)
        let positions = samples.map(\.position)
        let heights = positions.map { g.height(at: $0) * Self.relief }
        let r = Ball.radiusM
        // Rolling axis follows the direction of travel.
        let axes: [SCNVector3] = positions.indices.map { i in
            let a = positions[max(0, i - 1)], b = positions[min(positions.count - 1, i + 1)]
            let d = (b - a).normalized
            // Rolling without slip spins about up × direction; direction (dx, dy) is scene (−dy, 0, −dx).
            return SCNVector3(CGFloat(-d.x), 0, CGFloat(d.y))
        }
        // Camera follow (owner, after build 52): after a short delay the camera slides along with
        // the ball, keeping its angle, easing in so it never jerks. It stays where it ends up; the
        // next lie glides it back behind the ball.
        let followDelaySec = Self.followDelaySec
        let cam = camera
        let camStart = camera.position
        let eyeStart = overviewEye, targetStart = overviewTarget
        func ballAt(_ t: Double) -> (Vec2, Double) {
            var lo = 0, hi = times.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if times[mid] <= t { lo = mid } else { hi = mid - 1 } }
            let i = min(lo, times.count - 2)
            let f = min(1, max(0, (t - times[i]) / max(times[i + 1] - times[i], 1e-9)))
            return (positions[i] + (positions[i + 1] - positions[i]) * f, heights[i] + (heights[i + 1] - heights[i]) * f)
        }
        let (p0, h0) = ballAt(followDelaySec)
        func followOffset(_ t: Double) -> SIMD3<Double> {
            guard t > followDelaySec else { return SIMD3(0, 0, 0) }
            let x = min(1, (t - followDelaySec) / 0.6)
            let w = x * x * (3 - 2 * x)
            let (pb, hb) = ballAt(t)
            let d = pb - p0
            return SIMD3(-d.y, hb - h0, -d.x) * w
        }
        // Where the follow leaves the camera (computed up front: the completion runs on another task).
        let finalFollow = followOffset(last.timeSec)
        let rollAction = SCNAction.customAction(duration: last.timeSec) { node, elapsed in
            if Double(elapsed) > followDelaySec {
                let follow = followOffset(Double(elapsed))
                cam.position = SCNVector3(camStart.x + CGFloat(follow.x), camStart.y + CGFloat(follow.y),
                                          camStart.z + CGFloat(follow.z))
            }
            let t = Double(elapsed)
            var lo = 0, hi = times.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if times[mid] <= t { lo = mid } else { hi = mid - 1 } }
            let i = min(lo, times.count - 2)
            let f = min(1, max(0, (t - times[i]) / max(times[i + 1] - times[i], 1e-9)))
            let p = positions[i] + (positions[i + 1] - positions[i]) * f
            let h = heights[i] + (heights[i + 1] - heights[i]) * f
            node.position = SCNVector3(CGFloat(-p.y), CGFloat(h), CGFloat(-p.x))
            let a = axes[i]
            node.childNodes.first?.rotation = SCNVector4(a.x, a.y, a.z, CGFloat((s[i] + (s[i + 1] - s[i]) * f) / r))
        }
        var actions = [rollAction]
        if roll.outcome == .holed {
            actions.append(.customAction(duration: 0.2) { node, elapsed in
                node.childNodes.first?.position = SCNVector3(0, CGFloat(r - 0.07 * Double(elapsed) / 0.2), 0)
            })
            actions.append(.hide())
        }
        flowing = true
        updateRenderLoop()
        // The completion runs once: from the action, or from a watchdog if the action never
        // reports back (build 79: a Sundown hole once sat done and never moved on).
        var finished = false
        let finish: @MainActor () -> Void = { [weak self] in
            guard !finished else { return }
            finished = true
            guard let self else { done(); return }
            self.ball.removeAllActions()
            // Where the roll ends (the watchdog may cut it short).
            if let p = positions.last, let h = heights.last {
                self.ball.position = SCNVector3(CGFloat(-p.y), CGFloat(h), CGFloat(-p.x))
            }
            if roll.outcome == .holed { self.ball.isHidden = true }
            if last.timeSec > followDelaySec {
                cam.position = SCNVector3(camStart.x + CGFloat(finalFollow.x), camStart.y + CGFloat(finalFollow.y),
                                          camStart.z + CGFloat(finalFollow.z))
            }
            self.flowing = false
                // Markers over the picture use the camera where the follow left it.
                self.overviewEye = eyeStart + finalFollow
                self.overviewTarget = targetStart + finalFollow
                self.ballPos = roll.outcome == .holed ? self.cupPos : roll.finalPosition
                self.trail = self.ribbon(positions, width: 0.01, color: NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 0.7),
                                         lift: 0.002)
                self.scene.rootNode.addChildNode(self.trail!)
                self.updateRenderLoop()
                self.scnView.setNeedsDisplay(self.scnView.bounds)
                done()
        }
        ball.runAction(.sequence(actions)) { Task { @MainActor in finish() } }
        let limit = last.timeSec + (roll.outcome == .holed ? 0.2 : 0) + 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
            Task { @MainActor in finish() }
        }
    }

    /// The point on the green under `viewPoint` (in the SceneKit view's coordinates), for click to aim.
    func greenPoint(atViewPoint viewPoint: CGPoint) -> Vec2? {
        guard let t = terrain else { return nil }
        let hits = scnView.hitTest(viewPoint, options: [.rootNode: t, .ignoreHiddenNodes: true])
        guard let w = hits.first?.worldCoordinates else { return nil }
        return Vec2(Double(-w.z), Double(-w.x))
    }

    // MARK: Offscreen (CI snapshots)

    /// Renders the current view without a window, for the CI's snapshot step (build.yml), so the
    /// look can be checked remotely. Metal when the machine has a GPU, else Apple's software
    /// OpenGL renderer. Returns the image and which renderer drew it.
    func snapshot(size: CGSize) -> (NSImage?, String) {
        if let dev = MTLCreateSystemDefaultDevice() {
            let r = SCNRenderer(device: dev, options: nil)
            r.scene = scene
            r.pointOfView = camera
            return (r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X), "metal \(dev.name)")
        }
        let attrs: [CGLPixelFormatAttribute] = [kCGLPFARendererID,
                                                CGLPixelFormatAttribute(rawValue: UInt32(kCGLRendererGenericFloatID)),
                                                kCGLPFADepthSize, CGLPixelFormatAttribute(rawValue: 24),
                                                CGLPixelFormatAttribute(rawValue: 0)]
        var pf: CGLPixelFormatObj?
        var count: GLint = 0
        guard CGLChoosePixelFormat(attrs, &pf, &count) == kCGLNoError, let pf else { return (nil, "no metal, no gl pixel format") }
        var ctx: CGLContextObj?
        guard CGLCreateContext(pf, nil, &ctx) == kCGLNoError, let ctx else { return (nil, "no metal, no gl context") }
        let r = SCNRenderer(context: ctx, options: nil)
        r.scene = scene
        r.pointOfView = camera
        return (r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X), "software opengl")
    }

    /// Camera straight down over the whole green (snapshots: checks the stripes and collar line up).
    func lookTopDown() {
        guard let g = green else { return }
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        for p in g.outline { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        let c = (lo + hi) / 2
        let span = max(hi.x - lo.x, (hi.y - lo.y) * 16 / 9) + 4
        camera.position = pos(c, span / 2 / tan(20 * Double.pi / 180))
        camera.look(at: pos(c), up: SCNVector3(0, 0, -1), localFront: SCNVector3(0, 0, -1))
    }

    /// Course select (owner's reference: an aerial of the hole with pin and ball marked): the
    /// camera high behind the ball, looking down on the whole putt at about 55°. The first
    /// `place` after it glides down to the golfer's view.
    func showOverview(ball b: Vec2, cup c: Vec2) {
        let glide = animatesCamera
        animatesCamera = false
        buildingOverview = true
        place(ball: b, cup: c, aim: c)
        buildingOverview = false
        animatesCamera = glide
        overview = true
        gridNode?.isHidden = true
        aimLine?.isHidden = true
        aimNode.isHidden = true
        let toCup = c - b
        let len: Double = max(3, toCup.length)
        let u: Vec2 = toCup.length > 0.01 ? toCup / toCup.length : Vec2(1, 0)
        let mid: Vec2 = b + toCup * 0.5
        let back: Double = 0.55 * len + 3
        let height: Double = 0.95 * len + 4
        let eye2: Vec2 = mid - u * back
        let eyeH: Double = hAt(mid) + height
        overviewEye = SIMD3(-eye2.y, eyeH, -eye2.x)
        // Look a little past the middle so the cup sits in the upper half, like the reference.
        let target2: Vec2 = mid + u * (0.12 * len)
        overviewTarget = SIMD3(-target2.y, hAt(target2), -target2.x)
        camera.position = SCNVector3(CGFloat(overviewEye.x), CGFloat(overviewEye.y), CGFloat(overviewEye.z))
        camera.look(at: SCNVector3(CGFloat(overviewTarget.x), CGFloat(overviewTarget.y), CGFloat(overviewTarget.z)),
                    up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        cameraPlaced = true
        newGreen = false
        updateRenderLoop()
        scnView.setNeedsDisplay(scnView.bounds)
    }

    /// Where a green point shows on screen in the overview, as fractions of the view (0,0 top left),
    /// for the SwiftUI markers. Worked out from the camera directly (no render needed), with the
    /// camera's 40° vertical field of view and the given width / height.
    func screenPoint(of p: Vec2, aspect: Double) -> CGPoint? {
        screenPoint(of: p, heightM: Ball.radiusM, aspect: aspect)
    }

    func screenPoint(of p: Vec2, heightM: Double, aspect: Double) -> CGPoint? {
        guard cameraPlaced else { return nil }
        let world = SIMD3<Double>(-p.y, hAt(p) + heightM, -p.x)
        let f = simd_normalize(overviewTarget - overviewEye)
        let r = simd_normalize(simd_cross(f, SIMD3<Double>(0, 1, 0)))
        let up = simd_cross(r, f)
        let d = world - overviewEye
        let z: Double = simd_dot(d, f)
        guard z > 0.01 else { return nil }
        let t: Double = tan(20 * Double.pi / 180)
        let nx: Double = simd_dot(d, r) / (z * t * aspect)
        let ny: Double = simd_dot(d, up) / (z * t)
        return CGPoint(x: 0.5 + 0.5 * nx, y: 0.5 - 0.5 * ny)
    }

    // MARK: Camera

    /// Behind the ball and above it, like GSPro's putting view: the ball low in the picture and
    /// the whole cup, flagstick and aim pole in view below the top HUD. The camera backs off until
    /// they fit, so short putts are seen from farther back (build 58 cut the flag and pole off
    /// behind the result banner). With a 7 ft stick that settles about 5 m back and 2 m up.
    static let cameraElevationDeg = 24.0
    /// Where things must sit on screen (fractions of the view, 0 = top/left).
    static let ballScreenY = 0.80
    static let topClearY = 0.21
    static let sideClearX = 0.21

    private func placeCamera() {
        guard green != nil else { return }
        let toCup = cupPos - ballPos
        // Ball in the cup (holed or a gimme): there's no "toward the hole", so keep the view the
        // putt was played from instead of swinging to a fixed direction (owner's hole 18 photo).
        if toCup.length < 0.3, cameraPlaced { return }
        cameraPlaced = true
        let u = toCup.length > 0.01 ? toCup / toCup.length : Vec2(1, 0)
        let size = scnView.bounds.size
        let aspect = size.width > 1 && size.height > 1 ? Double(size.width / size.height) : 16.0 / 9.0
        let tanHalf = tan(20 * Double.pi / 180)
        let elev = Self.cameraElevationDeg * Double.pi / 180
        // Pitch so the ball lands at ballScreenY: it's that far below the optical axis.
        let below = atan((2 * Self.ballScreenY - 1) * tanHalf)
        let pitch = elev - below
        let ballW = SIMD3<Double>(-ballPos.y, hAt(ballPos) + Ball.radiusM, -ballPos.x)
        let fwd = SIMD3<Double>(-u.y, 0, -u.x)
        let f = simd_normalize(fwd * cos(pitch) - SIMD3<Double>(0, sin(pitch), 0))
        let r = simd_normalize(simd_cross(f, SIMD3<Double>(0, 1, 0)))
        let up = simd_cross(r, f)
        func world(_ p: Vec2, _ h: Double) -> SIMD3<Double> { SIMD3(-p.y, hAt(p) + h, -p.x) }
        var marks = [world(aimPos, 0), world(aimPos, Self.aimPoleM)]
        if showsCup { marks.append(world(cupPos, 0)) }
        if showsFlag { marks.append(world(cupPos, Self.aimPoleM)) }
        marks += framePoints.map { world($0, 0) }
        func fits(_ eye: SIMD3<Double>) -> Bool {
            for m in marks {
                let d = m - eye
                let z = simd_dot(d, f)
                guard z > 0.1 else { return false }
                let x = 0.5 + 0.5 * simd_dot(d, r) / (z * tanHalf * aspect)
                let y = 0.5 - 0.5 * simd_dot(d, up) / (z * tanHalf)
                if y < Self.topClearY || x < Self.sideClearX || x > 1 - Self.sideClearX { return false }
            }
            return true
        }
        // Back off along the line from the ball (ball stays put on screen) until everything fits.
        let dir = SIMD3<Double>(0, sin(elev), 0) - fwd * cos(elev)
        var range = 2.2
        var eyeW = ballW + dir * range
        while range < 40, !fits(eyeW) {
            range += 0.1
            eyeW = ballW + dir * range
        }
        // Never under the turf (the camera rises over a ridge behind the ball).
        let eye2 = Vec2(-eyeW.z, -eyeW.x)
        eyeW.y = max(eyeW.y, hAt(eye2) + 0.3, (outerHeight?(eye2) ?? -1000) + 0.5)
        let target = eyeW + f * 10
        // Where the camera ends up (it glides there): for markers drawn over the picture.
        overviewEye = eyeW
        overviewTarget = target
        camera.position = SCNVector3(CGFloat(eyeW.x), CGFloat(eyeW.y), CGFloat(eyeW.z))
        camera.look(at: SCNVector3(CGFloat(target.x), CGFloat(target.y), CGFloat(target.z)),
                    up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
    }


    // MARK: Terrain

    private func buildTerrain(_ g: Green) -> (node: SCNNode, baseHeight: Double, groundHeight: (Vec2) -> Double) {
        let grid = g.heights
        let step = max(grid.cellSizeM, 0.25)
        let lo = grid.origin, hi = grid.maxCorner
        let nx = Int(((hi.x - lo.x) / step).rounded(.down)) + 1
        let ny = Int(((hi.y - lo.y) / step).rounded(.down)) + 1
        // Far from the green the visible ground eases to one height, to meet the floor.
        var edgeHeights: [Double] = []
        for i in 0..<nx { edgeHeights.append(grid.height(at: Vec2(lo.x + Double(i) * step, lo.y)) * Self.relief) }
        for i in 0..<nx { edgeHeights.append(grid.height(at: Vec2(lo.x + Double(i) * step, hi.y)) * Self.relief) }
        // The far ground eases to the lowest height on the grid and the floor sits just under it,
        // so the floor never cuts through a low part of the green (it hid a corner in build 38).
        var minH = edgeHeights.min() ?? 0
        for j in stride(from: 0, to: grid.rows, by: 2) {
            for i in stride(from: 0, to: grid.cols, by: 2) { minH = min(minH, Double(grid.heightsM[j * grid.cols + i]) * Self.relief) }
        }
        let base = minH - 0.02
        let blendFrom = 1.5, blendTo = min(GreenGenerator.marginM, 0.5 * min(hi.x - lo.x, hi.y - lo.y)) - 0.3
        /// Drawn ground height and slope at p: the green's (× relief), easing to `base` past 1.5 m off the green.
        func ground(_ p: Vec2) -> (h: Double, grad: Vec2) {
            let sm = grid.sample(Vec2(min(max(p.x, lo.x), hi.x), min(max(p.y, lo.y), hi.y)))
            var h = sm.height * Self.relief
            var grad = sm.gradient * Self.relief
            if !g.contains(p) {
                let out = g.nearestEdgePoint(to: p).distanceM
                if out > blendFrom {
                    let u = min(1, (out - blendFrom) / max(0.1, blendTo - blendFrom))
                    let w = u * u * (3 - 2 * u)
                    h = h + (base - h) * w
                    grad = grad * (1 - w)
                }
            }
            return (h, grad)
        }
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], uv0: [CGPoint] = [], uv1: [CGPoint] = []
        verts.reserveCapacity(nx * ny)
        for j in 0..<ny {
            for i in 0..<nx {
                let p = Vec2(lo.x + Double(i) * step, lo.y + Double(j) * step)
                let (h, grad) = ground(p)
                verts.append(SCNVector3(CGFloat(-p.y), CGFloat(h), CGFloat(-p.x)))
                let n = SCNVector3(CGFloat(grad.y), 1, CGFloat(grad.x))
                let l = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
                normals.append(SCNVector3(n.x / l, n.y / l, n.z / l))
                uv0.append(CGPoint(x: -p.y, y: -p.x))
                uv1.append(CGPoint(x: (p.x - lo.x) / (hi.x - lo.x), y: (hi.y - p.y) / (hi.y - lo.y)))
            }
        }
        var idx: [Int32] = []
        idx.reserveCapacity((nx - 1) * (ny - 1) * 6)
        for j in 0..<(ny - 1) {
            for i in 0..<(nx - 1) {
                let a = Int32(j * nx + i), b = a + 1, c = a + Int32(nx), d = c + 1
                idx += [a, b, c, b, d, c]  // counter-clockwise seen from above
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals),
                                        SCNGeometrySource(textureCoordinates: uv0), SCNGeometrySource(textureCoordinates: uv1)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let real = Scenery.realistic ? Scenery.turf(rough: false) : nil
        let m = Self.turfMaterial(tint: nil, tileM: real == nil ? 1 : Scenery.greenTileM, albedo: real?.albedo, normal: real?.normal)
        m.multiply.contents = Textures.overlay(for: g, lo: lo, hi: hi, stripeAngleRad: Double((g.seed ?? 0) % 628) / 100,
                                               realistic: Scenery.realistic, realTurf: real != nil)
        m.multiply.mappingChannel = 1
        m.multiply.mipFilter = .linear
        if real != nil { Scenery.blendRough(into: m, green: g, lo: lo, hi: hi) }
        m.isDoubleSided = false
        geo.materials = [m]
        let node = SCNNode(geometry: geo)
        node.castsShadow = false
        return (node, base, { ground($0).h })
    }

    // MARK: Slope grid

    /// The slope grid: red lines every 1 m draped on the green, white dots flowing along them.
    private func buildSlopeGrid(_ g: Green, origin: Vec2, along u: Vec2) -> SCNNode {
        // GSPro style (owner, after build 47): thin red grid lines, squared to the aim line, with
        // white dots riding ON the lines. Each 1 m piece of line carries dots that slide toward its
        // downhill end, at a speed set by how steep it falls along that line: dots on the lines
        // across the putt show the break, dots on the lines along it show up/downhill. Flat
        // pieces keep still dots.
        let root = SCNNode()
        // Grid coordinates: a along the aim line from the ball, b across it (left +).
        let n = Vec2(-u.y, u.x)
        func world(_ q: Vec2) -> Vec2 { origin + u * q.x + n * q.y }
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        for p in g.outline {
            let q = Vec2((p - origin).dot(u), (p - origin).dot(n))
            lo = Vec2(min(lo.x, q.x), min(lo.y, q.y)); hi = Vec2(max(hi.x, q.x), max(hi.y, q.y))
        }
        // Grid lines (1 m), cut where they leave the green.
        let step = 0.2
        var lines: [[Vec2]] = []
        func trace(_ point: (Double) -> Vec2, from t0: Double, to t1: Double) {
            var seg: [Vec2] = []
            var t = t0
            while t <= t1 {
                let p = world(point(t))
                if g.contains(p) { seg.append(p) } else { if seg.count > 1 { lines.append(seg) }; seg = [] }
                t += step
            }
            if seg.count > 1 { lines.append(seg) }
        }
        // Lines on whole meters from the ball, so the ball sits on a crossing.
        var gx = lo.x.rounded(.down)
        while gx <= hi.x { let x = gx; trace({ Vec2(x, $0) }, from: lo.y, to: hi.y); gx += 1 }
        var gy = lo.y.rounded(.down)
        while gy <= hi.y { let yy = gy; trace({ Vec2($0, yy) }, from: lo.x, to: hi.x); gy += 1 }
        let lineColor = NSColor(calibratedRed: 0.95, green: 0.22, blue: 0.18, alpha: 0.9)
        for l in lines { root.addChildNode(ribbon(l, width: 0.02, color: lineColor, lift: 0.01)) }

        // Dots: 1 m pieces of each line, bucketed by the slope along them (speed bands).
        let edges: [Double] = [0.002, 0.005, 0.01, 0.015, 0.02, 0.03, 0.045, 1.0]
        var pieces = [[[Vec2]]](repeating: [], count: edges.count)
        let perPiece = Int((1.0 / step).rounded())
        for l in lines {
            var a = 0
            while a < l.count - 1 {
                let b = min(l.count - 1, a + perPiece)
                var pts = Array(l[a...b])
                a = b
                guard let f = pts.first, let e = pts.last, (e - f).length > 0.15 else { continue }
                let t = (e - f).normalized
                let mid = f + (e - f) * 0.5
                let downAlong: Double = -g.gradient(at: mid).dot(t)
                if downAlong < 0 { pts.reverse() }  // dots run from the high end to the low end
                let sl = abs(downAlong)
                let bucket = edges.firstIndex { sl < $0 } ?? edges.count - 1
                pieces[bucket].append(pts)
            }
        }
        // Dots sit inside the line (owner, after build 52: "dots that fit inside the line", not
        // circles wider than it): a hair narrower than the 2 cm line, 12 cm apart.
        let periodM = 0.12, width = 0.018
        var flows: [(SCNMaterial, Double)] = []
        for (bkt, list) in pieces.enumerated() where !list.isEmpty {
            var verts: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [Int32] = []
            for pts in list {
                let k0 = Int32(verts.count)
                var along = 0.0
                for (i, p) in pts.enumerated() {
                    if i > 0 { along += (p - pts[i - 1]).length }
                    let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
                    let d = (b - a).normalized
                    let side = Vec2(-d.y, d.x) * (width / 2)
                    verts.append(pos(p + side, 0.014))
                    verts.append(pos(p - side, 0.014))
                    uvs.append(CGPoint(x: along / periodM, y: 0))
                    uvs.append(CGPoint(x: along / periodM, y: 1))
                    if i > 0 {
                        let k = k0 + Int32(2 * i)
                        idx += [k - 2, k - 1, k, k - 1, k + 1, k]
                    }
                }
            }
            let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(textureCoordinates: uvs)],
                                  elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = Textures.dot(color: .white)
            m.diffuse.wrapS = .repeat
            m.diffuse.mipFilter = .linear  // far dots blur instead of sparkling
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
            m.transparencyMode = .aOne
            geo.materials = [m]
            let lower: Double = bkt == 0 ? 0 : edges[bkt - 1]
            let upper: Double = min(edges[bkt], 0.06)
            flows.append((m, bkt == 0 ? 0 : Self.dashSpeedMps(forSlope: (lower + upper) / 2)))
            let node = SCNNode(geometry: geo)
            node.renderingOrder = 6
            root.addChildNode(node)
        }
        // Flow: each band's dots slide downhill at its own speed. Driven by wall-clock time so the
        // loop never jumps.
        let mats = flows.filter { $0.1 > 0 }
        let flow = SCNAction.customAction(duration: 1) { _, _ in
            let t = CACurrentMediaTime()
            for (m, speed) in mats {
                let shift = -(t * speed / periodM).truncatingRemainder(dividingBy: 1)
                m.diffuse.contentsTransform = SCNMatrix4MakeTranslation(CGFloat(shift), 0, 0)
            }
        }
        root.runAction(.repeatForever(flow))
        gridFlows = !mats.isEmpty
        return root
    }

    // MARK: Helpers

    /// How fast the grid's dots slide downhill for a slope (fraction): 0.16 m/s at 0.5 %,
    /// 0.40 m/s at 2.5 %, 0.70 m/s at 5 %.
    static func dashSpeedMps(forSlope slope: Double) -> Double {
        let percent: Double = slope * 100
        return 0.1 + 0.12 * percent
    }

    private func updateRenderLoop() {
        let gridOn = slopeGridVisible && gridNode != nil && gridFlows
        scnView.rendersContinuously = flowing || gliding || gridOn
        // While the grid flows between putts, 30 fps is plenty and leaves CPU for tracking.
        scnView.preferredFramesPerSecond = flowing || gliding ? 60 : 30
    }

    private func hAt(_ p: Vec2) -> Double { (green?.height(at: p) ?? 0) * Self.relief }

    private func pos(_ p: Vec2, _ lift: Double = 0) -> SCNVector3 {
        SCNVector3(CGFloat(-p.y), CGFloat(hAt(p) + lift), CGFloat(-p.x))
    }

    /// Tilts a node to the green's surface at `p`.
    private func orient(_ node: SCNNode, at p: Vec2) {
        let gr = (green?.gradient(at: p) ?? .zero) * Self.relief
        // Scene normal (gy, 1, gx), normalized; rotate +Y onto it.
        let n = SCNVector3(CGFloat(gr.y), 1, CGFloat(gr.x))
        let l = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
        let ax = n.z / l, az = -n.x / l
        let al = (ax * ax + az * az).squareRoot()
        let ang = acos(n.y / l)
        node.rotation = al > 1e-9 ? SCNVector4(ax / al, 0, az / al, ang) : SCNVector4(0, 1, 0, 0)
    }

    /// A flat strip along `points` just above the turf.
    private func ribbon(_ points: [Vec2], width: Double, color: NSColor, lift: Double) -> SCNNode {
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
            verts.append(pos(pts[i] + n, lift))
            verts.append(pos(pts[i] - n, lift))
            if i > 0 {
                let k = Int32(2 * i)
                idx += [k - 2, k - 1, k, k - 1, k + 1, k]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = Self.unlit(color)
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        geo.materials = [m]
        let node = SCNNode(geometry: geo)
        node.renderingOrder = 4
        return node
    }

    static func turfMaterial(tint: NSColor?, tileM: Double, albedo realAlbedo: Any? = nil, normal realNormal: Any? = nil) -> SCNMaterial {
        let drawn = Textures.grass()
        let albedo: Any = realAlbedo ?? drawn.albedo
        let normal: Any = realNormal ?? drawn.normal
        let m = SCNMaterial()
        // Lambert: grass has no shine to speak of. (Physically based turf picked up a sky-blue
        // sheen at the camera's low angle and went cyan on the TV in build 36.)
        m.lightingModel = .lambert
        m.diffuse.contents = albedo
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(CGFloat(1 / tileM), CGFloat(1 / tileM), 1)
        m.normal.contents = normal
        m.normal.wrapS = .repeat
        m.normal.wrapT = .repeat
        m.normal.mipFilter = .linear
        m.normal.intensity = 0.35
        m.normal.contentsTransform = m.diffuse.contentsTransform
        if let tint { m.multiply.contents = tint }
        return m
    }

    private static func pbr(_ c: NSColor, rough: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.roughness.contents = NSNumber(value: rough)
        m.metalness.contents = NSNumber(value: 0)
        return m
    }

    private static func unlit(_ c: NSColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = c
        m.lightingModel = .constant
        return m
    }

    private static func clear() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = NSColor.clear
        m.transparency = 0
        return m
    }
}
