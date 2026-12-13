import CoreMedia
import CoreVideo

/// One video frame with its real presentation time (CLAUDE.md rule 2).
/// Pixel buffers are 4:2:0 bi-planar full range: plane 0 is the luma the tracker reads.
struct Frame {
    let pixelBuffer: CVPixelBuffer
    let timestampSec: Double
    /// Delivery order, from 0.
    let index: Int
}

/// The pixel format every source asks for: luma plane without color conversion.
let piwPixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange

extension CMSampleBuffer {
    var presentationSeconds: Double { CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(self)) }
}
