import XCTest
@testable import PuttCore

final class PlannedCourseTests: XCTestCase {
    func testEachHolesFirstPuttIsInItsOwnRange() {
        let ft = Units.meters(fromFeet:)
        let bands = [ft(28)...ft(55), ft(12)...ft(32), ft(6)...ft(16)]
        let c = Course.planned(seed: 7, bandsM: bands)
        XCTAssertEqual(c.holes.count, 3)
        for (h, band) in zip(c.holes, bands) {
            let d = (c.green(for: h).cups[h.cupIndex] - h.start).length
            XCTAssertTrue(band.contains(d), "\(Units.feet(fromMeters: d)) ft not in its range")
            XCTAssertEqual(h.par, Course.par(forFirstPuttM: d))
        }
    }

    func testGeneratedIsAPlanWithOneRange() {
        let a = Course.generated(seed: 11, holes: 4)
        let b = Course.planned(seed: 11, bandsM: Array(repeating: Units.meters(fromFeet: 8)...Units.meters(fromFeet: 70), count: 4))
        XCTAssertEqual(a.holes.map(\.start), b.holes.map(\.start))
        XCTAssertEqual(a.holes.map(\.cupIndex), b.holes.map(\.cupIndex))
    }
}
