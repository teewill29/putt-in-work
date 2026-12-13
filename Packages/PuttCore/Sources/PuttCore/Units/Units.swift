import Foundation

/// Conversions for display only. Everything internal stays SI.
public enum Units {
    public static let metersPerFoot = 0.3048
    public static let metersPerInch = 0.0254

    public static func feet(fromMeters m: Double) -> Double { m / metersPerFoot }
    public static func meters(fromFeet ft: Double) -> Double { ft * metersPerFoot }
    public static func inches(fromMeters m: Double) -> Double { m / metersPerInch }
    public static func meters(fromInches inch: Double) -> Double { inch * metersPerInch }
    public static func feetPerSecond(fromMps v: Double) -> Double { v / metersPerFoot }
    public static func mps(fromFeetPerSecond v: Double) -> Double { v * metersPerFoot }
    public static func degrees(fromRadians r: Double) -> Double { r * 180.0 / .pi }
    public static func radians(fromDegrees d: Double) -> Double { d * .pi / 180.0 }
}
