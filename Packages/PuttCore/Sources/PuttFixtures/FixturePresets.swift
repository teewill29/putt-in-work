import Foundation

/// Camera setups that resemble the owner's rig. Values are plausible, not measured.
public enum FixtureCameraPreset: String, CaseIterable, Codable, Sendable {
    /// GoPro 2.7K60, Linear lens (mild residual distortion).
    case goPro27K60Linear
    /// GoPro 2.7K60, Wide lens (fisheye).
    case goPro27K60Wide
    /// USB webcam mode, 1080p30, wide lens with strong barrel distortion.
    case webcam1080p30

    public var fps: Double {
        switch self {
        case .goPro27K60Linear, .goPro27K60Wide: return 59.94
        case .webcam1080p30: return 29.97
        }
    }

    public var exposureSec: Double {
        switch self {
        case .goPro27K60Linear, .goPro27K60Wide: return 1.0 / 480
        case .webcam1080p30: return 1.0 / 250
        }
    }

    /// Camera ~1 m above the mat, centered over the tracking zone (x ≈ 0.25 m).
    public func camera(heightM: Double = 1.0, tiltXRad: Double = 0.004, tiltYRad: Double = -0.006, yawRad: Double = 0.003) -> FixtureCamera {
        let rot = FixtureCamera.overheadRotation(tiltXRad: tiltXRad, tiltYRad: tiltYRad, yawRad: yawRad)
        let pos = Vec3(0.25, 0.01, heightM)
        switch self {
        case .goPro27K60Linear:
            return FixtureCamera(width: 2704, height: 1520, fx: 1480, fy: 1480, cx: 1355.1, cy: 757.6,
                                 distortion: .brown(k1: -0.06, k2: 0.025, p1: 0.0004, p2: -0.0003, k3: 0),
                                 rotation: rot, position: pos, readoutSec: 0.010)
        case .goPro27K60Wide:
            return FixtureCamera(width: 2704, height: 1520, fx: 1190, fy: 1190, cx: 1349.3, cy: 762.4,
                                 distortion: .fisheye(k1: 0.05, k2: -0.012, k3: 0.003, k4: -0.0004),
                                 rotation: rot, position: pos, readoutSec: 0.010)
        case .webcam1080p30:
            return FixtureCamera(width: 1920, height: 1080, fx: 1010, fy: 1010, cx: 962.4, cy: 537.8,
                                 distortion: .brown(k1: -0.28, k2: 0.09, p1: 0.0006, p2: 0.0002, k3: -0.012),
                                 rotation: rot, position: pos, readoutSec: 0.022)
        }
    }
}

public extension FixtureSpec {
    /// A putt clip: 0.2 s before impact until the ball is ~0.7 m out (or 1.5 s).
    static func putt(preset: FixtureCameraPreset, speedMps: Double, directionRad: Double,
                     decelMps2: Double = 0.6, withPutter: Bool = true, seed: UInt64 = 1) -> FixtureSpec {
        let impact = 0.2
        let ball = BallMotion(directionRad: directionRad, launchSpeedMps: speedMps, decelMps2: decelMps2, impactTimeSec: impact)
        // Time to cover 0.7 m: solve 0.7 = v t − ½ a t².
        let disc = speedMps * speedMps - 2 * decelMps2 * 0.7
        let tCross = disc > 0 ? (speedMps - disc.squareRoot()) / decelMps2 : 1.5
        let duration = impact + min(tCross, 1.5) + 0.05
        let putter = withPutter
            ? PutterMotion(impactSpeedMps: speedMps / 1.3, impactTimeSec: impact, impactFaceX: -FixtureConstants.ballRadiusM, centerY: 0)
            : nil
        var spec = FixtureSpec(name: "\(preset.rawValue)-\(String(format: "%.2f", speedMps))mps-\(String(format: "%+.2f", directionRad * 180 / .pi))deg",
                               camera: preset.camera(), ball: ball, putter: putter, fps: preset.fps,
                               frameCount: Int((duration * preset.fps).rounded(.up)), startTimeSec: 0,
                               exposureSec: preset.exposureSec)
        spec.seed = seed
        spec.crop = trackingZoneCrop(camera: spec.camera)
        return spec
    }

    /// Sensor rectangle covering the mat from 0.15 m behind address to 0.75 m in front,
    /// 0.25 m either side of the target line.
    static func trackingZoneCrop(camera: FixtureCamera) -> PixelRect {
        var us: [Double] = [], vs: [Double] = []
        for i in 0...8 {
            for j in 0...4 {
                let x = -0.15 + 0.9 * Double(i) / 8, y = -0.25 + 0.5 * Double(j) / 4
                if let p = camera.project(Vec3(x, y, 0)) {
                    us.append(p.u)
                    vs.append(p.v)
                }
            }
        }
        let x0 = max(0, Int(floor(us.min() ?? 0))), x1 = min(camera.width, Int(ceil(us.max() ?? Double(camera.width))))
        let y0 = max(0, Int(floor(vs.min() ?? 0))), y1 = min(camera.height, Int(ceil(vs.max() ?? Double(camera.height))))
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}
