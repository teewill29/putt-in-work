import Foundation

/// Physical constants. All SI (meters, seconds, kilograms).
public enum Ball {
    public static let diameterM = 0.04267
    public static let radiusM = 0.021335
    public static let massKg = 0.04593
}

public enum Cup {
    public static let diameterM = 0.108
    public static let radiusM = 0.054
}

public enum Physics {
    public static let gravityMps2 = 9.81
    /// Stimpmeter release speed (6 ft/s).
    public static let stimpReleaseSpeedMps = 1.83
    /// Gravity along a slope is scaled by 5/7 for a rolling solid sphere (I = 2/5 m R²).
    public static let rollingSlopeFactor = 5.0 / 7.0
    /// Below this speed the stop rule is checked.
    public static let stopSpeedMps = 0.005
}
