import AppKit
import PuttCore

/// Pictures painted on the green for the games (GreenMarking.decal). Drawn with the top of the
/// image away from the golfer (+x on the green) and his right on the right (−y).
enum GameArt {
    /// Pixels per meter of green.
    static let pxPerM = 280.0

    private static func context(widthM: Double, heightM: Double) -> CGContext? {
        let w = Int((widthM * pxPerM).rounded()), h = Int((heightM * pxPerM).rounded())
        return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Green-frame point → pixel, for a picture centered on `center` (CG's y is up = +x).
    private static func px(_ p: Vec2, center: Vec2, widthM: Double, heightM: Double) -> CGPoint {
        CGPoint(x: (widthM / 2 - (p.y - center.y)) * pxPerM, y: (heightM / 2 + (p.x - center.x)) * pxPerM)
    }

    private static func drawText(_ s: String, at p: CGPoint, size: CGFloat, color: NSColor, in ctx: CGContext,
                                 rotation: CGFloat = 0) {
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .heavy),
                                                    .foregroundColor: color]
        let str = NSAttributedString(string: s, attributes: attrs)
        let sz = str.size()
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: rotation)
        str.draw(at: CGPoint(x: -sz.width / 2, y: -sz.height / 2))
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Dartboard

    /// The board with its number ring, sized `sizeM` square (from `dartboardSizeM`).
    static func dartboard(_ b: Dartboard) -> (image: CGImage, sizeM: Double)? {
        let numbersBandM = 0.5
        let sizeM = 2 * (b.radiusM + numbersBandM)
        guard let ctx = context(widthM: sizeM, heightM: sizeM) else { return nil }
        let c = CGPoint(x: sizeM / 2 * pxPerM, y: sizeM / 2 * pxPerM)
        let k = CGFloat(pxPerM)
        let black = NSColor(calibratedWhite: 0.08, alpha: 1).cgColor
        let cream = NSColor(calibratedRed: 0.95, green: 0.89, blue: 0.74, alpha: 1).cgColor
        let red = NSColor(calibratedRed: 0.82, green: 0.12, blue: 0.12, alpha: 1).cgColor
        let green = NSColor(calibratedRed: 0.05, green: 0.52, blue: 0.24, alpha: 1).cgColor
        // Number band.
        ctx.setFillColor(NSColor(calibratedWhite: 0.05, alpha: 0.92).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - (CGFloat(b.radiusM + numbersBandM)) * k, y: c.y - CGFloat(b.radiusM + numbersBandM) * k,
                                   width: 2 * CGFloat(b.radiusM + numbersBandM) * k, height: 2 * CGFloat(b.radiusM + numbersBandM) * k))
        // Wedges, outside in: double, outer single, treble, inner single.
        func wedge(_ w: Int, r0: Double, r1: Double, color: CGColor) {
            // Clockwise from up: angle θ (deg) → CG angle 90° − θ.
            let a0 = CGFloat((90 - (Double(w) * 18 - 9)) * Double.pi / 180)
            let a1 = CGFloat((90 - (Double(w) * 18 + 9)) * Double.pi / 180)
            let path = CGMutablePath()
            path.addArc(center: c, radius: CGFloat(r1) * k, startAngle: a0, endAngle: a1, clockwise: true)
            path.addArc(center: c, radius: CGFloat(r0) * k, startAngle: a1, endAngle: a0, clockwise: false)
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        for w in 0..<20 {
            let even = w % 2 == 0  // the 20 wedge: black single, red double and treble
            wedge(w, r0: b.doubleInnerM, r1: b.radiusM, color: even ? red : green)
            wedge(w, r0: b.trebleOuterM, r1: b.doubleInnerM, color: even ? black : cream)
            wedge(w, r0: b.trebleInnerM, r1: b.trebleOuterM, color: even ? red : green)
            wedge(w, r0: b.outerBullM, r1: b.trebleInnerM, color: even ? black : cream)
        }
        // Wire: thin silver lines.
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.75, alpha: 0.9).cgColor)
        ctx.setLineWidth(5)
        for r in [b.radiusM, b.doubleInnerM, b.trebleOuterM, b.trebleInnerM, b.outerBullM] {
            ctx.strokeEllipse(in: CGRect(x: c.x - CGFloat(r) * k, y: c.y - CGFloat(r) * k, width: 2 * CGFloat(r) * k, height: 2 * CGFloat(r) * k))
        }
        for w in 0..<20 {
            let a = (90 - (Double(w) * 18 - 9)) * Double.pi / 180
            ctx.move(to: CGPoint(x: c.x + CGFloat(cos(a) * b.outerBullM) * k, y: c.y + CGFloat(sin(a) * b.outerBullM) * k))
            ctx.addLine(to: CGPoint(x: c.x + CGFloat(cos(a) * b.radiusM) * k, y: c.y + CGFloat(sin(a) * b.radiusM) * k))
        }
        ctx.strokePath()
        // Bulls: 25 green, 50 red, the cup in the middle.
        ctx.setFillColor(green)
        ctx.fillEllipse(in: CGRect(x: c.x - CGFloat(b.outerBullM) * k, y: c.y - CGFloat(b.outerBullM) * k,
                                   width: 2 * CGFloat(b.outerBullM) * k, height: 2 * CGFloat(b.outerBullM) * k))
        ctx.setFillColor(red)
        ctx.fillEllipse(in: CGRect(x: c.x - CGFloat(b.bullM) * k, y: c.y - CGFloat(b.bullM) * k,
                                   width: 2 * CGFloat(b.bullM) * k, height: 2 * CGFloat(b.bullM) * k))
        ctx.setFillColor(NSColor(calibratedWhite: 0.02, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - CGFloat(Cup.radiusM) * k, y: c.y - CGFloat(Cup.radiusM) * k,
                                   width: 2 * CGFloat(Cup.radiusM) * k, height: 2 * CGFloat(Cup.radiusM) * k))
        // Numbers, upright toward the golfer.
        let rn = b.radiusM + numbersBandM / 2
        for (w, n) in Dartboard.numbers.enumerated() {
            let a = (90 - Double(w) * 18) * Double.pi / 180
            drawText("\(n)", at: CGPoint(x: c.x + CGFloat(cos(a) * rn) * k, y: c.y + CGFloat(sin(a) * rn) * k),
                     size: CGFloat(numbersBandM * 0.62) * k, color: .white, in: ctx)
        }
        guard let img = ctx.makeImage() else { return nil }
        return (img, sizeM)
    }

    // MARK: Square grids (tic-tac-toe, Land Grab)

    /// A grid of `cols` × `rows` squares; `owner[i]` (row by row from the near left) is drawn as
    /// X (player 0) / O (player 1) when `marks`, else as a colored fill. `highlight` squares get a
    /// bright outline (winning line, Land Grab's pick cursor or stealable squares).
    static func grid(cols: Int, rows: Int, squareM: Double, owner: [Int?], marks: Bool, highlight: [Int] = [],
                     highlightColor: NSColor = .white, dim: [Int] = []) -> CGImage? {
        let wM = Double(cols) * squareM, hM = Double(rows) * squareM
        let pad = 0.06
        guard let ctx = context(widthM: wM + 2 * pad, heightM: hM + 2 * pad) else { return nil }
        let k = CGFloat(pxPerM)
        let s = CGFloat(squareM) * k
        let o = CGPoint(x: CGFloat(pad) * k, y: CGFloat(pad) * k)
        func rect(_ i: Int) -> CGRect {
            let r = i / cols, c = i % cols
            return CGRect(x: o.x + CGFloat(c) * s, y: o.y + CGFloat(r) * s, width: s, height: s)
        }
        // Faint fill so the squares read on the turf.
        ctx.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.07).cgColor)
        ctx.fill(CGRect(x: o.x, y: o.y, width: CGFloat(cols) * s, height: CGFloat(rows) * s))
        for i in owner.indices {
            guard let p = owner[i] else { continue }
            let r = rect(i).insetBy(dx: s * 0.12, dy: s * 0.12)
            let col = GameColors.nsColor(p)
            if marks {
                ctx.setStrokeColor(col.cgColor)
                ctx.setLineWidth(s * 0.09)
                ctx.setLineCap(.round)
                if p == 0 {
                    ctx.move(to: CGPoint(x: r.minX, y: r.minY)); ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                    ctx.move(to: CGPoint(x: r.minX, y: r.maxY)); ctx.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                    ctx.strokePath()
                } else {
                    ctx.strokeEllipse(in: r)
                }
            } else {
                ctx.setFillColor(col.withAlphaComponent(dim.contains(i) ? 0.25 : 0.55).cgColor)
                ctx.fill(rect(i).insetBy(dx: s * 0.03, dy: s * 0.03))
            }
        }
        // Lines.
        ctx.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.95).cgColor)
        ctx.setLineWidth(max(3, s * 0.035))
        for c in 0...cols {
            ctx.move(to: CGPoint(x: o.x + CGFloat(c) * s, y: o.y))
            ctx.addLine(to: CGPoint(x: o.x + CGFloat(c) * s, y: o.y + CGFloat(rows) * s))
        }
        for r in 0...rows {
            ctx.move(to: CGPoint(x: o.x, y: o.y + CGFloat(r) * s))
            ctx.addLine(to: CGPoint(x: o.x + CGFloat(cols) * s, y: o.y + CGFloat(r) * s))
        }
        ctx.strokePath()
        ctx.setStrokeColor(highlightColor.cgColor)
        ctx.setLineWidth(max(5, s * 0.06))
        for i in highlight where i >= 0 && i < cols * rows {
            ctx.stroke(rect(i).insetBy(dx: s * 0.04, dy: s * 0.04))
        }
        return ctx.makeImage()
    }

    /// Size on the green of a `grid` picture.
    static func gridSizeM(cols: Int, rows: Int, squareM: Double) -> CGSize {
        CGSize(width: Double(cols) * squareM + 0.12, height: Double(rows) * squareM + 0.12)
    }
}
