import MatuCore
import SwiftUI

/// One of the design's line icons, stroked in the current foreground style.
///
/// Drawn at 15 points by default, with the design's 1.6-unit stroke scaled
/// from the 24-unit grid, so it matches the mockup pixel for pixel.
struct LineIconView: View {
    let icon: LineIcon
    var size: CGFloat = CGFloat(LineIcon.size)

    var body: some View {
        let shapes = (try? icon.shapes()) ?? []
        Canvas { ctx, sz in
            let k = min(sz.width, sz.height) / 24
            for s in shapes {
                let p = Self.path(s, scale: k)
                if s.filled {
                    ctx.fill(p, with: .foreground)
                } else {
                    ctx.stroke(p, with: .foreground,
                               style: StrokeStyle(lineWidth: LineIcon.stroke * k, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func path(_ s: LineIconShape, scale k: CGFloat) -> Path {
        var p = Path()
        func pt(_ g: GlyphPoint) -> CGPoint { CGPoint(x: g.x * k, y: g.y * k) }
        for op in s.ops {
            switch op {
            case let .move(a): p.move(to: pt(a))
            case let .line(a): p.addLine(to: pt(a))
            case let .cubic(a, b, c): p.addCurve(to: pt(c), control1: pt(a), control2: pt(b))
            case .close: p.closeSubpath()
            }
        }
        return p
    }
}
