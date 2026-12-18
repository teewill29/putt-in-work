import Foundation
import XCTest
@testable import PuttCore

/// Build 80 (owner's Dec 18 session): putts lost 0.13–0.17 s after impact, where the ball crossed
/// the printed 3 ft mark, were fitted with a straight line whose mean (skid) speed was taken as
/// the roll. They showed about 30 % too much launch speed and rolled 1.6–1.8× too far.
final class ShortTrackTests: XCTestCase {
    static let realShots = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("fixtures/real-shots")

    static func bundles(_ subs: [String]) throws -> [(String, ShotBundle)] {
        var out: [(String, ShotBundle)] = []
        for sub in subs {
            let files = try FileManager.default.contentsOfDirectory(at: realShots.appendingPathComponent(sub), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            for f in files { out.append((sub + "/" + f.lastPathComponent, try ShotBundle.decode(Data(contentsOf: f)))) }
        }
        return out
    }

    /// Every long putt cut to the frames a lost one keeps (the first 0.10–0.17 s after impact)
    /// must give the same launch speed and roll-out as the whole track.
    func testCutTracksMatchTheWholeTrack() throws {
        var launchErr: [Double] = [], rollErr: [Double] = []
        for (label, b) in try Self.bundles(["2026-12-16-build52", "2026-12-16-build59", "2026-12-16-build61", "2026-12-18-build80"]) {
            guard case .success(let full) = b.refit(), full.pointCount >= 20, let addr = b.report.address else { continue }
            let pts = BallTracker.clearOfEdges(b.report.points, roi: b.roi, ballRadiusPx: b.ballRadiusPx)
            for cutSec in [0.10, 0.13, 0.17] {
                let cut = pts.filter { $0.timestampSec - full.impactTimeSec <= cutSec }
                guard cut.count >= ShotFit.minPoints, case .success(let m) = ShotFit.fit(points: cut, address: addr.mat) else { continue }
                let el = m.speedMps / full.speedMps - 1, er = m.rollOutSpeedMps / full.rollOutSpeedMps - 1
                launchErr.append(el)
                if ProcessInfo.processInfo.environment["CUT_DEBUG"] != nil {
                    print(String(format: "CUTDBG %.2f %d %.4f %.4f %.2f %.2f %@", cutSec, cut.count, el, er, m.skidDecelMps2 ?? -1, full.speedMps, label))
                }
                rollErr.append(er)
                if abs(er) > 0.08 {
                    print(String(format: "cut %@ at %.2f s (%d pts): launch %.2f vs %.2f, roll-out %.3f vs %.3f",
                                 label, cutSec, cut.count, m.speedMps, full.speedMps, m.rollOutSpeedMps, full.rollOutSpeedMps))
                }
            }
        }
        func stats(_ x: [Double]) -> (Double, Double) {
            let m = x.reduce(0, +) / Double(x.count)
            return (m, (x.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(x.count)).squareRoot())
        }
        let (lm, ls) = stats(launchErr), (rm, rs) = stats(rollErr)
        print(String(format: "cut tracks (%d): launch %+.1f %% ± %.1f %%, roll-out %+.1f %% ± %.1f %%", launchErr.count, 100 * lm, 100 * ls, 100 * rm, 100 * rs))
        XCTAssertGreaterThan(launchErr.count, 100)
        XCTAssertEqual(lm, 0, accuracy: 0.03)
        XCTAssertEqual(rm, 0, accuracy: 0.03)
        XCTAssertLessThan(rs, 0.06)
    }

    func testSkidDecelStats() throws {
        var a: [Double] = [], ratio: [Double] = []
        for (_, b) in try Self.bundles(["2026-12-16-build52", "2026-12-16-build59", "2026-12-16-build61", "2026-12-18-build80"]) {
            guard case .success(let m) = b.refit(), m.pointCount >= 20, let s = m.skidDecelMps2 else { continue }
            a.append(s)
            if let r = m.rollSpeedMps, let x = m.extrapolatedSpeedMps { ratio.append(r / x) }
        }
        a.sort()
        print("skid decels:", a.count, "median", a[a.count / 2], "p25", a[a.count / 4], "p75", a[3 * a.count / 4], "mean", a.reduce(0, +) / Double(a.count))
        ratio.sort()
        print("roll/extrap:", ratio[ratio.count / 2], ratio.reduce(0, +) / Double(ratio.count))
    }

    func testBuild80() throws {
        var launches: [String: Double] = [:]
        for (label, b) in try Self.bundles(["2026-12-18-build80"]) {
            switch b.refit() {
            case .success(let m):
                let was = b.report.measurement
                print(String(format: "b80 %@: %d pts, launch %.2f (build 80: %.2f), roll-out %.3f (build 80: %.3f), skid %.2f m/s² for %.3f s, along %.2f mm",
                             label, m.pointCount, m.speedMps, was?.speedMps ?? -1.0,
                             m.rollOutSpeedMps, was?.rollOutSpeedMps ?? -1.0, m.skidDecelMps2 ?? -1.0, m.skidSec ?? -1.0, m.alongRmsM * 1000))
                XCTAssertEqual(m.speedMps / m.rollOutSpeedMps, 1.33, accuracy: 0.07, label)
                launches[label.suffix(13).prefix(8).description] = m.speedMps
            case .failure(let e):
                print("b80 \(label): \(e)")
            }
        }
        // Shot 1 (lost after 0.13 s) was struck like shot 2 (seen 0.43 s): build 80 showed 9.0
        // against 7.3 mph. Now within a few percent of each other.
        XCTAssertEqual(try XCTUnwrap(launches["shot-001"]) / XCTUnwrap(launches["shot-002"]), 1, accuracy: 0.05)
        XCTAssertEqual(launches.count, 9)
    }
}
