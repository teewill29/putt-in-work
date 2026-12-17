import AppKit
import PuttCore
import SceneKit

/// What's around the green: two or three greenside bunkers just past the out-of-bounds line
/// (1.5 m off the green, so they never matter to play) and a ring of 3D trees well back from
/// the green. Placed from the green's seed, so a saved course looks the same every time.
/// Cheap on purpose (Iris Plus 650): low-poly, no shadows cast, one flattened node for the trees.
@MainActor
enum Surroundings {
    static func build(green g: Green, baseHeight: Double, groundHeight: (Vec2) -> Double, realistic: Bool = false) -> SCNNode {
        let root = SCNNode()
        var rng = SplitMix64(seed: (g.seed ?? 7) &+ 0x5EED)
        func uniform(_ a: Double, _ b: Double) -> Double {
            let u: Double = Double(rng.next() % 1_000_000) / 1_000_000
            return a + (b - a) * u
        }

        let lo = g.heights.origin, hi = g.heights.maxCorner
        let center = (lo + hi) * 0.5

        // Bunkers.
        let count = 2 + Int(rng.next() % 2)
        var angles: [Double] = []
        var tries = 0
        while angles.count < count, tries < 40 {
            tries += 1
            let a = uniform(0, 2 * .pi)
            if angles.contains(where: { abs(remainder($0 - a, 2 * .pi)) < 1.4 }) { continue }
            let dir = Vec2(cos(a), sin(a))
            let far = center + dir * 40
            let edge = g.nearestEdgePoint(to: far).point
            let r: Double = uniform(0.65, 0.9)
            let c: Vec2 = edge + dir * (1.55 + 1.3 * r)
            // Keep it on the drawn ground (4 m around the green; build 43's check was too strict
            // and no bunker ever fit) and clear of the out-of-bounds line all round.
            let along = Vec2(-dir.y, dir.x)
            let reach: [Vec2] = [c + along * (2.2 * r), c - along * (2.2 * r), c + dir * (1.3 * r), c - dir * (1.3 * r)]
            let inside = reach.allSatisfy { $0.x > lo.x + 0.2 && $0.x < hi.x - 0.2 && $0.y > lo.y + 0.2 && $0.y < hi.y - 0.2 }
            guard inside, g.nearestEdgePoint(to: c).distanceM > 1.45 + 1.2 * r else { continue }
            angles.append(a)
            root.addChildNode(bunker(center: c, radiusM: r, along: along, seed: rng.next(), groundHeight: groundHeight,
                                     realistic: realistic))
        }

        // The realistic look has its own trees (Scenery.vegetation).
        if realistic { return root }

        // Trees: a loose ring well outside the drawn ground.
        let half = max(hi.x - lo.x, hi.y - lo.y) / 2
        let trees = SCNNode()
        let leafColors = [(0.16, 0.30, 0.12), (0.20, 0.36, 0.14), (0.13, 0.26, 0.13), (0.24, 0.38, 0.16)]
        let leaves = leafColors.map { lambert(NSColor(calibratedRed: $0.0, green: $0.1, blue: $0.2, alpha: 1)) }
        let pine = lambert(NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.13, alpha: 1))
        let bark = lambert(NSColor(calibratedRed: 0.30, green: 0.22, blue: 0.15, alpha: 1))
        let n = 44
        for i in 0..<n {
            let jitter: Double = uniform(-0.35, 0.35)
            let a: Double = (Double(i) + jitter) / Double(n) * 2 * Double.pi
            let d: Double = half + uniform(7, 24)
            let p: Vec2 = center + Vec2(cos(a), sin(a)) * d
            let height = uniform(7, 14)
            let tree = SCNNode()
            tree.position = SCNVector3(CGFloat(-p.y), CGFloat(baseHeight - 0.1), CGFloat(-p.x))
            let trunkFrac: Double = rng.next() % 4 == 0 ? 0.25 : 0.38
            let trunkH: Double = height * trunkFrac
            let trunk = SCNCylinder(radius: CGFloat(0.022 * height), height: CGFloat(trunkH + 0.5))
            trunk.radialSegmentCount = 6
            trunk.materials = [bark]
            let trunkNode = SCNNode(geometry: trunk)
            trunkNode.position = SCNVector3(0, CGFloat((trunkH + 0.5) / 2), 0)
            tree.addChildNode(trunkNode)
            if rng.next() % 4 == 0 {
                // Pine: two stacked cones.
                for (k, frac) in [0.0, 0.3].enumerated() {
                    let coneH = (height - trunkH) * (k == 0 ? 0.75 : 0.6)
                    let cone = SCNCone(topRadius: 0, bottomRadius: CGFloat(height * (k == 0 ? 0.22 : 0.16)), height: CGFloat(coneH))
                    cone.radialSegmentCount = 9
                    cone.materials = [pine]
                    let c = SCNNode(geometry: cone)
                    let cy: Double = trunkH + (height - trunkH) * frac + coneH / 2
                    c.position = SCNVector3(0, CGFloat(cy), 0)
                    tree.addChildNode(c)
                }
            } else {
                // Broadleaf: a few overlapping blobs.
                let crownR = height * uniform(0.2, 0.27)
                for _ in 0..<4 {
                    let s = SCNSphere(radius: CGFloat(crownR * uniform(0.65, 1)))
                    s.segmentCount = 10
                    s.materials = [leaves[Int(rng.next() % UInt64(leaves.count))]]
                    let b = SCNNode(geometry: s)
                    let bx: Double = uniform(-0.5, 0.5) * crownR
                    let by: Double = height - crownR * uniform(0.9, 1.3)
                    let bz: Double = uniform(-0.5, 0.5) * crownR
                    b.position = SCNVector3(CGFloat(bx), CGFloat(by), CGFloat(bz))
                    b.scale = SCNVector3(1, CGFloat(uniform(0.8, 1)), 1)
                    tree.addChildNode(b)
                }
            }
            trees.addChildNode(tree)
        }
        // Not flattened: build 43's flattenedClone() dropped each tree's position and stacked
        // every tree on the green's origin (a trunk in front of the camera on the drill).
        trees.enumerateHierarchy { n, _ in n.castsShadow = false }
        root.addChildNode(trees)
        return root
    }

    /// A sand patch draped on the ground: an irregular oval, darker toward its lip.
    private static func bunker(center c: Vec2, radiusM r: Double, along t: Vec2, seed: UInt64,
                               groundHeight: (Vec2) -> Double, realistic: Bool) -> SCNNode {
        var rng = SplitMix64(seed: seed)
        func phase() -> Double { Double(rng.next() % 6283) / 1000 }
        let p2 = phase(), p3 = phase(), p5 = phase()
        let stretch = 1.35 + Double(rng.next() % 30) / 100
        let tn = t.normalized, nn = Vec2(-tn.y, tn.x)
        let rings = 7, segs = 40
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], colorData: [Float] = [], uv: [CGPoint] = []
        func addVertex(_ p: Vec2, _ shade: Double) {
            verts.append(SCNVector3(CGFloat(-p.y), CGFloat(groundHeight(p) + 0.012), CGFloat(-p.x)))
            normals.append(SCNVector3(0, 1, 0))
            uv.append(CGPoint(x: p.x / 1.5, y: p.y / 1.5))
            // Realistic: the sand texture carries the color; the vertices only shade it.
            if realistic {
                colorData += [Float(shade), Float(shade), Float(shade)]
            } else {
                colorData += [Float(0.88 * shade), Float(0.80 * shade), Float(0.60 * shade)]
            }
        }
        addVertex(c, 1)
        for k in 1...rings {
            let f = Double(k) / Double(rings)
            // Sand lightens toward the middle; the last ring is the dark lip.
            let shade: Double = k == rings ? 0.55 : 1 - 0.12 * f * f
            for i in 0..<segs {
                let a = Double(i) / Double(segs) * 2 * .pi
                let w2: Double = 0.16 * sin(2 * a + p2)
                let w3: Double = 0.09 * sin(3 * a + p3)
                let w5: Double = 0.04 * sin(5 * a + p5)
                let rr: Double = r * f * (1 + w2 + w3 + w5)
                let along: Vec2 = tn * (cos(a) * rr * stretch)
                let across: Vec2 = nn * (sin(a) * rr)
                addVertex(c + along + across, shade)
            }
        }
        var idx: [Int32] = []
        for i in 0..<segs {
            let a = Int32(1 + i), b = Int32(1 + (i + 1) % segs)
            idx += [0, a, b]  // counter-clockwise in green coordinates = facing up in the scene
        }
        for k in 1..<rings {
            let r0 = Int32(1 + (k - 1) * segs), r1 = Int32(1 + k * segs)
            for i in 0..<segs {
                let i0 = Int32(i), i1 = Int32((i + 1) % segs)
                idx += [r0 + i0, r1 + i0, r0 + i1, r0 + i1, r1 + i0, r1 + i1]
            }
        }
        let colorSource = SCNGeometrySource(data: colorData.withUnsafeBufferPointer { Data(buffer: $0) },
                                            semantic: .color, vectorCount: verts.count, usesFloatComponents: true,
                                            componentsPerVector: 3, bytesPerComponent: MemoryLayout<Float>.size,
                                            dataOffset: 0, dataStride: 3 * MemoryLayout<Float>.size)
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals), colorSource,
                                        SCNGeometrySource(textureCoordinates: uv)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = lambert(.white)
        if realistic {
            m.diffuse.contents = Scenery.image("sand") { ProcGen.sand() }
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.diffuse.mipFilter = .linear
        }
        geo.materials = [m]
        let node = SCNNode(geometry: geo)
        node.castsShadow = false
        node.renderingOrder = 1
        return node
    }

    private static func lambert(_ c: NSColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = c
        return m
    }
}
