import Foundation

/// One capture mode a camera offers: resolution and its highest frame rate.
public struct CameraMode: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int
    public var maxFps: Double

    public init(width: Int, height: Int, maxFps: Double) {
        self.width = width
        self.height = height
        self.maxFps = maxFps
    }

    public var pixelCount: Int { width * height }

    /// At least 1080p (either orientation).
    public var isAtLeast1080p: Bool { min(width, height) >= 1080 }

    public var description: String {
        let fps = maxFps.rounded() == maxFps ? String(Int(maxFps)) : String(format: "%.2f", maxFps)
        return "\(width)×\(height) @ \(fps) fps"
    }
}

public enum CameraModeSelector {
    /// Picks the mode to capture in (CLAUDE.md: highest frame rate at ≥ 1080p).
    ///
    /// - Among ≥ 1080p modes: highest fps; ties go to the smaller resolution (less work for the CPU).
    /// - If nothing reaches 1080p: highest fps; ties go to the larger resolution.
    /// Frame rates within 0.5 fps count as equal (29.97 vs 30).
    public static func best(from modes: [CameraMode]) -> CameraMode? {
        let hd = modes.filter(\.isAtLeast1080p)
        let pool = hd.isEmpty ? modes : hd
        let preferSmaller = !hd.isEmpty
        return pool.max { a, b in
            if abs(a.maxFps - b.maxFps) > 0.5 { return a.maxFps < b.maxFps }
            return preferSmaller ? a.pixelCount > b.pixelCount : a.pixelCount < b.pixelCount
        }
    }

    /// Distinct modes, sorted by resolution then fps, keeping the highest fps per resolution.
    public static func summarize(_ modes: [CameraMode]) -> [CameraMode] {
        var bestByRes: [String: CameraMode] = [:]
        for m in modes {
            let key = "\(m.width)x\(m.height)"
            if let cur = bestByRes[key], cur.maxFps >= m.maxFps { continue }
            bestByRes[key] = m
        }
        return bestByRes.values.sorted {
            $0.pixelCount != $1.pixelCount ? $0.pixelCount < $1.pixelCount : $0.maxFps < $1.maxFps
        }
    }
}
