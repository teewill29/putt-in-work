import Foundation

/// One putt as saved in a session (SPEC.md: session storage, CSV export). SI inside; the CSV
/// carries feet and mph columns too so it opens readably in a spreadsheet.
public struct PuttRecord: Codable, Equatable, Sendable {
    public var time: Date
    /// "drill", "ladder", "climb", "random", "round".
    public var mode: String
    public var hole: Int?
    public var stimpFt: Double
    public var distanceToHoleM: Double
    public var riseM: Double?
    public var launchSpeedMps: Double
    public var rollOutSpeedMps: Double
    public var startLineRad: Double
    public var aimOffsetM: Double?
    public var holed: Bool
    public var rolledM: Double
    public var longM: Double?
    public var leftM: Double?
    public var leaveM: Double
    public var outOfBounds: Bool
    /// Round: stopped in the gimme circle (holed with one more stroke). Nil in drills and old files.
    public var gimme: Bool?
    /// Taken back with a mulligan (Cmd+M: the camera misread it). Kept in the file for diagnosis,
    /// left out of every stat. Nil in older files.
    public var mulligan: Bool?
    /// The putter that hit it (build 82). Nil in older files.
    public var putter: String?

    public init(time: Date, mode: String, hole: Int? = nil, stimpFt: Double, distanceToHoleM: Double, riseM: Double? = nil,
                launchSpeedMps: Double, rollOutSpeedMps: Double, startLineRad: Double, aimOffsetM: Double? = nil, holed: Bool,
                rolledM: Double, longM: Double? = nil, leftM: Double? = nil, leaveM: Double, outOfBounds: Bool = false) {
        self.time = time
        self.mode = mode
        self.hole = hole
        self.stimpFt = stimpFt
        self.distanceToHoleM = distanceToHoleM
        self.riseM = riseM
        self.launchSpeedMps = launchSpeedMps
        self.rollOutSpeedMps = rollOutSpeedMps
        self.startLineRad = startLineRad
        self.aimOffsetM = aimOffsetM
        self.holed = holed
        self.rolledM = rolledM
        self.longM = longM
        self.leftM = leftM
        self.leaveM = leaveM
        self.outOfBounds = outOfBounds
    }

    public init(drill p: DrillPutt, mode: String, stimpFt: Double, time: Date = Date()) {
        self.init(time: time, mode: mode, stimpFt: stimpFt, distanceToHoleM: p.targetM, launchSpeedMps: p.launchSpeedMps,
                  rollOutSpeedMps: p.rollOutSpeedMps, startLineRad: p.startLineRad, holed: p.holed, rolledM: p.rolledM,
                  longM: p.longM, leftM: p.leftM, leaveM: p.leaveM)
    }

    public init(green p: GreenPutt, hole: Int, green g: Green, aimOffsetM: Double, time: Date = Date()) {
        let toCup = p.cup - p.from
        let rest = p.holed ? p.cup : p.roll.finalPosition
        let u = toCup.normalized, n = Vec2(-u.y, u.x)
        self.init(time: time, mode: "round", hole: hole, stimpFt: g.stimpFt, distanceToHoleM: toCup.length,
                  riseM: g.rise(from: p.from, to: p.cup), launchSpeedMps: p.launchSpeedMps, rollOutSpeedMps: p.rollOutSpeedMps,
                  startLineRad: p.startLineRad, aimOffsetM: aimOffsetM, holed: p.holed,
                  rolledM: (rest - p.from).length, longM: p.holed ? 0 : (rest - p.cup).dot(u),
                  leftM: p.holed ? 0 : (rest - p.cup).dot(n), leaveM: p.leaveM, outOfBounds: p.outOfBounds)
        gimme = p.gimme
    }

    /// A free-text CSV field: quoted when it holds a comma or a quote.
    static func csvField(_ s: String) -> String {
        s.contains(",") || s.contains("\"") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    public static let csvHeader = "time,mode,hole,stimp,hole_ft,rise_in,ball_speed_mph,rollout_mps,start_line_deg_left,aim_in_left,holed,rolled_ft,long_ft,left_in,leave_ft,out_of_bounds,gimme,mulligan,putter"

    public var csvLine: String {
        func f(_ v: Double?, _ fmt: String) -> String { v.map { String(format: fmt, $0) } ?? "" }
        let iso = ISO8601DateFormatter().string(from: time)
        return [iso, mode, hole.map(String.init) ?? "", f(stimpFt, "%.1f"),
                f(Units.feet(fromMeters: distanceToHoleM), "%.2f"), f(riseM.map(Units.inches(fromMeters:)), "%.1f"),
                f(launchSpeedMps * 2.236936, "%.2f"), f(rollOutSpeedMps, "%.3f"),
                f(Units.degrees(fromRadians: startLineRad), "%.2f"), f(aimOffsetM.map(Units.inches(fromMeters:)), "%.1f"),
                holed ? "1" : "0", f(Units.feet(fromMeters: rolledM), "%.2f"), f(longM.map(Units.feet(fromMeters:)), "%.2f"),
                f(leftM.map(Units.inches(fromMeters:)), "%.1f"), f(Units.feet(fromMeters: leaveM), "%.2f"),
                outOfBounds ? "1" : "0", gimme.map { $0 ? "1" : "0" } ?? "", mulligan == true ? "1" : "",
                Self.csvField(putter ?? "")].joined(separator: ",")
    }

    public static func csv(_ records: [PuttRecord]) -> String {
        ([csvHeader] + records.map(\.csvLine)).joined(separator: "\n") + "\n"
    }
}

/// The read rule (SPEC.md "Read trainer"): how far a putt plays on the flat, from energy:
/// path length + (5/7)·g·rise / a_r. Exact for this app's physics wherever the slope is.
public enum FeelDistance {
    public static func playsLikeM(pathM: Double, riseM: Double, stimpFt: Double) -> Double {
        pathM + Physics.rollingSlopeFactor * Physics.gravityMps2 * riseM / GreenSpeed.rollingResistanceMps2(stimpFt: stimpFt)
    }
}
