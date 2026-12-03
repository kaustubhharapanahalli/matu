import Foundation
import Testing
@testable import MatuCore

@Suite("Glyphs: geometry")
struct GlyphGeometryTests {
    @Test("Functional: every glyph's ink, stroke width included, stays inside the 24 grid with a 1-unit margin")
    func insideGrid() {
        for g in Glyph.allCases {
            let b = g.inkBounds
            #expect(b.minX >= 1 && b.minY >= 1 && b.maxX <= 23 && b.maxY <= 23, "\(g): \(b)")
        }
    }

    @Test("Every glyph is drawn with the guide's 1.5 stroke on the 24 grid")
    func strokeAndGrid() {
        #expect(Glyph.grid == 24)
        #expect(Glyph.stroke == Theme.Icon.stroke)
    }

    @Test("The set covers every app-specific icon the brief names, each with its word and the icon it replaces")
    func coverage() {
        #expect(Set(Glyph.allCases) == [.ask, .mark, .recordCall, .recordInPerson, .recording,
                                         .summarizeAgain, .notesFilledOut, .draftFollowUp])
        for g in Glyph.allCases {
            #expect(!g.word.isEmpty)
            #expect(!g.replaces.isEmpty)
            #expect(!g.nearest.isEmpty)
        }
    }

    @Test("Every glyph draws on the page's hanging margin: each has a vertical rule")
    func marginLanguage() {
        for g in Glyph.allCases {
            let hasRule = g.strokes.contains {
                if case let .line(a, b) = $0 { return a.x == b.x && abs(a.y - b.y) >= 8 } else { return false }
            }
            #expect(hasRule, "\(g) has no margin rule")
        }
    }

    @Test("Guard: no glyph contains a spiral, coil, curl or loop (no arc turns more than 220°, no glyph more than 220° in all)")
    func noCurls() {
        for g in Glyph.allCases {
            var total = 0.0
            for case let .arc(_, _, start, end) in g.strokes {
                #expect(end > start, "\(g): arcs run forward")
                #expect(end - start <= 220, "\(g): arc of \(end - start)°")
                total += end - start
            }
            #expect(total <= 220, "\(g): arcs turn \(total)° in all")
        }
    }

    @Test("Guard: no two glyphs share a drawing")
    func distinct() {
        let drawings = Glyph.allCases.map(\.strokes)
        #expect(Set(drawings).count == drawings.count)
    }

    @Test("Guard: degenerate strokes are refused (zero-length lines, non-positive radii)")
    func noDegenerate() {
        for g in Glyph.allCases {
            for s in g.strokes {
                switch s {
                case let .line(a, b): #expect(a != b, "\(g)")
                case let .polyline(pts): #expect(pts.count >= 2, "\(g)")
                case let .arc(_, r, _, _), let .dot(_, r): #expect(r > 0, "\(g)")
                }
            }
        }
    }

    @Test("Determinism: bounds are the same on every call")
    func determinism() {
        for g in Glyph.allCases { #expect(g.inkBounds == g.inkBounds) }
    }
}
