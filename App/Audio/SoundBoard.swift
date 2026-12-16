import AVFoundation
import Foundation
import PuttCore

/// Course sound (SPEC.md Phase 5, moved up by the owner): putter strike, the roll fading as the
/// ball slows, the ball dropping and rattling in the cup, birds and a light breeze. Everything is
/// synthesized here: nothing recorded, nothing licensed. Plays on AVAudioEngine's own threads.
@MainActor
final class SoundBoard {
    static let shared = SoundBoard()

    private let engine = AVAudioEngine()
    private let fx = AVAudioPlayerNode()
    private let rollNode = AVAudioPlayerNode()
    private let birds = AVAudioPlayerNode()
    private let air = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var started = false
    private var birdTimer: Timer?
    private var rng = SplitMix64(seed: UInt64(Date().timeIntervalSince1970))

    var volume: Float = Float(UserDefaults.standard.object(forKey: "sound.volume") as? Double ?? 0.8) {
        didSet { UserDefaults.standard.set(Double(volume), forKey: "sound.volume"); applyVolume() }
    }
    var muted: Bool = UserDefaults.standard.bool(forKey: "sound.muted") {
        didSet { UserDefaults.standard.set(muted, forKey: "sound.muted"); applyVolume() }
    }

    private init() {}

    /// Starts the engine and the ambience (when the TV opens).
    func start() {
        guard !started else { return }
        for n in [fx, rollNode, birds, air] {
            engine.attach(n)
            engine.connect(n, to: engine.mainMixerNode, format: format)
        }
        do {
            try engine.start()
        } catch {
            return  // no output device: stay silent
        }
        started = true
        applyVolume()
        air.volume = 0.5
        air.scheduleBuffer(breeze(seconds: 6), at: nil, options: .loops)
        air.play()
        fx.play()
        rollNode.play()
        birds.play()
        scheduleBirds()
    }

    func stop() {
        birdTimer?.invalidate()
        birdTimer = nil
        guard started else { return }
        for n in [fx, rollNode, birds, air] { n.stop() }
        engine.stop()
        started = false
    }

    private func applyVolume() { engine.mainMixerNode.outputVolume = muted ? 0 : volume }

    // MARK: Events

    /// Putter on ball; louder for faster putts.
    func strike(speedMps: Double) {
        guard started else { return }
        fx.scheduleBuffer(strikeBuffer(loudness: min(1, 0.35 + speedMps / 3)), at: nil)
    }

    /// The roll's sound for the whole putt, its loudness following the ball's speed.
    func roll(_ r: RollResult) {
        guard started, let last = r.samples.last, last.timeSec > 0 else { return }
        rollNode.stop()
        rollNode.play()
        rollNode.scheduleBuffer(rollBuffer(r), at: nil)
        if r.outcome == .holed {
            let delayNs = UInt64(last.timeSec * 1e9)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                self?.cup()
            }
        }
    }

    /// Ball drops: thunk on the bottom, then a short rattle against the liner.
    func cup() {
        guard started else { return }
        fx.scheduleBuffer(cupBuffer(), at: nil)
    }

    // MARK: Synthesis

    private func buffer(seconds: Double, _ fill: (Int, Double) -> Float) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(max(1, seconds * format.sampleRate))
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        b.frameLength = n
        let ch = b.floatChannelData![0]
        for i in 0..<Int(n) { ch[i] = fill(i, Double(i) / format.sampleRate) }
        return b
    }

    private func noise() -> Double { Double(rng.next() % 2_000_001) / 1_000_000 - 1 }

    private func strikeBuffer(loudness: Double) -> AVAudioPCMBuffer {
        buffer(seconds: 0.15) { _, t in
            let click = noise() * exp(-t / 0.0015)
            let ring = 0.55 * sin(2 * .pi * 2350 * t) * exp(-t / 0.018) + 0.4 * sin(2 * .pi * 1150 * t) * exp(-t / 0.03)
            let body = 0.3 * sin(2 * .pi * 420 * t) * exp(-t / 0.025)
            return Float(loudness * 0.6 * (0.7 * click + ring + body))
        }
    }

    private func rollBuffer(_ r: RollResult) -> AVAudioPCMBuffer {
        let s = r.samples
        let v0 = max(0.05, s.first.map { $0.velocity.length } ?? 1)
        var lp = 0.0, lp2 = 0.0
        var k = 0
        return buffer(seconds: s.last!.timeSec + 0.05) { _, t in
            while k + 1 < s.count, s[k + 1].timeSec <= t { k += 1 }
            let v = k + 1 < s.count ? s[k].velocity.length : 0
            let env = pow(min(1, v / v0), 0.8) * min(1, t / 0.03)
            // Low rumble: noise through two one-pole low-passes (about 300 Hz).
            lp += 0.045 * (noise() - lp)
            lp2 += 0.045 * (lp - lp2)
            return Float(2.0 * env * lp2 * (0.6 + 0.4 * min(1, v0 / 2)))
        }
    }

    private func cupBuffer() -> AVAudioPCMBuffer {
        let rattles: [(Double, Double, Double)] = [(0.055, 0.7, 1750), (0.10, 0.45, 1900), (0.14, 0.3, 1650), (0.17, 0.18, 1800)]
        return buffer(seconds: 0.35) { _, t in
            var x = 0.8 * sin(2 * .pi * 165 * t) * exp(-t / 0.045) + 0.4 * noise() * exp(-t / 0.004)
            for (at, a, f) in rattles where t >= at {
                let u = t - at
                x += a * (0.6 * sin(2 * .pi * f * u) * exp(-u / 0.009) + 0.4 * noise() * exp(-u / 0.002))
            }
            return Float(0.55 * x)
        }
    }

    private func breeze(seconds: Double) -> AVAudioPCMBuffer {
        var lp = 0.0
        let n = seconds
        return buffer(seconds: seconds) { _, t in
            lp += 0.01 * (noise() - lp)
            // Slow swell that starts and ends at the same level, so the loop has no seam.
            let swell = 0.6 + 0.4 * sin(2 * .pi * t / n)
            return Float(1.5 * lp * swell)
        }
    }

    private func chirpBuffer() -> AVAudioPCMBuffer {
        let count = 2 + Int(rng.next() % 4)
        let f0 = 2800 + Double(rng.next() % 1800)
        let sweep = Double(Int(rng.next() % 3000)) - 1500
        let len = 0.05 + Double(rng.next() % 70) / 1000
        let gap = 0.03 + Double(rng.next() % 60) / 1000
        let total = Double(count) * (len + gap)
        var phase = 0.0
        return buffer(seconds: total) { _, t in
            let period = len + gap
            let u = t.truncatingRemainder(dividingBy: period)
            guard u < len else { return 0 }
            let f = f0 + sweep * (u / len) + 120 * sin(2 * .pi * 45 * u)
            phase += 2 * .pi * f / 44_100
            let env = sin(.pi * u / len)
            return Float(0.12 * env * env * sin(phase))
        }
    }

    private func scheduleBirds() {
        birdTimer?.invalidate()
        let wait = 3 + Double(rng.next() % 900) / 100
        birdTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started else { return }
                self.birds.pan = Float(Double(self.rng.next() % 1600) / 1000 - 0.8)
                self.birds.scheduleBuffer(self.chirpBuffer(), at: nil)
                self.scheduleBirds()
            }
        }
    }
}
