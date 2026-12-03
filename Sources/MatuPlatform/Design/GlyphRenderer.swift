import CoreGraphics
import Foundation
import MatuCore

/// Builds Core Graphics paths for `Glyph`s, and renders them to pixels for
/// tests and the comparison sheet. The SwiftUI `GlyphShape` wraps `path`.
public enum GlyphRenderer {
    /// The glyph's outline as a stroked path (stroke 1.5 on the 24 grid,
    /// round caps and joins), scaled to `size` points, y down.
    /// - Parameters:
    ///   - glyph: The glyph.
    ///   - size: The side of the square frame, in points.
    public static func path(_ glyph: Glyph, size: Double) -> CGPath {
        let k = size / Glyph.grid
        func p(_ g: GlyphPoint) -> CGPoint { CGPoint(x: g.x * k, y: g.y * k) }
        let lines = CGMutablePath()
        let dots = CGMutablePath()
        for s in glyph.strokes {
            switch s {
            case let .line(a, b):
                lines.move(to: p(a)); lines.addLine(to: p(b))
            case let .polyline(pts):
                guard let first = pts.first else { continue }
                lines.move(to: p(first))
                for q in pts.dropFirst() { lines.addLine(to: p(q)) }
            case let .arc(c, r, start, end):
                let a0 = start * .pi / 180
                lines.move(to: CGPoint(x: (c.x + r * cos(a0)) * k, y: (c.y + r * sin(a0)) * k))
                lines.addArc(center: p(c), radius: r * k, startAngle: a0, endAngle: end * .pi / 180, clockwise: false)
            case let .dot(c, r):
                dots.addEllipse(in: CGRect(x: (c.x - r) * k, y: (c.y - r) * k, width: 2 * r * k, height: 2 * r * k))
            }
        }
        let out = CGMutablePath()
        out.addPath(lines.copy(strokingWithWidth: Glyph.stroke * k, lineCap: .round, lineJoin: .round, miterLimit: 10))
        out.addPath(dots)
        return out
    }

    /// Pixels of one rendering.
    public struct Rendering: Equatable, Sendable {
        /// RGBA bytes, row by row.
        public var pixels: [UInt8]
        /// Pixels that differ visibly from the background.
        public var inkPixels: Int
        /// Ink pixels in the outermost row or column, which would mean clipping.
        public var inkOnEdge: Int
    }

    /// Renders a glyph into a square bitmap exactly its size.
    /// - Parameters:
    ///   - size: Side in points; must be positive.
    ///   - scale: Pixels per point; must be positive.
    ///   - ink: Stroke colour.
    ///   - background: Fill behind it.
    /// - Returns: The rendering, or `nil` for a non-positive size or scale.
    public static func render(_ glyph: Glyph, size: Double, scale: Double, ink: RGB, background: RGB) -> Rendering? {
        guard size > 0, scale > 0 else { return nil }
        return render(path(glyph, size: size), size: size, scale: scale, ink: ink, background: background)
    }

    /// Renders any y-down outline in a square `size` frame and counts its ink.
    static func render(_ outline: CGPath, size: Double, scale: Double, ink: RGB, background: RGB) -> Rendering? {
        guard let image = image(outline, size: size, scale: scale, ink: ink, background: background),
              let data = image.dataProvider?.data as Data? else { return nil }
        let side = image.width
        let bytes = [UInt8](data)
        let bg = [background.red, background.green, background.blue].map { UInt8(($0 * 255).rounded()) }
        var ink = 0, edge = 0
        for y in 0..<side {
            for x in 0..<side {
                let i = y * image.bytesPerRow + x * 4
                let d = (0..<3).map { abs(Int(bytes[i + $0]) - Int(bg[$0])) }.max() ?? 0
                if d > 24 {
                    ink += 1
                    if x == 0 || y == 0 || x == side - 1 || y == side - 1 { edge += 1 }
                }
            }
        }
        return Rendering(pixels: bytes, inkPixels: ink, inkOnEdge: edge)
    }

    /// The glyph as an image, for the comparison sheet.
    public static func image(_ glyph: Glyph, size: Double, scale: Double, ink: RGB, background: RGB) -> CGImage? {
        guard size > 0, scale > 0 else { return nil }
        return image(path(glyph, size: size), size: size, scale: scale, ink: ink, background: background)
    }

    static func image(_ outline: CGPath, size: Double, scale: Double, ink: RGB, background: RGB) -> CGImage? {
        guard size > 0, scale > 0 else { return nil }
        let side = Int((size * scale).rounded())
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(srgbRed: background.red, green: background.green, blue: background.blue, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // Flip so the y-down glyph grid draws upright.
        ctx.translateBy(x: 0, y: CGFloat(side))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        ctx.addPath(outline)
        ctx.setFillColor(CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 1))
        ctx.fillPath(using: .winding)
        return ctx.makeImage()
    }
}
