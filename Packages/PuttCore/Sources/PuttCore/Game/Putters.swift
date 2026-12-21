import Foundation

/// How a putter sends the ball off (owner, Dec 21 2026: a new blade, a Ping Anser PLD). The
/// camera measures the ball, not the putter, so a putt it follows well needs none of this: its
/// skid and roll are seen. These two numbers fill in what it can't see on putts that skid through
/// the whole view or are lost early (`ShotFit`), and they differ a little between putters (loft,
/// face insert, how the face meets the ball).
public struct LaunchProfile: Codable, Equatable, Sendable {
    /// Roll speed ÷ skid speed at the address: how much of its launch speed the ball keeps once
    /// friction has spun it up (5/7 for a ball launched without spin).
    public var rollFraction: Double
    /// Deceleration while the ball skids off the face, m/s².
    public var skidDecelMps2: Double

    public init(rollFraction: Double, skidDecelMps2: Double) {
        self.rollFraction = rollFraction
        self.skidDecelMps2 = skidDecelMps2
    }

    /// The owner's first putter (builds 52–80, 52 putts).
    public static let standard = LaunchProfile(rollFraction: ShotFit.observedRollFraction,
                                               skidDecelMps2: ShotFit.shortTrackSkidDecelMps2)
}

/// One putt the camera saw well enough to measure the launch itself: its skid and its roll.
public struct LaunchSample: Codable, Equatable, Sendable {
    public var time: Date
    public var rollFraction: Double
    public var skidDecelMps2: Double

    public init(time: Date, rollFraction: Double, skidDecelMps2: Double) {
        self.time = time
        self.rollFraction = rollFraction
        self.skidDecelMps2 = skidDecelMps2
    }

    /// Enough points, a skid and a roll both seen and fitted, and values a real putt can have.
    /// These come from the fit's seen-skid branch, which doesn't use the profile, so learning
    /// never feeds on its own guesses.
    public static func from(_ m: ShotMeasurement, at time: Date) -> LaunchSample? {
        guard m.pointCount >= 20, m.decelMps2 != nil, let skid = m.skidSec, skid >= 0.05,
              let a = m.skidDecelMps2, let vR = m.rollSpeedMps, let vS = m.extrapolatedSpeedMps, vS > 0.3 else { return nil }
        let f = vR / vS
        guard (0.55...0.9).contains(f), (1.0...ShotFit.maxSkidDecelMps2).contains(a) else { return nil }
        return LaunchSample(time: time, rollFraction: f, skidDecelMps2: a)
    }
}

/// A putt on the mat with a tape reading of where it stopped (the putter check).
public struct TapeReading: Codable, Equatable, Sendable {
    public var time: Date
    public var rollOutSpeedMps: Double
    /// Address center to rest center along the mat, meters.
    public var restM: Double
    /// The roll deceleration the camera itself measured on this putt, when it saw the roll.
    public var cameraDecelMps2: Double?

    public init(time: Date, rollOutSpeedMps: Double, restM: Double, cameraDecelMps2: Double?) {
        self.time = time
        self.rollOutSpeedMps = rollOutSpeedMps
        self.restM = restM
        self.cameraDecelMps2 = cameraDecelMps2
    }
}

public struct Putter: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    /// Newest last, at most `maxSamples`.
    public var samples: [LaunchSample]
    /// The putter check's readings, newest last, at most `maxTape`.
    public var tape: [TapeReading]

    public static let maxSamples = 60
    public static let maxTape = 40
    /// How many putts' worth of weight the standard profile keeps: a putter's own numbers take
    /// over gradually (half way after 6 measured putts), so one odd putt can't swing them.
    public static let priorWeight = 6.0

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        samples = []
        tape = []
    }

    /// The median of each measured number, pulled toward the standard profile by `priorWeight`.
    public var profile: LaunchProfile {
        let n = Double(samples.count)
        guard n > 0 else { return .standard }
        func median(_ x: [Double]) -> Double {
            let s = x.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        let w = n / (n + Self.priorWeight)
        let std = LaunchProfile.standard
        return LaunchProfile(rollFraction: w * median(samples.map(\.rollFraction)) + (1 - w) * std.rollFraction,
                             skidDecelMps2: w * median(samples.map(\.skidDecelMps2)) + (1 - w) * std.skidDecelMps2)
    }

    /// Learns from a putt if the camera measured its launch. True when it did.
    @discardableResult
    public mutating func learn(from m: ShotMeasurement, at time: Date = Date()) -> Bool {
        guard let s = LaunchSample.from(m, at: time) else { return false }
        samples.append(s)
        if samples.count > Self.maxSamples { samples.removeFirst(samples.count - Self.maxSamples) }
        return true
    }

    public mutating func addTape(_ r: TapeReading) {
        tape.append(r)
        if tape.count > Self.maxTape { tape.removeFirst(tape.count - Self.maxTape) }
    }

    /// The mat's speed as this putter's measured putts and their tape readings give it.
    public var tapeFit: MatSpeedFit? {
        MatSpeedFit.fit(tape.map { MeasuredRoll(speedMps: $0.rollOutSpeedMps, restDistanceM: $0.restM) })
    }

    /// The median roll deceleration the camera measured on the checked putts (needs 3).
    public var cameraDecelMps2: Double? {
        let d = tape.compactMap(\.cameraDecelMps2).sorted()
        return d.count >= 3 ? d[d.count / 2] : nil
    }
}

/// Every putter, and who putts with which (owner, Dec 21 2026: "assign a putter to a player").
public struct PutterRack: Codable, Equatable, Sendable {
    public private(set) var putters: [Putter]
    /// Player id (uuidString) → putter id. A player with none uses the first putter.
    public private(set) var assignments: [String: UUID]

    public static let maxNameLength = 20

    public init(first: Putter = Putter(name: "Putter 1")) {
        putters = [first]
        assignments = [:]
    }

    public func putter(for player: UUID) -> Putter {
        if let id = assignments[player.uuidString], let p = putters.first(where: { $0.id == id }) { return p }
        return putters[0]
    }

    public func putter(id: UUID) -> Putter? { putters.first { $0.id == id } }

    public mutating func assign(_ putter: UUID, to player: UUID) {
        guard putters.contains(where: { $0.id == putter }) else { return }
        assignments[player.uuidString] = putter
    }

    /// The player's next putter in the list (the TV's "Putter" button cycles).
    public mutating func cycle(for player: UUID) {
        let cur = putter(for: player)
        let i = putters.firstIndex { $0.id == cur.id } ?? 0
        assign(putters[(i + 1) % putters.count].id, to: player)
    }

    /// Writes back a putter that learned or was checked.
    public mutating func update(_ p: Putter) {
        if let i = putters.firstIndex(where: { $0.id == p.id }) { putters[i] = p }
    }

    public func checkedName(_ raw: String, except id: UUID? = nil) -> Result<String, PuttError> {
        let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { return .failure(PuttError("Type a name.")) }
        guard name.count <= Self.maxNameLength else {
            return .failure(PuttError("Keep it to \(Self.maxNameLength) letters so it fits on the TV."))
        }
        if putters.contains(where: { $0.id != id && $0.name.lowercased() == name.lowercased() }) {
            return .failure(PuttError("There's already a putter called \(name)."))
        }
        return .success(name)
    }

    /// Adds a putter and gives it to `player` (the one adding it is about to putt with it).
    @discardableResult
    public mutating func add(name raw: String, for player: UUID? = nil, at date: Date = Date()) -> Result<Putter, PuttError> {
        checkedName(raw).map { name in
            let p = Putter(name: name, createdAt: date)
            putters.append(p)
            if let player { assignments[player.uuidString] = p.id }
            return p
        }
    }

    @discardableResult
    public mutating func rename(_ id: UUID, to raw: String) -> Result<Putter, PuttError> {
        guard let i = putters.firstIndex(where: { $0.id == id }) else { return .failure(PuttError("No such putter.")) }
        return checkedName(raw, except: id).map { name in
            putters[i].name = name
            return putters[i]
        }
    }

    /// Takes a putter off the list; whoever had it goes back to the first. The last one stays.
    @discardableResult
    public mutating func remove(_ id: UUID) -> Result<Void, PuttError> {
        guard putters.count > 1 else { return .failure(PuttError("Keep at least one putter.")) }
        guard let i = putters.firstIndex(where: { $0.id == id }) else { return .failure(PuttError("No such putter.")) }
        putters.remove(at: i)
        assignments = assignments.filter { $0.value != id }
        return .success(())
    }
}
