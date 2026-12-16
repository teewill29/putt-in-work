import AppKit
import PuttCore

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
        let size = CGSize(width: 1920, height: 1080)
        let r = SceneKitGreen()

        func save(_ name: String) {
            let (img, how) = r.snapshot(size: size)
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                log.append("\(name): failed (\(how))")
                return
            }
            do {
                try png.write(to: dir.appendingPathComponent(name + ".png"))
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
        r.zoneRadiusM = nil

        // Round: the first holes of a fixed course, grid on and off, aim moved, and from above.
        var round = Round(course: Course.generated(seed: 20_261_216, holes: 3))
        for h in 1...3 {
            r.load(green: round.green, id: "hole\(h)")
            r.slopeGridVisible = true
            r.place(ball: round.ball, cup: round.cup, aim: round.aimPoint)
            save("hole\(h)-grid")
            r.slopeGridVisible = false
            save("hole\(h)-nogrid")
            if h == 1 {
                round.moveAim(leftByM: 2 * Cup.radiusM * 2)
                r.slopeGridVisible = true
                r.setAim(round.aimPoint)
                save("hole1-aim-2cups-left")
                round.resetAim()
            }
            r.slopeGridVisible = true
            r.lookTopDown()
            save("hole\(h)-top")
            log.append(String(format: "hole%d: %.1f ft, rise %.1f in, max slope %.1f%%", h,
                              Units.feet(fromMeters: round.distanceToCupM), Units.inches(fromMeters: round.riseToCupM),
                              100 * GreenGenerator.maxSlope(round.green, around: round.cup, radius: 30)))
            round.nextHole()
        }
        try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        print(log.joined(separator: "\n"))
        return true
    }
}
