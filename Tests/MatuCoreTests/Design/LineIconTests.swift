import Foundation
import Testing
@testable import MatuCore

/// Unit tests for the design's line icons and the small SVG reader behind them.
@Suite("Line icons")
struct LineIconTests {
    @Test("Every icon parses into at least one shape inside the 24-unit grid")
    func allParse() throws {
        for icon in LineIcon.allCases {
            let shapes = try icon.shapes()
            #expect(!shapes.isEmpty, "\(icon)")
            let b = try #require(LineIconShape.bounds(shapes), "\(icon)")
            #expect(b.minX >= 0 && b.minY >= 0 && b.maxX <= 24 && b.maxY <= 24, "\(icon): \(b)")
        }
    }

    @Test("Absolute and relative lines, and close")
    func lines() throws {
        let s = try LineIconShape.parsePath("M4 4h4v16H4z")
        #expect(s.ops == [.move(.init(4, 4)), .line(.init(8, 4)), .line(.init(8, 20)), .line(.init(4, 20)), .close])
        let r = try LineIconShape.parsePath("M6 6l12 12M18 6L6 18")
        #expect(r.ops == [.move(.init(6, 6)), .line(.init(18, 18)), .move(.init(18, 6)), .line(.init(6, 18))])
    }

    @Test("Packed numbers: flags and signs with no separators")
    func packedNumbers() throws {
        // "a8 8 0 1012 0" is rx 8, ry 8, rotation 0, large 1, sweep 0, dx 12, dy 0.
        let s = try LineIconShape.parsePath("M6 7a8 8 0 1012 0")
        guard case let .cubic(_, _, end) = try #require(s.ops.last) else { Issue.record("no curve"); return }
        #expect(abs(end.x - 18) < 1e-9 && abs(end.y - 7) < 1e-9)
        let c = try LineIconShape.parsePath("M3 20c0-3 3-5 6-5")
        #expect(c.ops.last == .cubic(.init(3, 17), .init(6, 15), .init(9, 15)))
    }

    @Test("An arc stays on its circle: the power icon's arc has centre (12, 7 + √28), radius 8")
    func arcGeometry() throws {
        // From (6, 7) round the bottom to (18, 7): the half-chord is 6, so the
        // centre is √(64 − 36) below the chord and the lowest point is ≈ 20.29.
        let s = try LineIconShape.parsePath("M6 7a8 8 0 1012 0")
        let cy = 7 + 28.0.squareRoot()
        var cur = GlyphPoint(6, 7), lowest = 0.0
        for op in s.ops {
            guard case let .cubic(a, b, e) = op else { continue }
            for k in 0...20 {
                let t = Double(k) / 20, u = 1 - t
                let x = u * u * u * cur.x + 3 * u * u * t * a.x + 3 * u * t * t * b.x + t * t * t * e.x
                let y = u * u * u * cur.y + 3 * u * u * t * a.y + 3 * u * t * t * b.y + t * t * t * e.y
                #expect(abs(((x - 12) * (x - 12) + (y - cy) * (y - cy)).squareRoot() - 8) < 0.01)
                lowest = max(lowest, y)
            }
            cur = e
        }
        #expect(abs(lowest - (cy + 8)) < 0.01)
    }

    @Test("Circles and rounded rectangles become closed paths")
    func elements() throws {
        let shapes = try LineIcon.cal.shapes()
        #expect(shapes.first?.ops.last == .close)
        let dots = try LineIcon.dots.shapes()
        #expect(dots.count == 3)
    }

    @Test("The play icon is filled; the others are stroked")
    func fill() throws {
        #expect(try LineIcon.play.shapes().allSatisfy(\.filled))
        #expect(try LineIcon.mic.shapes().allSatisfy { !$0.filled })
    }

    @Test("Guard: an unknown path command throws instead of drawing half an icon")
    func unknownCommand() {
        #expect(throws: LineIconShape.ParseError.self) { try LineIconShape.parsePath("M4 4Q5 5 6 6") }
        #expect(throws: LineIconShape.ParseError.self) { try LineIconShape.parsePath("M4") }
        #expect(throws: LineIconShape.ParseError.self) { try LineIconShape.parse("<ellipse cx=\"1\"/>") }
    }

    @Test("Parsing is deterministic")
    func deterministic() throws {
        for icon in LineIcon.allCases { #expect(try icon.shapes() == icon.shapes()) }
    }
}
