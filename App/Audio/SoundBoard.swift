import AVFoundation
import Foundation
import PuttCore

/// Course sound (SPEC.md Phase 5, moved up by the owner): putter strike, the roll fading as the
/// ball slows, the ball dropping and rattling in the cup, birds and a light breeze. All of it is
/// synthesized here except the putter strikes and the cup drop, recordings the owner supplied.
/// Plays on AVAudioEngine's own threads.
@MainActor
final class SoundBoard {
    static let shared = SoundBoard()

    private let engine = AVAudioEngine()
    private let fx = AVAudioPlayerNode()
    private let strikeNode = AVAudioPlayerNode()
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
        for n in [fx, strikeNode, rollNode, birds, air] {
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
        strikeNode.play()
        rollNode.play()
        birds.play()
        scheduleBirds()
    }

    func stop() {
        birdTimer?.invalidate()
        birdTimer = nil
        guard started else { return }
        for n in [fx, strikeNode, rollNode, birds, air] { n.stop() }
        engine.stop()
        started = false
    }

    private func applyVolume() { engine.mainMixerNode.outputVolume = muted ? 0 : volume }

    // MARK: Events

    /// Putter on ball: one of the owner's recorded strikes (putt-1…8.wav, cut from the clip he
    /// chose), picked at random and never the same one twice in a row; louder for faster putts.
    func strike(speedMps: Double) {
        guard started, !strikeRecordings.isEmpty else { return }
        var k = Int(synth.uniform(0, Double(strikeRecordings.count) - 0.001))
        if strikeRecordings.count > 1 && k == lastStrike { k = (k + 1) % strikeRecordings.count }
        lastStrike = k
        strikeNode.volume = Float(min(1, 0.45 + speedMps / 3))
        strikeNode.scheduleBuffer(strikeRecordings[k], at: nil)
    }

    private var lastStrike = -1
    private lazy var strikeRecordings: [AVAudioPCMBuffer] = (1...8).compactMap { self.recording("putt-\($0)") }

    /// The roll's sound for the whole putt, its loudness following the ball's speed.
    func roll(_ r: RollResult) {
        guard started, let last = r.samples.last, last.timeSec > 0 else { return }
        rollNode.stop()
        rollNode.play()
        rollNode.scheduleBuffer(rollBuffer(r), at: nil)
        if r.outcome == .holed {
            let delayNs = UInt64(last.timeSec * 1e9)
            // Speed arriving at the cup: the fastest of the last few samples (the final one may
            // already be in the hole).
            let entry: Double = r.samples.suffix(4).map { $0.velocity.length }.max() ?? 0
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delayNs)
                self?.cup(entrySpeedMps: entry)
            }
        }
    }

    /// Ball drops: the owner's recording of a real ball rattling into a cup (cup-rattle.wav,
    /// chosen by him after build 47; the synthesized drops didn't sound right). Falls back to
    /// Synth.cup if the file is missing from the bundle.
    func cup(entrySpeedMps: Double) {
        guard started else { return }
        if let rec = cupRecording {
            fx.scheduleBuffer(rec, at: nil)
        } else {
            fx.scheduleBuffer(buffer(synth.cup(entrySpeedMps: entrySpeedMps)), at: nil)
        }
    }

    private lazy var cupRecording: AVAudioPCMBuffer? = self.recording("cup-rattle")

    /// A bundled mono 44.1 kHz WAV, read once into the engine's format.
    private func recording(_ name: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let file = try? AVAudioFile(forReading: url),
              file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == self.format.sampleRate,
              let b = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: b)) != nil else { return nil }
        return b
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

    private func rollBuffer(_ r: RollResult) -> AVAudioPCMBuffer {
        let speeds: [(timeSec: Double, speedMps: Double)] = r.samples.map { ($0.timeSec, $0.velocity.length) }
        return buffer(synth.roll(speeds: speeds))
    }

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
