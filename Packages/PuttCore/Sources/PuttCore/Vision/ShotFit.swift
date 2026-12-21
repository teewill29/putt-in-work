import Foundation

/// One sighting of the ball: when, where in the picture, and where on the mat.
public struct BallObservation: Codable, Equatable, Sendable {
    public var timestampSec: Double
    /// Center in the full camera picture, pixels.
    public var px: Vec2
    /// Center on the mat (mat frame, meters), with the ball's height above the mat accounted for.
    public var mat: Vec2
    /// Size of the ball's blob, pixels (elongated when blurred).
    public var areaPx: Double

    public init(timestampSec: Double, px: Vec2, mat: Vec2, areaPx: Double) {
        self.timestampSec = timestampSec
        self.px = px
        self.mat = mat
        self.areaPx = areaPx
    }
}

/// Launch numbers for one putt, with how well the points fit (CLAUDE.md rule 3).
public struct ShotMeasurement: Codable, Equatable, Sendable {
    /// Ball speed at impact (leaving the face), m/s.
    public var speedMps: Double
    /// Start direction relative to the mat line (+x), radians. Positive = left.
    public var directionRad: Double
    public var impactTimeSec: Double
    /// Fitted rolling deceleration (after any skid), when there were enough points to fit one.
    public var decelMps2: Double?
    public var pointCount: Int
    /// Time covered by the points used.
    public var spanSec: Double
    /// Scatter of the points across the fitted line, meters.
    public var lineRmsM: Double
    /// Scatter along the line after the speed fit, meters.
    public var alongRmsM: Double
    /// Deceleration while the ball skidded off the face (when a skid was seen), m/s².
    public var skidDecelMps2: Double?
    /// How long the ball skidded after impact before it rolled, seconds (0 = none seen).
    public var skidSec: Double?
    /// Speed when the skid ended and the ball began to roll; `speedMps` is this × 7/5, the launch
    /// speed of a ball without spin that rolls the same way. Measured when a skid was seen,
    /// otherwise worked out from the roll assuming the skid ended before the first usable point.
    public var rollSpeedMps: Double?
    /// Launch speed from extrapolating the fit straight back to the address (a check; noisy when
    /// the skid was short).
    public var extrapolatedSpeedMps: Double?
    /// The roll traced back to the address: the speed a ball rolling the whole way would need
    /// there to stop where this one does. This, not `speedMps`, sets how far the putt rolls
    /// (rest distance = this² / 2·rolling resistance), whether or not the skid was seen.
    public var rollEquivalentSpeedMps: Double?

    /// The speed that decides the roll-out (older bundles without the field: the launch speed).
    public var rollOutSpeedMps: Double { rollEquivalentSpeedMps ?? speedMps }

    public init(speedMps: Double, directionRad: Double, impactTimeSec: Double, decelMps2: Double?, pointCount: Int,
                spanSec: Double, lineRmsM: Double, alongRmsM: Double, skidDecelMps2: Double? = nil, skidSec: Double? = nil,
                rollSpeedMps: Double? = nil, extrapolatedSpeedMps: Double? = nil, rollEquivalentSpeedMps: Double? = nil) {
        self.speedMps = speedMps
        self.directionRad = directionRad
        self.impactTimeSec = impactTimeSec
        self.decelMps2 = decelMps2
        self.pointCount = pointCount
        self.spanSec = spanSec
        self.lineRmsM = lineRmsM
        self.alongRmsM = alongRmsM
        self.skidDecelMps2 = skidDecelMps2
        self.skidSec = skidSec
        self.rollSpeedMps = rollSpeedMps
        self.extrapolatedSpeedMps = extrapolatedSpeedMps
        self.rollEquivalentSpeedMps = rollEquivalentSpeedMps
    }
}

/// Everything about one detected putt: the raw points, the fit, or why it was rejected.
/// This is also what goes into a shot bundle (CLAUDE.md rule 7).
public struct ShotReport: Codable, Equatable, Sendable {
    public var address: BallObservation?
    public var points: [BallObservation]
    public var measurement: ShotMeasurement?
    /// Set when the shot can't be trusted: shown as a "re-hit" message.
    public var rejection: String?
}

/// Fits a straight roll to the ball's positions on the mat (TRACKING.md section 7).
public enum ShotFit {
    /// Rolling deceleration assumed when there are too few points to fit one (the owner's mat
    /// measures 0.21–0.36 m/s², Dec 2026).
    public static let nominalDecelMps2 = 0.25
    /// Skid deceleration assumed when the skid was too short to see (slow putts, where it's over
    /// within the first few centimeters). The owner's putts measure 1.1–3.0 m/s², median about 2.3;
    /// the launch speed moves only ±1.5 % between 1.5 and 3.5.
    public static let nominalSkidDecelMps2 = 2.5
    public static let minPoints = 4
    public static let minSpanSec = 0.05
    public static let maxLineRmsM = 0.003
    public static let maxAlongRmsM = 0.004
    /// Points closer than this to the address (along the roll) aren't used: the putter is there.
    public static let nearAddressSkipM = 2 * Ball.radiusM
    /// Rolling speed ÷ launch speed for a ball launched without spin (solid sphere: 5/7).
    public static let rollFraction = 5.0 / 7.0
    /// No ball rolls this hard on a putting surface (the owner's mat 0.21–0.36 m/s², a fast green
    /// about 0.5): a fitted "roll" deceleration above it is still the skid. Build 52's firm putts
    /// (above about 7 mph) skid through the whole ~1 m in view, at 3.3–5.8 m/s².
    public static let maxRollDecelMps2 = 1.0
    /// Nor this softly: the owner's mat measures 0.21–0.36 m/s². A lower fitted roll is a short
    /// stretch of roll at the edge of the view (build 61: 0.10–0.19 on five putts of 5.7–7.4 mph,
    /// whose launch/roll-out ratio then came out 1–2 % high); the back-trace uses this instead.
    public static let minRollDecelMps2 = 0.2
    /// Roll speed ÷ the skid parabola's speed at the address, on the owner's putts where both were
    /// seen: 0.65–0.72, mean 0.69 over 24 putts of 2.3–3.6 m/s (builds 30–59), a little under the
    /// 5/7 a ball launched without spin would give (the putter's loft adds a touch of backspin).
    /// Builds 52–80, 52 putts: mean 0.700. Used when the ball skidded the whole time it was in
    /// view, and for short tracks.
    public static let observedRollFraction = 0.70

    /// `profile`: how the golfer's putter launches the ball (`Putter.profile`), used only where
    /// the camera didn't see enough to measure it: putts that skid through the whole view, and
    /// short tracks.
    public static func fit(points raw: [BallObservation], address: Vec2?,
                           profile: LaunchProfile = .standard) -> Result<ShotMeasurement, PuttError> {
        let pts = raw.sorted { $0.timestampSec < $1.timestampSec }
        guard pts.count >= minPoints else {
            return .failure(PuttError("Re-hit: the ball was only seen in \(pts.count) frame(s) after impact."))
        }
        var use = pts
        // 1. The line: total least squares through the points (and the address, which is the
        //    best-measured point: the ball sat still there for many frames). Outliers dropped.
        func tls(_ ps: [Vec2]) -> (Vec2, Vec2)? {
            guard ps.count >= 2 else { return nil }
            var m = Vec2.zero
            for p in ps { m += p }
            m = m / Double(ps.count)
            var sxx = 0.0, sxy = 0.0, syy = 0.0
            for p in ps { let d = p - m; sxx += d.x * d.x; sxy += d.x * d.y; syy += d.y * d.y }
            let th = 0.5 * atan2(2 * sxy, sxx - syy)
            return (m, Vec2(cos(th), sin(th)))
        }
        func linePoints(_ obs: [BallObservation]) -> [Vec2] { obs.map(\.mat) + (address.map { [$0] } ?? []) }
        guard var line = tls(linePoints(use)) else { return .failure(PuttError("Re-hit: couldn't fit the roll.")) }
        for _ in 0..<2 {
            let n = Vec2(-line.1.y, line.1.x)
            let res = use.map { abs(($0.mat - line.0).dot(n)) }
            let mad = res.sorted()[res.count / 2] * 1.4826
            let keep = zip(use, res).filter { $0.1 <= max(3 * mad, 0.0015) }.map(\.0)
            guard keep.count >= minPoints, keep.count < use.count, let l = tls(linePoints(keep)) else { break }
            use = keep
            line = l
        }
        var u = line.1
        if (use.last!.mat - use.first!.mat).dot(u) < 0 { u = -u }
        let n = Vec2(-u.y, u.x)
        // Points dimmed for a frame or two (a shadow, the putter clipping the ball) give a short
        // blob whose centroid is off: drop those well below their neighbours' size.
        var keep = [Bool](repeating: true, count: use.count)
        for i in use.indices {
            let nb = use[max(0, i - 3)...min(use.count - 1, i + 3)].map(\.areaPx).sorted()
            if use[i].areaPx < 0.6 * nb[nb.count / 2] { keep[i] = false }
        }
        if keep.filter({ $0 }).count >= minPoints { use = zip(use, keep).filter { $0.1 }.map(\.0) }

        // 2. Distance along the line from the address (or the first point) against time.
        let origin = address.map { line.0 + u * ($0 - line.0).dot(u) } ?? (line.0 + u * (use.first!.mat - line.0).dot(u))
        // Within a ball's width of the address the putter is still touching or covering the back
        // of the ball, which pulls the centroid: those points look like a skid that isn't there.
        if address != nil {
            let clear = use.filter { ($0.mat - origin).dot(u) >= nearAddressSkipM }
            if clear.count >= AlongFit.minPoints || clear.count >= minPoints && clear.count == use.count - 1 { use = clear }
        }
        var t0 = use.first!.timestampSec
        var ts = use.map { $0.timestampSec - t0 }
        var ss = use.map { ($0.mat - origin).dot(u) }
        var roll = AlongFit.best(ts, ss)
        // One pass of outlier removal along the line.
        if let r = roll {
            let res = zip(ts, ss).map { abs($1 - r.position($0)) }
            let mad = res.sorted()[res.count / 2] * 1.4826
            let ok = res.map { $0 <= max(3 * mad, 0.0015) }
            if ok.contains(false), ok.filter({ $0 }).count >= minPoints {
                use = zip(use, ok).filter { $0.1 }.map(\.0)
                t0 = use.first!.timestampSec
                ts = use.map { $0.timestampSec - t0 }
                ss = use.map { ($0.mat - origin).dot(u) }
                roll = AlongFit.best(ts, ss)
            }
        }
        let span = use.last!.timestampSec - use.first!.timestampSec
        guard span >= minSpanSec else { return .failure(PuttError("Re-hit: the ball was in view too briefly.")) }
        let lineRms = (use.map { let e = ($0.mat - line.0).dot(n); return e * e }.reduce(0, +) / Double(use.count)).squareRoot()

        var fit: AlongFit
        if let r = roll {
            fit = r
        } else {
            guard let l = AlongFit.linear(ts, ss) else { return .failure(PuttError("Re-hit: couldn't fit the speed.")) }
            fit = l
        }
        let alongRms = (zip(ts, ss).map { t, s -> Double in let e = s - fit.position(t); return e * e }
            .reduce(0, +) / Double(ts.count)).squareRoot()

        // Too few points, or too short a stretch, to fit the skid and the roll (the ball was lost
        // a few frames after impact), or a fitted skid no ball does: fit the shape every putt on
        // the owner's mat follows, skid then roll, with its decelerations held near the measured
        // ones. Before build 81 these points were fitted with a straight line whose mean speed,
        // a skid speed, was taken as the roll: launch speed showed 30 % high and the putt rolled
        // 1.6–1.8× too far (build 80 shots 1, 5 and 6, lost where the ball crossed the 3 and 4 ft
        // marks).
        if fit.isLinear || fit.a1 > maxSkidDecelMps2 {
            // The last sightings before the ball is lost are often part covered (that's why it was
            // lost): their centers lag. Drop up to three from the end until the rest fit.
            var n = use.count
            var result = shortTrack(use: use, ts: ts, ss: ss, t0: t0, address: address, u: u, lineRms: lineRms, span: span,
                                    profile: profile)
            while case .failure = result, n > minPoints, use.count - n < 3, ts[n - 2] >= minSpanSec {
                n -= 1
                result = shortTrack(use: Array(use.prefix(n)), ts: Array(ts.prefix(n)), ss: Array(ss.prefix(n)), t0: t0,
                                    address: address, u: u, lineRms: lineRms, span: ts[n - 1], profile: profile)
            }
            return result
        }

        // 3. Speed at impact: when the fitted roll was at the address. Before the first point the
        //    ball was still skidding, so extrapolate back with the first phase's deceleration.
        var tImpact = 0.0
        var speed: Double
        if fit.isLinear {
            if address != nil { tImpact = -fit.s0 / fit.v0 }
            let tMean = ts.reduce(0, +) / Double(ts.count)
            speed = fit.v0 + nominalDecelMps2 * max(0, tMean - tImpact)
        } else {
            let a = fit.a1
            if address != nil {
                if a > 1e-6 {
                    let disc = fit.v0 * fit.v0 + 2 * a * fit.s0
                    tImpact = disc >= 0 ? (fit.v0 - disc.squareRoot()) / a : -fit.s0 / fit.v0
                } else {
                    tImpact = -fit.s0 / fit.v0
                }
                if !tImpact.isFinite || tImpact > 0.05 || tImpact < -0.5 { tImpact = -fit.s0 / fit.v0 }
            }
            speed = fit.v0 - a * tImpact
        }
        let extrapolated = speed
        var skidDecel: Double? = nil, skidSec: Double? = nil, rollSpeed: Double? = nil
        if !fit.isLinear, fit.skidSec > 0, fit.a1 > fit.a2 {
            // A skid was seen. The first frames after impact are covered by the putter, so the
            // skid itself is only seen over a few points and extrapolating it back to impact is
            // noisy (±5–10 % on slow putts). The roll is pinned by dozens of points, and it's the
            // roll that decides where the ball stops. Shown speed = the launch speed of a ball
            // without spin that rolls like this one: roll speed × 7/5.
            let vRoll = fit.v0 - fit.a1 * fit.skidSec
            rollSpeed = vRoll
            speed = vRoll / rollFraction
            let sRoll = fit.position(fit.skidSec)
            let skid = 2 * sRoll / (speed + vRoll)
            if address != nil, skid.isFinite, skid > 0 {
                tImpact = fit.skidSec - skid
                skidDecel = (speed - vRoll) / skid
                skidSec = skid
            } else {
                skidSec = max(0, fit.skidSec - tImpact)
                skidDecel = fit.a1
            }
        } else if !fit.isLinear {
            skidSec = 0
        }
        // A "roll" decelerating harder than any roll is skid, so it can't be traced back to the address.
        let rollBelievable = !fit.isLinear && fit.a2 <= maxRollDecelMps2
        let decel: Double? = rollBelievable ? fit.a2 : nil
        // The roll traced back to the address. Seen skid: the roll parabola through the point
        // where rolling began. No skid seen: the single parabola is the roll.
        var rollEquivalent = extrapolated
        if let vRoll = rollSpeed, !fit.isLinear {
            // Roll seen too briefly to measure (the ball left the view soon after): the mat's
            // nominal rolling resistance carries it back, not the noisy fit.
            let sRoll = fit.position(fit.skidSec)
            let aRoll = rollBelievable ? max(fit.a2, minRollDecelMps2) : nominalDecelMps2
            rollEquivalent = (vRoll * vRoll + 2 * aRoll * max(sRoll, 0)).squareRoot()
        } else if !fit.isLinear, !rollBelievable {
            // Skidding the whole time it was in view (firm putts, or the view ended early). The
            // parabola is the skid (v_S at the address). Before build 58 this branch was missing
            // and the skid parabola was read as the roll: firm putts rolled out about twice as far
            // as they should. The ball rolls once it has slowed to v_R = observedRollFraction·v_S
            // (the owner's putts where the roll was seen), s_c = (v_S² − v_R²)/(2·a_skid) along, so
            // v_eq² = v_R² + 2·a_roll·s_c. Shown launch = v_R × 7/5, as for putts with a seen roll.
            let aSkid = fit.a1
            let vSkid = speed
            let vRoll = vSkid * profile.rollFraction
            rollEquivalent = (vRoll * vRoll + nominalDecelMps2 * (vSkid * vSkid - vRoll * vRoll) / aSkid).squareRoot()
            rollSpeed = vRoll
            speed = vRoll / rollFraction
            skidDecel = aSkid
            skidSec = (vSkid - vRoll) / aSkid
        } else {
            // Every real putt launches skidding (all the owner's putts fast enough to show it do):
            // on slow or noisy putts it's over before the first usable point. The ball then rolled
            // at 5/7 of launch speed from a point s_c = (v_L² − v_R²)/(2·a_skid) along, so
            // v_eq² = v_R² + 2·a_roll·s_c = v_R²·(1 + (49/25 − 1)·a_roll/a_skid), and launch = v_R·7/5.
            let aRoll = decel ?? nominalDecelMps2
            let vRoll = rollEquivalent / (1 + (1 / (rollFraction * rollFraction) - 1) * aRoll / nominalSkidDecelMps2).squareRoot()
            speed = vRoll / rollFraction
            rollSpeed = vRoll
        }
        guard speed > 0.05 else {
            return .failure(PuttError("Re-hit: the ball didn't move toward the target."))
        }
        guard u.x > 0 else {
            return .failure(PuttError("Re-hit: the ball rolled the wrong way along the mat."))
        }
        guard lineRms <= maxLineRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's track wasn't straight (%.1f mm scatter).", lineRms * 1000)))
        }
        guard alongRms <= maxAlongRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's timing was uneven (%.1f mm scatter).", alongRms * 1000)))
        }
        return .success(ShotMeasurement(speedMps: speed, directionRad: atan2(u.y, u.x), impactTimeSec: t0 + tImpact,
                                        decelMps2: decel, pointCount: use.count, spanSec: span,
                                        lineRmsM: lineRms, alongRmsM: alongRms,
                                        skidDecelMps2: skidDecel, skidSec: skidSec, rollSpeedMps: rollSpeed,
                                        extrapolatedSpeedMps: extrapolated, rollEquivalentSpeedMps: rollEquivalent))
    }

    /// The fastest skid a ball shows on a putting surface: sliding friction about 0.3 g on the
    /// owner's mat (measured 1.1–5.8 m/s²). A fitted skid harder than this is centroid error
    /// at the end of a short track (build 80 shot 7: 8.9 m/s² over the last two points, where
    /// the ball crossed the printed 3 ft mark).
    public static let maxSkidDecelMps2 = 7.0
    /// Skid deceleration a short track is held near: the median of the 52 putts tracked long
    /// enough to fit it in builds 52–80 (quartiles 3.47 and 3.87 m/s²).
    public static let shortTrackSkidDecelMps2 = 3.65
    /// How far it may stray (1 σ).
    static let skidDecelSigmaMps2 = 0.5
    /// Point scatter along the line assumed when weighing the points against that prior.
    static let alongSigmaM = 0.0015

    /// A short track: skid at a deceleration near the profile's (`shortTrackSkidDecelMps2` by
    /// default) from the address until the ball has slowed to the profile's roll fraction of its
    /// skid speed, then roll at
    /// `nominalDecelMps2`. Fitted: impact time, skid speed at the address and skid deceleration
    /// (held to the nominal by a prior, since 0.1 s of points can't pin it alone).
    static func shortTrack(use: [BallObservation], ts: [Double], ss: [Double], t0: Double, address: Vec2?,
                           u: Vec2, lineRms: Double, span: Double, profile: LaunchProfile) -> Result<ShotMeasurement, PuttError> {
        guard let lin = AlongFit.linear(ts, ss), lin.v0 > 0.05 else {
            return .failure(PuttError("Re-hit: the ball didn't move toward the target."))
        }
        let fr = profile.rollFraction, aRoll = nominalDecelMps2, aSkid0 = profile.skidDecelMps2
        func model(_ tau: Double, _ vS: Double, _ aS: Double) -> Double {
            guard tau > 0 else { return vS * tau }
            let vR = fr * vS, tc = (vS - vR) / aS
            if tau < tc { return vS * tau - aS * tau * tau / 2 }
            let sc = (vS * vS - vR * vR) / (2 * aS), r = min(tau - tc, vR / aRoll)
            return sc + vR * r - aRoll * r * r / 2
        }
        // Parameters: impact time (relative to the first point), skid speed, skid deceleration;
        // without an address, the start offset in place of the impact time (impact at the first point).
        var p = [address != nil ? -lin.s0 / lin.v0 : lin.s0, lin.v0 * 1.05, aSkid0]
        func residuals(_ p: [Double]) -> [Double] {
            var r = zip(ts, ss).map { t, s -> Double in
                let m = address != nil ? model(t - p[0], p[1], p[2]) : p[0] + model(t, p[1], p[2])
                return (s - m) / alongSigmaM
            }
            r.append((p[2] - aSkid0) / skidDecelSigmaMps2)
            return r
        }
        for _ in 0..<30 {
            let r0 = residuals(p)
            var jac: [[Double]] = []
            for k in 0..<3 {
                var q = p
                let h = k == 0 ? 1e-5 : 1e-4
                q[k] += h
                jac.append(zip(residuals(q), r0).map { ($0 - $1) / h })
            }
            // Normal equations JᵀJ δ = −Jᵀr.
            var a = [Double](repeating: 0, count: 9), b = [Double](repeating: 0, count: 3)
            for i in r0.indices {
                for j in 0..<3 {
                    b[j] -= jac[j][i] * r0[i]
                    for k in 0..<3 { a[j * 3 + k] += jac[j][i] * jac[k][i] }
                }
            }
            guard let d = solve(a, b, 3) else { break }
            p = zip(p, d).map(+)
            p[1] = max(p[1], 0.05)
            p[2] = min(max(p[2], 0.5), maxSkidDecelMps2)
            if address != nil { p[0] = min(max(p[0], -0.5), 0.05) }
            if abs(d[1]) < 1e-7 { break }
        }
        let vS = p[1], aS = p[2], vR = fr * vS
        let tImpact = address != nil ? p[0] : 0
        let alongRms = (zip(ts, ss).map { t, s -> Double in
            let e = s - (address != nil ? model(t - p[0], vS, aS) : p[0] + model(t, vS, aS))
            return e * e
        }.reduce(0, +) / Double(ts.count)).squareRoot()
        let speed = vR / rollFraction
        guard speed > 0.05 else { return .failure(PuttError("Re-hit: the ball didn't move toward the target.")) }
        guard u.x > 0 else { return .failure(PuttError("Re-hit: the ball rolled the wrong way along the mat.")) }
        guard lineRms <= maxLineRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's track wasn't straight (%.1f mm scatter).", lineRms * 1000)))
        }
        guard alongRms <= maxAlongRmsM else {
            return .failure(PuttError(String(format: "Re-hit: the ball's timing was uneven (%.1f mm scatter).", alongRms * 1000)))
        }
        // Rolling from s_c = (v_S² − v_R²)/(2·a_S) at v_R: v_eq² = v_R² + a_roll·(v_S² − v_R²)/a_S.
        let rollEquivalent = (vR * vR + aRoll * (vS * vS - vR * vR) / aS).squareRoot()
        return .success(ShotMeasurement(speedMps: speed, directionRad: atan2(u.y, u.x), impactTimeSec: t0 + tImpact,
                                        decelMps2: nil, pointCount: use.count, spanSec: span,
                                        lineRmsM: lineRms, alongRmsM: alongRms,
                                        skidDecelMps2: aS, skidSec: (vS - vR) / aS, rollSpeedMps: vR,
                                        extrapolatedSpeedMps: vS, rollEquivalentSpeedMps: rollEquivalent))
    }

    /// Distance along the line against time: a skid at `a1` until `skidSec`, then a roll at `a2`
    /// (a plain constant deceleration when `skidSec` is 0, or constant speed when linear).
    /// Real putts on the owner's mat (Dec 2026) skid at about 3 m/s² for 0.1–0.2 s and then roll
    /// at about 0.25 m/s², reaching close to 5/7 of the launch speed: the ball sliding until it
    /// spins up, as theory says. A single parabola through that misreads the launch speed by up
    /// to 25 %.
    struct AlongFit {
        var s0: Double, v0: Double, a1: Double, a2: Double, skidSec: Double
        var isLinear = false

        func position(_ t: Double) -> Double {
            let tc = skidSec
            let g1 = t < tc ? t * t / 2 : tc * tc / 2 + tc * (t - tc)
            let g2 = t > tc ? (t - tc) * (t - tc) / 2 : 0
            return s0 + v0 * t - a1 * g1 - a2 * g2
        }

        static let minPoints = 8
        static let minSpanSec = 0.15
        static let maxDecelMps2 = 12.0
        /// Each phase needs this many points to be believed.
        static let minPhasePoints = 5

        static func linear(_ ts: [Double], _ ss: [Double]) -> AlongFit? {
            guard let c = lsq(ts, ss, columns: { [1, $0] }) else { return nil }
            return AlongFit(s0: c[0], v0: c[1], a1: 0, a2: 0, skidSec: 0, isLinear: true)
        }

        /// The better of one constant deceleration and skid-then-roll (with the skid's end
        /// searched every 2.5 ms), chosen by BIC so noise doesn't buy a skid.
        static func best(_ ts: [Double], _ ss: [Double]) -> AlongFit? {
            let n = ts.count
            guard n >= minPoints, let last = ts.last, last >= minSpanSec else { return nil }
            func sse(_ f: AlongFit) -> Double { zip(ts, ss).reduce(0) { let e = $1.1 - f.position($1.0); return $0 + e * e } }
            func bic(_ e: Double, _ k: Int) -> Double { Double(n) * log(max(e, 1e-14) / Double(n)) + Double(k) * log(Double(n)) }
            var best: (AlongFit, Double)?
            if let c = lsq(ts, ss, columns: { [1, $0, -$0 * $0 / 2] }), c[2] >= 0.05, c[2] <= maxDecelMps2 {
                let f = AlongFit(s0: c[0], v0: c[1], a1: c[2], a2: c[2], skidSec: 0)
                best = (f, bic(sse(f), 3))
            }
            var tc = 0.0025
            while tc < last {
                let before = ts.filter { $0 < tc }.count
                if before >= minPhasePoints && n - before >= minPhasePoints,
                   let c = lsq(ts, ss, columns: { t in
                       [1, t, -(t < tc ? t * t / 2 : tc * tc / 2 + tc * (t - tc)), -(t > tc ? (t - tc) * (t - tc) / 2 : 0)]
                   }),
                   c[3] >= 0.05, c[2] >= c[3], c[2] <= maxDecelMps2 {
                    let f = AlongFit(s0: c[0], v0: c[1], a1: c[2], a2: c[3], skidSec: tc)
                    let b = bic(sse(f), 5)
                    if best == nil || b < best!.1 { best = (f, b) }
                }
                tc += 0.0025
            }
            return best?.0
        }

        /// Least squares with the given design-matrix row per time.
        static func lsq(_ ts: [Double], _ ss: [Double], columns: (Double) -> [Double]) -> [Double]? {
            guard let k = ts.first.map({ columns($0).count }), ts.count >= k else { return nil }
            var a = [Double](repeating: 0, count: k * k), b = [Double](repeating: 0, count: k)
            for (t, s) in zip(ts, ss) {
                let r = columns(t)
                for i in 0..<k {
                    b[i] += r[i] * s
                    for j in 0..<k { a[i * k + j] += r[i] * r[j] }
                }
            }
            return ShotFit.solve(a, b, k)
        }
    }

    /// Small dense solve (Gaussian elimination with partial pivoting).
    static func solve(_ a0: [Double], _ b0: [Double], _ n: Int) -> [Double]? {
        var a = a0, b = b0
        for c in 0..<n {
            var p = c
            for r in c + 1..<n where abs(a[r * n + c]) > abs(a[p * n + c]) { p = r }
            guard abs(a[p * n + c]) > 1e-15 else { return nil }
            if p != c {
                for k in 0..<n { a.swapAt(c * n + k, p * n + k) }
                b.swapAt(c, p)
            }
            for r in c + 1..<n {
                let f = a[r * n + c] / a[c * n + c]
                for k in c..<n { a[r * n + k] -= f * a[c * n + k] }
                b[r] -= f * b[c]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in r + 1..<n { s -= a[r * n + k] * x[k] }
            x[r] = s / a[r * n + r]
        }
        return x
    }
}
