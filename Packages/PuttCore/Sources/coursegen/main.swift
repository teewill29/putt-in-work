import Foundation
import PuttCore

// coursegen: writes a saved 18-hole course, greens included, as JSON for the app's Courses folder.
//
//   swift run -c release coursegen --seed N --name NAME --out FILE   (writes the course)
//   swift run -c release coursegen --survey FIRST COUNT               (one line per seed, to pick good ones)

var args = Array(CommandLine.arguments.dropFirst())
func take(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

func summary(_ c: Course) -> String {
    var lines: [String] = []
    var total = 0.0
    for (i, h) in c.holes.enumerated() {
        let g = c.green(for: h)
        let cup = g.cups[h.cupIndex]
        let d = (cup - h.start).length
        total += d
        let rise = g.rise(from: h.start, to: cup)
        lines.append(String(format: "%2d  %4.1f ft  par %d  rise %+5.1f in  area %3.0f m2", i + 1,
                            Units.feet(fromMeters: d), h.par, Units.inches(fromMeters: rise), g.areaM2))
    }
    lines.append(String(format: "holes %d, par %d, %.0f ft of first putts", c.holes.count,
                        c.holes.reduce(0) { $0 + $1.par }, Units.feet(fromMeters: total)))
    return lines.joined(separator: "\n")
}

if let first = take("--survey").flatMap(UInt64.init) {
    let count = args.first.flatMap(Int.init) ?? 10
    for seed in first..<(first + UInt64(count)) {
        let c = Course.generated(seed: seed)
        let ds = c.holes.map { h -> Double in
            let g = c.green(for: h)
            return Units.feet(fromMeters: (g.cups[h.cupIndex] - h.start).length)
        }
        let par3 = c.holes.filter { $0.par == 3 }.count
        let short = ds.filter { $0 < 15 }.count, mid = ds.filter { $0 >= 15 && $0 < 35 }.count
        print(String(format: "seed %llu: holes %d, par 3s %d, <15 ft %d, 15-35 ft %d, 35+ ft %d", seed, c.holes.count,
                     par3, short, mid, ds.count - short - mid))
    }
    exit(0)
}

guard let seed = take("--seed").flatMap(UInt64.init), let out = take("--out") else {
    FileHandle.standardError.write(Data("usage: coursegen --seed N --name NAME --out FILE | --survey FIRST COUNT\n".utf8))
    exit(2)
}
var course = Course.generated(seed: seed).savingGreens()
if let name = take("--name") { course.name = name }
try course.encoded().write(to: URL(fileURLWithPath: out))
print(course.name)
print(summary(course))
