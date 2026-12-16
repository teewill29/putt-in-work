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
    private var synth = Synth(seed: UInt64(Date().timeIntervalSince1970))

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

    // MARK: Synthesis (math in Synth.swift)

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let n = AVAudioFrameCount(max(1, samples.count))
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        b.frameLength = n
        let ch = b.floatChannelData![0]
        for i in 0..<samples.count { ch[i] = samples[i] }
        return b
    }

    private func strikeBuffer(loudness: Double) -> AVAudioPCMBuffer { buffer(synth.strike(loudness: loudness)) }

    private func rollBuffer(_ r: RollResult) -> AVAudioPCMBuffer {
        let speeds: [(timeSec: Double, speedMps: Double)] = r.samples.map { ($0.timeSec, $0.velocity.length) }
        return buffer(synth.roll(speeds: speeds))
    }

    private func cupBuffer() -> AVAudioPCMBuffer { buffer(synth.cup()) }
    private func breeze(seconds: Double) -> AVAudioPCMBuffer { buffer(synth.breeze(seconds: seconds)) }
    private func chirpBuffer() -> AVAudioPCMBuffer { buffer(synth.chirp()) }

    private func scheduleBirds() {
        birdTimer?.invalidate()
        let wait: Double = synth.uniform(3, 12)
        birdTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.started else { return }
                let pan: Double = self.synth.uniform(-0.8, 0.8)
                self.birds.pan = Float(pan)
                self.birds.scheduleBuffer(self.chirpBuffer(), at: nil)
                self.scheduleBirds()
            }
        }
    }
}
