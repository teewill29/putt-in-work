import XCTest
@testable import PuttCore

final class CameraModeTests: XCTestCase {
    func testPrefersHighestFpsAt1080pOrMore() {
        let modes = [
            CameraMode(width: 1280, height: 720, maxFps: 120),
            CameraMode(width: 1920, height: 1080, maxFps: 30),
            CameraMode(width: 1920, height: 1080, maxFps: 60),
            CameraMode(width: 3840, height: 2160, maxFps: 30),
        ]
        XCTAssertEqual(CameraModeSelector.best(from: modes), CameraMode(width: 1920, height: 1080, maxFps: 60))
    }

    func testTieAtHDGoesToSmallerResolution() {
        let modes = [
            CameraMode(width: 3840, height: 2160, maxFps: 30),
            CameraMode(width: 1920, height: 1080, maxFps: 29.97),
        ]
        XCTAssertEqual(CameraModeSelector.best(from: modes)?.width, 1920)
    }

    func testFallsBackWhenNothingReaches1080p() {
        let modes = [
            CameraMode(width: 640, height: 480, maxFps: 30),
            CameraMode(width: 1280, height: 720, maxFps: 30),
            CameraMode(width: 320, height: 240, maxFps: 15),
        ]
        XCTAssertEqual(CameraModeSelector.best(from: modes), CameraMode(width: 1280, height: 720, maxFps: 30))
    }

    func testEmpty() {
        XCTAssertNil(CameraModeSelector.best(from: []))
    }

    func testSummarizeKeepsBestFpsPerResolution() {
        let modes = [
            CameraMode(width: 1920, height: 1080, maxFps: 30),
            CameraMode(width: 1280, height: 720, maxFps: 60),
            CameraMode(width: 1920, height: 1080, maxFps: 60),
            CameraMode(width: 1280, height: 720, maxFps: 30),
        ]
        XCTAssertEqual(CameraModeSelector.summarize(modes), [
            CameraMode(width: 1280, height: 720, maxFps: 60),
            CameraMode(width: 1920, height: 1080, maxFps: 60),
        ])
    }

    func testDescription() {
        XCTAssertEqual(CameraMode(width: 1920, height: 1080, maxFps: 60).description, "1920×1080 @ 60 fps")
        XCTAssertEqual(CameraMode(width: 1920, height: 1080, maxFps: 29.97).description, "1920×1080 @ 29.97 fps")
    }
}
