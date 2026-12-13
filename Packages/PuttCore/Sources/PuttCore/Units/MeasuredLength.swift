import Foundation

/// Parses a tape-measure reading typed by the golfer. Inches unless a unit says otherwise:
/// "38 1/16", "38-1/16", "38.0625", "38 1/16\"", "3' 2 1/16\"", "3 ft 2 in", "96.8 cm", "968 mm".
public enum MeasuredLength {
    /// Meters, or nil if the text isn't a positive length.
    public static func meters(from text: String) -> Double? {
        var s = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for (a, b) in [("\u{201D}", "\""), ("\u{2033}", "\""), ("''", "\""), ("\u{2019}", "'"), ("\u{2032}", "'")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        guard !s.isEmpty, !s.hasPrefix("-") else { return nil }
        if s.hasSuffix("mm"), let v = Double(s.dropLast(2).trimmingCharacters(in: .whitespaces)) {
            return v > 0 ? v / 1000 : nil
        }
        if s.hasSuffix("cm"), let v = Double(s.dropLast(2).trimmingCharacters(in: .whitespaces)) {
            return v > 0 ? v / 100 : nil
        }
        s = s.replacingOccurrences(of: "feet", with: "'").replacingOccurrences(of: "foot", with: "'")
            .replacingOccurrences(of: "ft", with: "'")
            .replacingOccurrences(of: "inches", with: "").replacingOccurrences(of: "inch", with: "")
            .replacingOccurrences(of: "in", with: "").replacingOccurrences(of: "\"", with: "")
        var feet = 0.0
        if let q = s.firstIndex(of: "'") {
            guard let f = Double(s[..<q].trimmingCharacters(in: .whitespaces)), f >= 0 else { return nil }
            feet = f
            s = String(s[s.index(after: q)...])
        }
        s = s.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        var inches = 0.0
        if !s.isEmpty {
            let parts = s.split(separator: " ").map(String.init)
            switch parts.count {
            case 1:
                guard let v = number(parts[0]) else { return nil }
                inches = v
            case 2:
                guard let w = Double(parts[0]), let f = fraction(parts[1]), w >= 0 else { return nil }
                inches = w + f
            default:
                return nil
            }
        }
        let total = feet * 12 + inches
        return total > 0 ? Units.meters(fromInches: total) : nil
    }

    private static func number(_ t: String) -> Double? {
        if t.contains("/") { return fraction(t) }
        guard let v = Double(t), v >= 0, v.isFinite else { return nil }
        return v
    }

    private static func fraction(_ t: String) -> Double? {
        let nd = t.split(separator: "/")
        guard nd.count == 2, let n = Double(nd[0]), let d = Double(nd[1]), d > 0, n >= 0 else { return nil }
        return n / d
    }

    /// Inches as the golfer reads a tape: whole inches and sixteenths ("38 1/16 in").
    public static func inchesText(meters m: Double) -> String {
        let sixteenths = Int((Units.inches(fromMeters: abs(m)) * 16).rounded())
        let whole = sixteenths / 16
        var frac = sixteenths % 16, den = 16
        while frac > 0 && frac % 2 == 0 { frac /= 2; den /= 2 }
        let sign = m < 0 ? "-" : ""
        return frac == 0 ? "\(sign)\(whole) in" : (whole == 0 ? "\(sign)\(frac)/\(den) in" : "\(sign)\(whole) \(frac)/\(den) in")
    }

    /// Feet and inches to the nearest quarter inch ("4 ft 11 1/4 in").
    public static func feetInchesText(meters m: Double) -> String {
        let quarters = Int((Units.inches(fromMeters: m) * 4).rounded())
        let ft = quarters / 48, rest = quarters % 48
        let inch = rest / 4, q = rest % 4
        let fracText = ["", " 1/4", " 1/2", " 3/4"][q]
        return "\(ft) ft \(inch)\(fracText) in"
    }
}
