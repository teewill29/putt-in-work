import AppKit
import ImageIO
import PuttCore
import SceneKit
import simd

/// The realistic surroundings (build 64): rolling rough out to a ring of trees, crossed-card
/// trees with painted crowns, patches of long fescue, a tree line and hazy hills behind, a sky
/// with clouds. Everything is drawn by `ProcGen` and cached on disk after the first launch.
/// Cheap on purpose (Iris Plus 650): one mesh for the ground, one for all the trees, one for all
/// the fescue; no shadows cast by any of it.
@MainActor
enum Scenery {
    /// Toggle in the control window (takes effect at the next launch): "Simple graphics".
    static let simpleKey = "render.simple"
    static var realistic: Bool { !UserDefaults.standard.bool(forKey: simpleKey) }

    /// Direction toward the sun (scene frame, y up): the directional light's opposite.
    static let sunDir = (0.641, 0.573, 0.509)
    static let groundRadiusM = 105.0
    static let treeLineRadiusM = 110.0
    static let hillsRadiusM = 250.0
    /// About where the camera's eye sits over the green: the photo tree line's horizon goes here.
    static let eyeHeightM = 2.0

    // MARK: Images

    private static var cache: [String: CGImage] = [:]
    /// Bump when a generator changes, so cached files are made again.
    private static let version = 3

    static func image(_ name: String, _ make: () -> PixelImage) -> CGImage {
        if let c = cache[name] { return c }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("PuttInWork/scenery", isDirectory: true)
        let url = dir.appendingPathComponent("\(name)-v\(version).png")
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            cache[name] = img
            return img
        }
        let px = make()
        let provider = CGDataProvider(data: Data(px.rgba) as CFData)!
        let img = CGImage(width: px.width, height: px.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: px.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                          provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
        }
        cache[name] = img
        return img
    }

    static func sky() -> CGImage { image("sky") { ProcGen.sky(width: 2048, height: 1024, sun: sunDir) } }

    /// A course's setting (owner's picks; Poly Haven HDRIs, CC0, exposed from the EXRs and saved
    /// as JPEG): the photo, the haze color the distance fades into, and the sun and sky light that
    /// go with it. The photos were turned so their sun sits where the scene's sun light comes from.
    /// A sky-only photo gets the painted tree line, hills and trees around it; a panorama's own
    /// landscape (hills, trees, fields) is the backdrop, so those are left out.
    struct Look {
        let file: String
        var panorama = false
        /// How far the rolling ground rises toward its edge, and how big its mounds are. A
        /// panorama shot from low in brush (Sundown) needs a lower rim, or the ground hides its
        /// trees and hills; Sundown's falls 4.5 m away, a hilltop green above the bushveld (owner:
        /// "make it like an uphill situation"), so the photo's land shows below the horizon.
        var rimRiseM: Double? = nil
        var moundScale = 1.0
        let haze: (Double, Double, Double)
        let sun: (Double, Double, Double)
        let sunIntensity: Double
        let fill: (Double, Double, Double)
        let fillIntensity: Double
    }

    static let looks: [Look] = [
        Look(file: "sky-clear", haze: (0.71, 0.66, 0.52), sun: (1, 0.92, 0.80), sunIntensity: 950,
             fill: (0.95, 0.95, 1), fillIntensity: 340),
        Look(file: "sky-clouds", haze: (0.51, 0.54, 0.54), sun: (1, 0.98, 0.94), sunIntensity: 950,
             fill: (0.94, 0.96, 1), fillIntensity: 360),
        Look(file: "sky-dusk", haze: (0.62, 0.55, 0.61), sun: (1, 0.86, 0.78), sunIntensity: 850,
             fill: (0.90, 0.88, 1), fillIntensity: 380),
        Look(file: "pano-hills", panorama: true, haze: (0.48, 0.52, 0.45), sun: (1, 0.97, 0.90), sunIntensity: 1050,
             fill: (0.92, 0.95, 1), fillIntensity: 330),
        Look(file: "pano-field", panorama: true, haze: (0.43, 0.46, 0.38), sun: (1, 0.94, 0.84), sunIntensity: 1000,
             fill: (0.92, 0.95, 1), fillIntensity: 340),
        Look(file: "pano-autumn", panorama: true, haze: (0.35, 0.36, 0.35), sun: (1, 0.95, 0.88), sunIntensity: 800,
             fill: (0.92, 0.94, 1), fillIntensity: 400),
        Look(file: "pano-park", panorama: true, haze: (0.50, 0.52, 0.42), sun: (1, 0.96, 0.88), sunIntensity: 1000,
             fill: (0.92, 0.95, 1), fillIntensity: 340),
        // Overcast (ambientCG DayEnvironmentHDRI043): soft sun, more sky light.
        Look(file: "pano-parkland", panorama: true, haze: (0.45, 0.50, 0.40), sun: (1, 1, 0.98), sunIntensity: 650,
             fill: (0.95, 0.97, 1), fillIntensity: 560),
        // Golden hour in the bushveld (Poly Haven lenong_2): warm low sun, cool sky fill.
        Look(file: "pano-sundown", panorama: true, rimRiseM: -4.5, moundScale: 0.45, haze: (0.54, 0.51, 0.42), sun: (1, 0.84, 0.64), sunIntensity: 950,
             fill: (0.82, 0.88, 1), fillIntensity: 380),
    ]

    /// Ridge: open hills, Hollow: a field with a stand of trees, Meadow: overcast parkland, Sundown:
    /// golden-hour bushveld, Texas Star: clear sky over painted trees; other
    /// generated courses by their seed; the practice green, games and menus: the park.
    static func lookIndex(forGreenID id: String, seed: UInt64?) -> Int {
        let l = id.lowercased()
        if l.contains("ridge") { return 3 }
        if l.contains("hollow") { return 4 }
        if l.contains("meadow") { return 7 }
        if l.contains("sundown") { return 8 }
        // Texas Star (owner, Dec 22 2026): clear North Texas sky, warm haze, painted oaks and hills.
        if l.contains("texas") { return 0 }
        if l.hasPrefix("course-") { return Int((seed ?? 0) % UInt64(looks.count)) }
        return 6
    }

    // MARK: Turf

    /// Real turf (owner's picks, ambientCG CC0): Grass005 for the green and collar, cut to
    /// putting length by tiling it small and toned down; Grass004 for the rough.
    static let greenTileM = 0.5
    static let roughTileM = 1.6

    private static var photos: [String: NSImage] = [:]
    static func photo(_ name: String, ext: String = "jpg") -> NSImage? {
        if let p = photos[name] { return p }
        guard let url = Bundle.main.url(forResource: name, withExtension: ext), let img = NSImage(contentsOf: url) else { return nil }
        photos[name] = img
        return img
    }

    static func turf(rough: Bool) -> (albedo: NSImage, normal: NSImage)? {
        let n = rough ? "turf-rough" : "turf-green"
        guard let a = photo(n), let nm = photo(n + "-normal") else { return nil }
        return (a, nm)
    }

    /// Where the rough is, over the terrain's extent (white = rough, black = green and collar,
    /// softened over 0.3 m). Same mapping as the overlay: row 0 is `hi.y`.
    static func roughMask(for green: Green, lo: Vec2, hi: Vec2, pixelsPerM: Double = 24) -> NSImage {
        let w = max(2, Int(((hi.x - lo.x) * pixelsPerM).rounded(.up))), h = max(2, Int(((hi.y - lo.y) * pixelsPerM).rounded(.up)))
        return Textures.image(w, h) { c in
            func pt(_ p: Vec2) -> CGPoint { CGPoint(x: (p.x - lo.x) * pixelsPerM, y: (p.y - lo.y) * pixelsPerM) }
            let path = CGMutablePath()
            if let f = green.outline.first {
                path.move(to: pt(f))
                for p in green.outline.dropFirst() { path.addLine(to: pt(p)) }
                path.closeSubpath()
            }
            c.setFillColor(NSColor.white.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setLineJoin(.round)
            for (extraM, alpha) in [(0.6, 0.35), (0.3, 0.65), (0.0, 1.0)] {
                c.setStrokeColor(NSColor(white: 0, alpha: alpha).cgColor)
                c.setLineWidth(CGFloat((1.8 + extraM) * pixelsPerM))
                c.addPath(path)
                c.strokePath()
            }
            c.setFillColor(NSColor.black.cgColor)
            c.addPath(path)
            c.fillPath()
        }
    }

    /// The terrain shows the rough's turf where the mask says rough, sampled by world position
    /// exactly like the rolling ground outside, so the two meet without a seam.
    static func blendRough(into m: SCNMaterial, green: Green, lo: Vec2, hi: Vec2) {
        guard let rough = turf(rough: true) else { return }
        let tex = SCNMaterialProperty(contents: rough.albedo)
        tex.wrapS = .repeat
        tex.wrapT = .repeat
        tex.mipFilter = .linear
        let mask = SCNMaterialProperty(contents: roughMask(for: green, lo: lo, hi: hi))
        m.setValue(tex, forKey: "roughTex")
        m.setValue(mask, forKey: "roughMask")
        m.setValue(NSValue(scnVector4: SCNVector4(CGFloat(lo.x), CGFloat(lo.y), CGFloat(1 / (hi.x - lo.x)), CGFloat(1 / (hi.y - lo.y)))),
                   forKey: "maskRect")
        m.setValue(NSNumber(value: Float(1 / roughTileM)), forKey: "roughScale")
        m.shaderModifiers = [.surface: """
        #pragma arguments
        texture2d<float> roughTex;
        texture2d<float> roughMask;
        float4 maskRect;
        float roughScale;
        #pragma body
        constexpr sampler rs(filter::linear, mip_filter::linear, address::repeat);
        constexpr sampler ms(filter::linear, address::clamp_to_edge);
        float4 wp = scn_frame.inverseViewTransform * float4(_surface.position, 1.0);
        float2 g = float2(-wp.z, -wp.x);
        float2 muv = float2((g.x - maskRect.x) * maskRect.z, 1.0 - (g.y - maskRect.y) * maskRect.w);
        float k = roughMask.sample(ms, muv).r;
        float3 r = roughTex.sample(rs, float2(wp.x, wp.z) * roughScale).rgb;
        _surface.diffuse.rgb = mix(_surface.diffuse.rgb, r, k);
        """]
    }

    /// The look of the green being built (set by SceneKitGreen before it builds the surroundings).
    static var current: Look = looks[6]

    private static var photoCache: [String: NSImage] = [:]
    /// The look's photo, or the drawn sky if the file is missing.
    static func skyImage(_ look: Look) -> Any {
        if let c = photoCache[look.file] { return c }
        guard let url = Bundle.main.url(forResource: look.file, withExtension: "jpg"), let img = NSImage(contentsOf: url) else {
            return sky()
        }
        photoCache[look.file] = img
        return img
    }

    /// Four kinds of tree, two of each, side by side: 4 × 512 wide, 2 × 1024 tall.
    static let atlasCols = 4, atlasRows = 2
    static func treeAtlas() -> CGImage {
        image("trees") {
            let cw = 512, ch = 1024
            var atlas = PixelImage(width: cw * atlasCols, height: ch * atlasRows)
            for row in 0..<atlasRows {
                for col in 0..<atlasCols {
                    let t = ProcGen.tree(ProcGen.TreeKind(rawValue: col)!, width: cw, height: ch, seed: UInt64(11 + 37 * row))
                    for y in 0..<ch {
                        let src = y * cw * 4
                        let dst = ((row * ch + y) * atlas.width + col * cw) * 4
                        atlas.rgba.replaceSubrange(dst..<(dst + cw * 4), with: t.rgba[src..<(src + cw * 4)])
                    }
                }
            }
            return atlas
        }
    }

    // MARK: Scene pieces

    /// Fog fades the distance into the horizon's haze (the sky itself isn't fogged).
    static func applyAtmosphere(to scene: SCNScene, haze h: (Double, Double, Double) = ProcGen.horizon, panorama: Bool = false) {
        scene.fogColor = NSColor(calibratedRed: h.0, green: h.1, blue: h.2, alpha: 1)
        // Owner, build 74: the haze was washing the pictures out. Lighter now: a photo backdrop
        // carries its own atmosphere, so the ground in front of it gets only a touch.
        scene.fogStartDistance = panorama ? 60 : 55
        scene.fogEndDistance = panorama ? 1100 : 900
        scene.fogDensityExponent = 1
    }

    /// The tree line and hills behind everything: cylinders around the origin (the green's
    /// middle is close to it), drawn before the ground and never in front of anything.
    static func backdrop(baseHeight: Double) -> SCNNode {
        let root = SCNNode()
        func ring(_ img: CGImage, radius: Double, height: Double, bottom: Double, repeats: Double, order: Int) -> SCNNode {
            let cyl = SCNCylinder(radius: CGFloat(radius), height: CGFloat(height))
            cyl.radialSegmentCount = 120
            let m = SCNMaterial()
            m.diffuse.contents = img
            m.diffuse.wrapS = .repeat
            m.diffuse.mipFilter = .linear
            m.diffuse.contentsTransform = SCNMatrix4MakeScale(CGFloat(repeats), 1, 1)
            m.lightingModel = .constant
            m.isDoubleSided = true
            m.transparencyMode = .aOne
            m.writesToDepthBuffer = false
            cyl.materials = [m, clear(), clear()]
            let n = SCNNode(geometry: cyl)
            n.position = SCNVector3(0, CGFloat(baseHeight + bottom + height / 2), 0)
            n.renderingOrder = order
            n.castsShadow = false
            return n
        }
        root.addChildNode(ring(image("hills") { ProcGen.hills(width: 4096, height: 512) },
                               radius: hillsRadiusM, height: 75, bottom: -12, repeats: 2, order: -20))
        // Tree line: the owner's park photo (Poly Haven je_gray_02, CC0) with its sky keyed out,
        // rows spaced so each sits at its true angle: 1° below the horizon to 40° above, the top
        // faded. Falls back to the painted strip.
        if let url = Bundle.main.url(forResource: "treeline-park", withExtension: "png"), let photo = NSImage(contentsOf: url),
           let cg = photo.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let r = treeLineRadiusM
            let below = r * tan(1 * Double.pi / 180), above = r * tan(40 * Double.pi / 180)
            root.addChildNode(ring(cg, radius: r, height: below + above, bottom: eyeHeightM - below, repeats: 1, order: -10))
        } else {
            root.addChildNode(ring(image("treeline") { ProcGen.treeLine(width: 4096, height: 512) },
                                   radius: treeLineRadiusM, height: 22, bottom: -5, repeats: 3, order: -10))
        }
        return root
    }

    /// Ground outside the green's terrain: a disc out to the tree line, just under the terrain
    /// inside its rectangle, rolling into mounds once well clear of it. Returns its height too,
    /// so trees stand on it and the camera stays above it.
    static func outerGround(green g: Green, baseHeight: Double) -> (node: SCNNode, height: (Vec2) -> Double) {
        let lo = g.heights.origin, hi = g.heights.maxCorner
        let center = (lo + hi) * 0.5
        let big = ProcGen.Noise(seed: (g.seed ?? 7) &+ 101), small = ProcGen.Noise(seed: (g.seed ?? 7) &+ 202)
        func outside(_ p: Vec2) -> Double {
            let dx = max(lo.x - p.x, 0, p.x - hi.x), dy = max(lo.y - p.y, 0, p.y - hi.y)
            return (dx * dx + dy * dy).squareRoot()
        }
        func height(_ p: Vec2) -> Double {
            let d = outside(p)
            let w = ProcGen.smooth(4, 26, d)
            let mounds = current.moundScale * 3.2 * (big.fbm(p.x / 30 + 50, p.y / 30 + 50, octaves: 4) - 0.42)
                + current.moundScale * 0.5 * (small.fbm(p.x / 8 + 9, p.y / 8 + 9, octaves: 2) - 0.5)
            let r = (p - center).length
            // Rises toward the tree line, so the trees' feet are hidden behind the ground.
            // A panorama's landscape starts at the horizon: the ground's edge rises to about eye
            // height so the photo's own near ground never shows.
            let rise = (current.rimRiseM ?? (current.panorama ? eyeHeightM : 3.5)) * ProcGen.smooth(50, groundRadiusM, r)
            return baseHeight - 0.03 + w * (mounds + rise)
        }
        // Rings closer together near the green.
        var radii: [Double] = [0]
        var r = 1.0
        while r < groundRadiusM {
            radii.append(r)
            r += max(1.0, r * 0.07)
        }
        radii.append(groundRadiusM)
        let segs = 128
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], uv0: [CGPoint] = [], uv1: [CGPoint] = []
        func add(_ p: Vec2) {
            let h = height(p)
            let e = 0.5
            let hx = (height(p + Vec2(e, 0)) - height(p - Vec2(e, 0))) / (2 * e)
            let hy = (height(p + Vec2(0, e)) - height(p - Vec2(0, e))) / (2 * e)
            // Scene: x = −y, z = −x; normal (−∂h/∂X, 1, −∂h/∂Z) with ∂/∂X = −∂/∂y, ∂/∂Z = −∂/∂x.
            let n = SIMD3<Double>(hy, 1, hx)
            let l = simd_length(n)
            verts.append(SCNVector3(CGFloat(-p.y), CGFloat(h), CGFloat(-p.x)))
            normals.append(SCNVector3(CGFloat(n.x / l), CGFloat(n.y / l), CGFloat(n.z / l)))
            uv0.append(CGPoint(x: -p.y, y: -p.x))
            uv1.append(CGPoint(x: 0.5 + (p.x - center.x) / (2 * groundRadiusM), y: 0.5 + (p.y - center.y) / (2 * groundRadiusM)))
        }
        add(center)
        for k in 1..<radii.count {
            for i in 0..<segs {
                let a = Double(i) / Double(segs) * 2 * .pi
                add(center + Vec2(cos(a), sin(a)) * radii[k])
            }
        }
        var idx: [Int32] = []
        for i in 0..<segs { idx += [0, Int32(1 + i), Int32(1 + (i + 1) % segs)] }
        for k in 1..<(radii.count - 1) {
            let r0 = Int32(1 + (k - 1) * segs), r1 = Int32(1 + k * segs)
            for i in 0..<segs {
                let i0 = Int32(i), i1 = Int32((i + 1) % segs)
                idx += [r0 + i0, r1 + i0, r0 + i1, r0 + i1, r1 + i0, r1 + i1]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals),
                                        SCNGeometrySource(textureCoordinates: uv0), SCNGeometrySource(textureCoordinates: uv1)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let real = turf(rough: true)
        let m = SceneKitGreen.turfMaterial(tint: nil, tileM: real == nil ? 1.5 : roughTileM, albedo: real?.albedo, normal: real?.normal)
        m.multiply.contents = image("ground") { ProcGen.groundVariation() }
        m.multiply.mappingChannel = 1
        m.multiply.mipFilter = .linear
        m.isDoubleSided = true
        geo.materials = [m]
        let node = SCNNode(geometry: geo)
        node.castsShadow = false
        return (node, height)
    }

    /// Alpha-tested foliage: pixels under half coverage are dropped, the rest drawn opaque, so
    /// cards sort with the depth buffer like solid geometry.
    private static func cutout(_ img: CGImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = img
        m.diffuse.mipFilter = .linear
        m.diffuse.wrapS = .clamp
        m.diffuse.wrapT = .clamp
        m.isDoubleSided = true
        m.blendMode = .replace
        m.writesToDepthBuffer = true
        m.readsFromDepthBuffer = true
        // Kept pixels are written fully opaque: left at their partial alpha, edges came out white
        // where the picture is composited (build 65's snapshots: white rims, white grass tufts).
        m.shaderModifiers = [.fragment: "if (_output.color.a < 0.4) discard_fragment();\n_output.color.a = 1.0;"]
        return m
    }

    /// Crossed cards: three vertical quads through the same axis, 60° apart, normals up (lit
    /// like the ground: the painting carries its own light and shade).
    private struct Cards {
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], uv: [CGPoint] = [], idx: [Int32] = []

        mutating func add(at base: SIMD3<Double>, width: Double, height: Double, turn: Double, planes: Int,
                          u0: Double, u1: Double, v0: Double, v1: Double) {
            for k in 0..<planes {
                let a = turn + Double(k) * Double.pi / Double(planes)
                let dx = cos(a) * width / 2, dz = sin(a) * width / 2
                let i = Int32(verts.count)
                let corners: [(Double, Double, Double, Double, Double)] = [
                    (-dx, 0, -dz, u0, v1), (dx, 0, dz, u1, v1), (dx, height, dz, u1, v0), (-dx, height, -dz, u0, v0),
                ]
                for c in corners {
                    verts.append(SCNVector3(CGFloat(base.x + c.0), CGFloat(base.y + c.1), CGFloat(base.z + c.2)))
                    normals.append(SCNVector3(0, 1, 0))
                    uv.append(CGPoint(x: c.3, y: c.4))
                }
                idx += [i, i + 1, i + 2, i, i + 2, i + 3]
            }
        }

        func node(_ material: SCNMaterial) -> SCNNode {
            let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals),
                                            SCNGeometrySource(textureCoordinates: uv)],
                                  elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
            geo.materials = [material]
            let n = SCNNode(geometry: geo)
            n.castsShadow = false
            return n
        }
    }

    /// Trees in loose groups from just past the drawn ground out toward the tree line, and long
    /// fescue in patches on the rough. Placed from the green's seed: a course looks the same
    /// every time.
    static func vegetation(green g: Green, height: (Vec2) -> Double) -> SCNNode {
        let root = SCNNode()
        var rng = ProcGen.RNG(state: (g.seed ?? 7) &+ 0x7EE5)
        let lo = g.heights.origin, hi = g.heights.maxCorner
        let center = (lo + hi) * 0.5
        let half = max(hi.x - lo.x, hi.y - lo.y) / 2
        func outside(_ p: Vec2) -> Double {
            let dx = max(lo.x - p.x, 0, p.x - hi.x), dy = max(lo.y - p.y, 0, p.y - hi.y)
            return (dx * dx + dy * dy).squareRoot()
        }
        func world(_ p: Vec2, _ lift: Double) -> SIMD3<Double> { SIMD3(-p.y, height(p) + lift, -p.x) }

        // Trees: groups around the ring, a few singles nearer.
        var trees = Cards()
        let groups = 12
        for gi in 0..<groups {
            let a = (Double(gi) + rng.uniform(-0.3, 0.3)) / Double(groups) * 2 * .pi
            let d = half + rng.uniform(32, 80)
            let gc = center + Vec2(cos(a), sin(a)) * d
            let count = Int(rng.uniform(3, 9))
            for _ in 0..<count {
                let p = gc + Vec2(rng.uniform(-12, 12), rng.uniform(-12, 12))
                guard outside(p) > 26, (p - center).length < groundRadiusM - 6 else { continue }
                addTree(&trees, at: world(p, -0.3), rng: &rng)
            }
        }
        if !current.panorama { root.addChildNode(trees.node(cutout(treeAtlas()))) }

        // Fescue: tufts where a patch noise is high, from 4 m past the drawn ground outward.
        var grass = Cards()
        let patch = ProcGen.Noise(seed: (g.seed ?? 7) &+ 55)
        var placed = 0, tries = 0
        while placed < 2200, tries < 30000 {
            tries += 1
            let a = rng.uniform(0, 2 * .pi)
            let p = center + Vec2(cos(a), sin(a)) * rng.uniform(half, 75)
            guard outside(p) > 4 else { continue }
            let pv = patch.fbm(p.x / 9 + 3, p.y / 9 + 3, octaves: 3)
            guard pv > 0.52 || (pv > 0.45 && rng.uniform(0, 1) < 0.15) else { continue }
            let s = rng.uniform(0.6, 1.1) * (0.7 + 0.6 * ProcGen.smooth(0.5, 0.7, pv))
            grass.add(at: world(p, -0.05), width: 1.2 * s, height: 1.1 * s, turn: rng.uniform(0, .pi), planes: 2,
                      u0: 0, u1: 1, v0: 0, v1: 1)
            placed += 1
        }
        // The owner's fescue cutout; the drawn tuft if it's missing.
        let tuft: CGImage
        if let url = Bundle.main.url(forResource: "fescue", withExtension: "png"), let img = NSImage(contentsOf: url),
           let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            tuft = cg
        } else {
            tuft = image("tuft") { ProcGen.tuft() }
        }
        root.addChildNode(grass.node(cutout(tuft)))
        return root
    }

    private static func addTree(_ cards: inout Cards, at base: SIMD3<Double>, rng: inout ProcGen.RNG) {
        let col = Int(rng.next() % UInt64(atlasCols)), row = Int(rng.next() % UInt64(atlasRows))
        let h = rng.uniform(9, 19) * (col == 2 ? 1.15 : 1)
        let u0 = Double(col) / Double(atlasCols), v0 = Double(row) / Double(atlasRows)
        // Mirror half of them for variety.
        let flip = rng.next() % 2 == 0
        let du = 1 / Double(atlasCols)
        cards.add(at: base, width: h / 2, height: h, turn: rng.uniform(0, .pi), planes: 3,
                  u0: flip ? u0 + du : u0, u1: flip ? u0 : u0 + du, v0: v0 + 0.002, v1: v0 + 1 / Double(atlasRows) - 0.002)
    }

    private static func clear() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = NSColor.clear
        m.transparency = 0
        return m
    }
}
