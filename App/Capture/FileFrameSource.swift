import AVFoundation
import PuttCore

/// Reads every frame of a recorded clip with its exact presentation time. No playback, no drops.
final class FileFrameSource {
    struct Info {
        let width: Int
        let height: Int
        let nominalFps: Double
        let durationSec: Double
        let codec: String
    }

    struct Summary {
        let info: Info
        let frames: Int
        let timing: FrameTimingStats?
        /// How fast this Mac decoded the clip, frames per second.
        let decodeFps: Double
        let lumaPlaneOK: Bool
    }

    enum ReadError: LocalizedError {
        case noVideoTrack
        case cannotRead(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "This file has no video track."
            case .cannotRead(let why): return "Couldn't read the video: \(why)"
            }
        }
    }

    let url: URL

    init(url: URL) { self.url = url }

    /// Reads the whole clip on the calling task. `onFrame` runs for every frame, in order;
    /// return false to stop early.
    func readAll(onFrame: (Frame) -> Bool) async throws -> Summary {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ReadError.noVideoTrack }
        let (size, fps, formats) = try await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        let duration = try await asset.load(.duration)
        let codec = formats.first.map { Self.fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
        let info = Info(width: Int(size.width), height: Int(size.height), nominalFps: Double(fps),
                        durationSec: CMTimeGetSeconds(duration), codec: codec)

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw ReadError.cannotRead(error.localizedDescription) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: piwPixelFormat,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ReadError.cannotRead("reader rejected the track output") }
        reader.add(output)
        guard reader.startReading() else {
            throw ReadError.cannotRead(reader.error?.localizedDescription ?? "unknown error")
        }

        var timestamps: [Double] = []
        var lumaOK = true
        let started = Date()
        while let sample = output.copyNextSampleBuffer() {
            guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
            if timestamps.isEmpty {
                lumaOK = CVPixelBufferGetPixelFormatType(pb) == piwPixelFormat && CVPixelBufferGetPlaneCount(pb) == 2
            }
            let frame = Frame(pixelBuffer: pb, timestampSec: sample.presentationSeconds, index: timestamps.count)
            timestamps.append(frame.timestampSec)
            if !onFrame(frame) {
                reader.cancelReading()
                break
            }
        }
        if reader.status == .failed {
            throw ReadError.cannotRead(reader.error?.localizedDescription ?? "unknown error")
        }
        let elapsed = Date().timeIntervalSince(started)
        return Summary(info: info, frames: timestamps.count, timing: FrameTimingStats.analyze(timestamps),
                       decodeFps: elapsed > 0 ? Double(timestamps.count) / elapsed : 0, lumaPlaneOK: lumaOK)
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
    }
}
