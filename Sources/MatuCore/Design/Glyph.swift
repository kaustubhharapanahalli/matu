import Foundation

/// A point on the 24-unit glyph grid; y grows downwards, as on screen.
public struct GlyphPoint: Hashable, Sendable {
    /// Across the grid, from 0 at the left.
    public var x: Double
    /// Down the grid, from 0 at the top.
    public var y: Double
    /// Creates a point at (`x`, `y`).
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// One stroke of a glyph. Strokes are 1.5 units wide with round caps and
/// joins; a `dot` is filled.
public enum GlyphStroke: Hashable, Sendable {
    /// A straight line between two points.
    case line(GlyphPoint, GlyphPoint)
    /// Straight lines joining the points in order.
    case polyline([GlyphPoint])
    /// An arc drawn from `start` to `end` degrees (0° points right, 90° down), `end > start`.
    case arc(center: GlyphPoint, radius: Double, start: Double, end: Double)
    /// A filled circle.
    case dot(center: GlyphPoint, radius: Double)
}

/// The ink rectangle of a glyph on its grid.
public struct GlyphBounds: Hashable, Sendable, CustomStringConvertible {
    /// The ink's extent on each axis, in grid units.
    public var minX, minY, maxX, maxY: Double
    /// The bounds as `x minX…maxX, y minY…maxY`.
    public var description: String { "x \(minX)…\(maxX), y \(minY)…\(maxY)" }
}

/// Matu's own outline icons, for the things only Matu does.
///
/// They share one drawing language taken from the Paper page itself: a
/// vertical rule for the hanging margin, short horizontal ticks for
/// timestamps in the margin, ruled lines for text, and the prime mark ′
/// (the symbol for minutes). No glyph uses a spiral, coil, curl or loop
/// (a test enforces this). Universal controls (search, settings, Finder,
/// close, play and pause, copy) stay SF Symbols; see the Paper ADR.
public enum Glyph: String, CaseIterable, Hashable, Sendable {
    case ask, mark, recordCall, recordInPerson, recording, summarizeAgain, notesFilledOut, draftFollowUp

    /// The grid the strokes are drawn on.
    public static let grid = 24.0
    /// Stroke width in grid units (the guide's `icon.stroke`).
    public static let stroke = 1.5

    private typealias P = GlyphPoint

    /// The margin rule most glyphs hang from.
    private static func rule(_ x: Double, _ top: Double = 4, _ bottom: Double = 20) -> GlyphStroke {
        .line(P(x, top), P(x, bottom))
    }

    /// A prime mark ′ whose top is at `(x, y)`.
    private static func prime(_ x: Double, _ y: Double) -> GlyphStroke {
        .line(P(x, y), P(x - 1, y + 3))
    }

    /// The strokes, in drawing order.
    public var strokes: [GlyphStroke] {
        switch self {
        case .ask:
            // A query mark in the margin, beside two ruled lines.
            return [Self.rule(10),
                    .arc(center: P(5.5, 7), radius: 2.5, start: 200, end: 400),
                    .polyline([P(7.42, 8.61), P(5.5, 10.5), P(5.5, 12.5)]),
                    .dot(center: P(5.5, 16), radius: 1),
                    .line(P(13, 9), P(21, 9)), .line(P(13, 16), P(18, 16))]
        case .mark:
            // A timestamp tick hung in the margin, with its prime, and the marked line.
            return [Self.rule(10), .line(P(4, 13), P(10, 13)), Self.prime(7.5, 6.5), .line(P(13, 13), P(21, 13))]
        case .recordCall:
            // Two facing margins, one line from each side: two parties, two tracks.
            return [Self.rule(4), Self.rule(20), .line(P(4, 9), P(14, 9)), .line(P(20, 15), P(10, 15))]
        case .recordInPerson:
            // One margin, two short ruled lines: two voices on one page.
            return [Self.rule(5), .line(P(9, 9), P(20, 9)), .line(P(9, 15), P(16, 15))]
        case .recording:
            // The minute being counted: a margin, the recording dot, its prime.
            return [Self.rule(6, 5, 19), .dot(center: P(13, 12), radius: 3.5), Self.prime(20, 6.5)]
        case .summarizeAgain:
            // The page's lines, and a return to write them again.
            return [Self.rule(5), .line(P(9, 6), P(20, 6)), .line(P(9, 11), P(16, 11)),
                    .polyline([P(20, 10), P(20, 17), P(9, 17)]),
                    .polyline([P(12, 14), P(9, 17), P(12, 20)])]
        case .notesFilledOut:
            // A short note in the margin grown into ruled lines on the page.
            return [Self.rule(10), .line(P(3, 7), P(7, 7)),
                    .line(P(13, 7), P(21, 7)), .line(P(13, 12), P(21, 12)), .line(P(13, 17), P(18, 17))]
        case .draftFollowUp:
            // The page's edge and lines, and an arrow leaving it.
            return [Self.rule(16, 4, 13), .line(P(4, 6), P(13, 6)), .line(P(4, 10), P(10, 10)),
                    .line(P(5, 18), P(20, 18)), .polyline([P(17, 15), P(20, 18), P(17, 21)])]
        }
    }

    /// The word that always goes with the glyph.
    public var word: String {
        switch self {
        case .ask: return "Ask"
        case .mark: return "Mark"
        case .recordCall: return "Record call"
        case .recordInPerson: return "Record in person"
        case .recording: return "Recording"
        case .summarizeAgain: return "Summarise again"
        case .notesFilledOut: return "Your notes, filled out"
        case .draftFollowUp: return "Draft follow-up"
        }
    }

    /// The stock SF Symbol the app used before (or would reach for), which this glyph replaces.
    public var replaces: String {
        switch self {
        case .ask: return "sparkles"
        case .mark: return "diamond"
        case .recordCall: return "phone"
        case .recordInPerson: return "person.2"
        case .recording: return "record.circle"
        case .summarizeAgain: return "arrow.clockwise"
        case .notesFilledOut: return "note.text"
        case .draftFollowUp: return "envelope"
        }
    }

    /// The nearest existing icons we know of (not a trademark search).
    public var nearest: String {
        switch self {
        case .ask: return "SF Symbols questionmark.text.page; Lucide file-question"
        case .mark: return "SF Symbols text.line.first.and.arrowtriangle.forward; Lucide text-cursor-input"
        case .recordCall: return "SF Symbols arrow.left.arrow.right; Lucide arrow-left-right"
        case .recordInPerson: return "SF Symbols text.alignleft; Lucide align-left"
        case .recording: return "SF Symbols record.circle; Lucide circle-dot"
        case .summarizeAgain: return "SF Symbols return.left; Lucide corner-down-left"
        case .notesFilledOut: return "SF Symbols text.append; Lucide list-indent-increase"
        case .draftFollowUp: return "SF Symbols arrow.right.page.on.clipboard; Lucide file-output"
        }
    }

    /// The ink rectangle, half the stroke width included, in grid units.
    public var inkBounds: GlyphBounds {
        var pts: [(GlyphPoint, Double)] = []   // point and its ink radius
        let half = Self.stroke / 2
        for s in strokes {
            switch s {
            case let .line(a, b): pts += [(a, half), (b, half)]
            case let .polyline(ps): pts += ps.map { ($0, half) }
            case let .dot(c, r): pts.append((c, r))
            case let .arc(c, r, start, end):
                var a = start
                while a <= end {
                    let rad = a * .pi / 180
                    pts.append((GlyphPoint(c.x + r * cos(rad), c.y + r * sin(rad)), half))
                    a += 1
                }
            }
        }
        return GlyphBounds(minX: pts.map { $0.0.x - $0.1 }.min() ?? 0, minY: pts.map { $0.0.y - $0.1 }.min() ?? 0,
                           maxX: pts.map { $0.0.x + $0.1 }.max() ?? 0, maxY: pts.map { $0.0.y + $0.1 }.max() ?? 0)
    }
}
