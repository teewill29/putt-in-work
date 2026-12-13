import Foundation
import PuttFixtures

// fixturegen: writes a synthetic putt clip as PGM frames + truth.json.
//
//   swift run -c release fixturegen --out fixtures/synthetic/demo \
//       [--preset goPro27K60Linear|goPro27K60Wide|webcam1080p30] [--speed 2.0] [--direction-deg 0.5]
//       [--decel 0.6] [--seed 1] [--drop 5,9] [--jitter-ms 0] [--no-putter] [--full-frame]
//
// Frames are a crop of the tracking zone unless --full-frame; truth.json records the crop.

func usage() -> Never {
    let presets = FixtureCameraPreset.allCases.map(\.rawValue).joined(separator: "|")
    FileHandle.standardError.write(Data("usage: fixturegen --out DIR [--preset \(presets)] [--speed MPS] [--direction-deg DEG] [--decel MPS2] [--seed N] [--drop i,j] [--jitter-ms MS] [--no-putter] [--full-frame]\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
func take(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { usage() }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

func parse<T>(_ name: String, _ convert: (String) -> T?, default value: T) -> T {
    guard let raw = take(name) else { return value }
    guard let v = convert(raw) else { usage() }
    return v
}

guard let out = take("--out") else { usage() }
let preset = parse("--preset", { FixtureCameraPreset(rawValue: $0) }, default: .goPro27K60Linear)
let speed = parse("--speed", { Double($0) }, default: 2.0)
let dirDeg = parse("--direction-deg", { Double($0) }, default: 0.5)
let decel = parse("--decel", { Double($0) }, default: 0.6)
let seed = parse("--seed", { UInt64($0) }, default: 1)
let drops = parse("--drop", { raw -> [Int]? in
    let parts = raw.split(separator: ",").map { Int($0) }
    return parts.contains(nil) ? nil : parts.compactMap { $0 }
}, default: [])
let jitterMs = parse("--jitter-ms", { Double($0) }, default: 0)
let noPutter = flag("--no-putter")
let fullFrame = flag("--full-frame")
if !args.isEmpty { usage() }

var spec = FixtureSpec.putt(preset: preset, speedMps: speed, directionRad: dirDeg * .pi / 180, decelMps2: decel,
                            withPutter: !noPutter, seed: seed)
spec.droppedFrames = drops
spec.timestampJitterSec = jitterMs / 1000
if fullFrame { spec.crop = nil }

let renderer = FixtureRenderer(spec: spec)
let dir = URL(fileURLWithPath: out, isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try encoder.encode(renderer.truth()).write(to: dir.appendingPathComponent("truth.json"))

for frame in renderer.renderAll() {
    var data = Data("P5\n\(frame.width) \(frame.height)\n255\n".utf8)
    data.append(contentsOf: frame.pixels)
    try data.write(to: dir.appendingPathComponent(String(format: "frame_%04d.pgm", frame.index)))
}
print("Wrote \(spec.frameCount - drops.count) frames + truth.json to \(dir.path) (\(spec.name))")
