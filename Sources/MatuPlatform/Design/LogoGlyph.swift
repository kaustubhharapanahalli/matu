import CoreGraphics
import MatuCore

/// The app's mark as a menu-bar glyph: ಮಾತು written as "ma", with Me talking.
///
/// The letters are one connected body. The headline (the long-a sign) starts
/// left of the m and curves down into its first stem; the m hangs from it; it
/// sweeps down into the a's stem and out as the a's tail. The sideways u over
/// the m (ು, which with the m's first stem and the headline makes ತು) starts
/// over the first stem and curves back onto the headline over the third. Me,
/// a head with an open mouth, floats past the a's tail, turned back across
/// the word as if answering.
///
/// The geometry is `Resources/Logo/matu-glyph.svg`, drawn on a 1440-unit
/// design grid and fitted into the 18-point frame. The app icon adds the
/// other people (Others, the listeners under the m and a thinker); at 18
/// points they would blur, so the glyph keeps only Me.
public enum LogoGlyph {
    /// The menu-bar size, in points.
    public static let menuBarSize = 18.0

    /// Stroke width of the letters, in design units.
    static let stroke = 84.0
    /// Me's head: centre and radius in design units, mouth opening in degrees.
    static let meCentre = CGPoint(x: 1124, y: 772)
    static let meRadius = 78.0
    static let mouthOpening = 62.0
    /// The design-unit box fitted into the frame, and the margin left around it, in points.
    private static let box = CGRect(x: 240, y: 330, width: 990, height: 530)
    private static let margin = 0.5

    /// The glyph's filled outline, scaled to `size` points, y down.
    public static func path(size: Double) -> CGPath {
        let letters = skeleton().copy(strokingWithWidth: stroke, lineCap: .round, lineJoin: .round, miterLimit: 10)
        let glyph = letters.union(head(centre: meCentre, radius: meRadius, facing: 180))
        var k = transform(size: size)
        return glyph.copy(using: &k) ?? glyph
    }

    /// Maps a point on the design grid to the frame of side `size`.
    static func point(_ x: Double, _ y: Double, size: Double) -> CGPoint {
        CGPoint(x: x, y: y).applying(transform(size: size))
    }

    private static func transform(size: Double) -> CGAffineTransform {
        let s = size / menuBarSize * (menuBarSize - 2 * margin) / max(box.width, box.height)
        let tx = (size - s * box.width) / 2 - s * box.minX
        let ty = (size - s * box.height) / 2 - s * box.minY
        return CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: tx, ty: ty)
    }

    /// The letters' centre lines, as in the SVG.
    private static func skeleton() -> CGPath {
        let p = CGMutablePath()
        func c(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x: Double, _ y: Double) {
            p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        func l(_ x: Double, _ y: Double) { p.addLine(to: CGPoint(x: x, y: y)) }
        func m(_ x: Double, _ y: Double) { p.move(to: CGPoint(x: x, y: y)) }
        // Headline's left line, curving down into the m's first stem.
        m(300, 545); l(360, 545); c(396, 545, 420, 570, 420, 610); l(420, 770)
        // The m's two arches and its second and third stems.
        m(420, 615); c(420, 572, 450, 545, 490, 545); c(530, 545, 560, 572, 560, 615); l(560, 770)
        m(560, 615); c(560, 572, 590, 545, 630, 545); c(670, 545, 700, 572, 700, 615); l(700, 770)
        // Headline over the m, sweeping into the a's stem and out as its tail.
        m(490, 545); l(870, 545); c(910, 545, 930, 570, 930, 610); l(930, 718)
        c(930, 752, 950, 772, 982, 772); l(990, 772)
        // The a's bowl.
        m(922, 646); c(907, 627, 890, 617, 865, 617); c(825, 617, 802, 650, 802, 694)
        c(802, 740, 827, 770, 865, 770); c(898, 770, 916, 750, 922, 726)
        // The sideways u (ು) over the m.
        m(420, 380); l(618, 380); c(672, 380, 700, 418, 700, 462); c(700, 507, 672, 545, 618, 545)
        return p
    }

    /// A talking head: a disc with a wedge-shaped open mouth.
    /// - Parameter facing: Direction the mouth opens, in degrees (0 right, 180 left).
    private static func head(centre o: CGPoint, radius r: Double, facing: Double) -> CGPath {
        let disc = CGPath(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r), transform: nil)
        let f = facing * .pi / 180, h = mouthOpening / 2 * .pi / 180
        // The mouth's corner sits just in front of the centre, so it reads as a mouth, not a pie slice.
        let corner = CGPoint(x: o.x + 0.08 * r * cos(f), y: o.y - 0.08 * r * sin(f))
        func far(_ a: Double) -> CGPoint { CGPoint(x: o.x + 2 * r * cos(a), y: o.y - 2 * r * sin(a)) }
        let mouth = CGMutablePath()
        mouth.addLines(between: [corner, far(f + h), far(f - h)])
        mouth.closeSubpath()
        return disc.subtracting(mouth)
    }

    /// Renders the glyph into a square bitmap exactly its size.
    /// - Returns: The rendering, or `nil` for a non-positive size or scale.
    public static func render(size: Double, scale: Double, ink: RGB, background: RGB) -> GlyphRenderer.Rendering? {
        guard size > 0, scale > 0 else { return nil }
        return GlyphRenderer.render(path(size: size), size: size, scale: scale, ink: ink, background: background)
    }
}
