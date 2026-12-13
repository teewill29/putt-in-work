import Foundation

/// An 8-bit luma image (or a copy of a camera frame's luma plane), row-major with padding.
public struct GrayImage: Sendable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, bytesPerRow >= width, pixels.count >= bytesPerRow * (height - 1) + width else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }

    @inline(__always) public func at(_ x: Int, _ y: Int) -> UInt8 { pixels[y * bytesPerRow + x] }

    /// Bilinear sample. Coordinates follow OpenCV and the lens model: pixel (i, j)'s value sits
    /// at exactly (i, j). Nil outside the image.
    public func sample(_ x: Double, _ y: Double) -> Double? {
        let fx = x, fy = y
        guard fx >= 0, fy >= 0, fx <= Double(width - 1), fy <= Double(height - 1) else { return nil }
        let x0 = min(Int(fx), max(width - 2, 0)), y0 = min(Int(fy), max(height - 2, 0))
        let tx = fx - Double(x0), ty = fy - Double(y0)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let a = Double(at(x0, y0)), b = Double(at(x1, y0)), c = Double(at(x0, y1)), d = Double(at(x1, y1))
        return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
    }
}
