import AppKit
import PuttCore
import SwiftUI

/// `Putt In Work --snapshots DIR` renders the TV's green to PNGs and quits. The CI runs it after
/// each Mac build and uploads the images, so the look can be checked without the owner's TV.
@MainActor
enum SnapshotRunner {
    static func runIfAsked() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshots"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var log: [String] = []
        let r = SceneKitGreen()
        r.animatesCamera = false

        func save(_ name: String, size: CGSize = CGSize(width: 1920, height: 1080), jpeg: Bool = false) {
            let (img, how) = r.snapshot(size: size)
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
                                  : rep.representation(using: .png, properties: [:]) else {
                log.append("\(name): failed (\(how))")
                return
            }
            do {
                try data.write(to: dir.appendingPathComponent(name + (jpeg ? ".jpg" : ".png")))
                log.append("\(name): ok (\(how))")
            } catch {
                log.append("\(name): write failed \(error)")
            }
        }

        // Drill: flat practice green, 10 ft, then a climb rung with its zone ring.
        let ten = Units.meters(fromFeet: 10)
        r.load(green: PlayController.practiceGreen, id: "practice")
        r.place(ball: .zero, cup: Vec2(ten, 0), aim: Vec2(ten, 0))
        save("drill-10ft")
        let thirty = Units.meters(fromFeet: 30)
        r.zoneRadiusM = DistanceDrill.climbZoneM(forDistanceM: thirty)
        r.place(ball: .zero, cup: Vec2(thirty, 0), aim: Vec2(thirty, 0))
        save("climb-30ft")

        // Course select (TV screen with its SwiftUI layer composited over the aerial), hole 1 of each course.
        for (ci, entry) in PlayController.courses.enumerated() {
            guard let data = try? Data(contentsOf: entry.url), let course = try? Course.decoded(data),
                  let h = course.holes.first else { continue }
            let g = course.green(for: h)
            let cup = g.cups[h.cupIndex]
            r.load(green: g, id: "select-\(ci)")
            r.showOverview(ball: h.start, cup: cup)
            let model = CourseSelectModel.make(course: course, names: PlayController.courses.map(\.name), index: ci, hole: 0,
                                               stimpFt: 10, gimmeFt: 2,
                                               ballPoint: r.overviewScreenPoint(of: h.start, aspect: 16.0 / 9.0),
                                               cupPoint: r.overviewScreenPoint(of: cup, aspect: 16.0 / 9.0), loading: false)
            let name = "select-\(entry.name.lowercased())"
            let (scene, how) = r.snapshot(size: CGSize(width: 1920, height: 1080))
            let renderer = ImageRenderer(content: CourseSelectView(model: model).frame(width: 1920, height: 1080))
            renderer.scale = 1
            guard let scene, let overlay = renderer.nsImage else {
                log.append("\(name): failed (\(how), overlay \(renderer.nsImage == nil ? "missing" : "ok"))")
                continue
            }
            let out = NSImage(size: NSSize(width: 1920, height: 1080))
            out.lockFocus()
            scene.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080))
            overlay.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080))
            out.unlockFocus()
            if let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) {
                try? jpg.write(to: dir.appendingPathComponent(name + ".jpg"))
                log.append("\(name): ok (\(how))")
            }
        }

        // Every hole of every saved course: the player's view (grid on, 2 ft gimme ring) and from above.
        let small = CGSize(width: 960, height: 540)
        for (ci, entry) in PlayController.courses.enumerated() {
            guard let data = try? Data(contentsOf: entry.url), let course = try? Course.decoded(data) else {
                log.append("\(entry.name): could not load")
                continue
            }
            for (hi, hole) in course.holes.enumerated() {
                let g = course.green(for: hole)
                let cup = g.cups[hole.cupIndex]
                let tag = String(format: "c%d-%@-h%02d", ci + 1, entry.name.lowercased(), hi + 1)
                r.zoneRadiusM = Units.meters(fromFeet: 2)
                r.load(green: g, id: tag)
                r.slopeGridVisible = true
                r.place(ball: hole.start, cup: cup, aim: cup)
                save(tag, size: small, jpeg: true)
                if hi == 0 {
                    r.slopeGridVisible = false
                    save(tag + "-nogrid", size: small, jpeg: true)
                    r.slopeGridVisible = true
                }
                r.lookTopDown()
                save(tag + "-top", size: small, jpeg: true)
                var line = String(format: "%@ hole %d: %.1f ft, rise %.1f in, par %d", entry.name, hi + 1,
                                  Units.feet(fromMeters: (cup - hole.start).length),
                                  Units.inches(fromMeters: g.rise(from: hole.start, to: cup)), hole.par)
                // The read trainer's answer for this putt (stimp 10, 1 ft past), as a sanity check.
                if hi < 3, let read = ReadSolver.solve(green: g, ball: hole.start, cup: cup) {
                    line += String(format: " · read: plays like %.1f ft, aim %.1f in %@", Units.feet(fromMeters: read.feelM),
                                   Units.inches(fromMeters: abs(read.aimOffsetM)), read.aimOffsetM >= 0 ? "left" : "right")
                }
                log.append(line)
            }
        }
        try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        print(log.joined(separator: "\n"))
        return true
    }
}
