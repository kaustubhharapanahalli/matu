import Foundation

/// The design's line icons: 24-unit outlines stroked at 1.6 units with round
/// caps and joins, drawn at 15 points.
///
/// Why they are not SF Symbols: the approved design draws every control with
/// this one hand-made set, and SF Symbols are heavier and differently shaped,
/// so the app never looked like the design. The SVG source of each icon is
/// kept as written in the design, so the two can be compared line by line.
/// Matu's own glyphs (``Glyph``) remain for the things only Matu does.
public enum LineIcon: String, CaseIterable, Sendable {
    case pencil, dots, side, ask, people, play, check, chev, mic, call, imp, cal, x, lib, gear
    case power, wave, doc, lock, inbox, sum, book, ext

    /// The size the design draws icons at, in points.
    public static let size: Double = 15
    /// The stroke width on the 24-unit grid.
    public static let stroke: Double = 1.6

    /// The icon's SVG elements, as in the design.
    public var svg: String {
        switch self {
        case .pencil: return #"<path d="M4 20l4-1 11-11-3-3L5 16z"/>"#
        case .dots: return #"<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>"#
        case .side: return #"<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>"#
        case .ask: return #"<path d="M4 5h16v11H9l-5 4z"/>"#
        case .people:
            return #"<circle cx="9" cy="8" r="3"/><path d="M3 20c0-3 3-5 6-5s6 2 6 5"/>"#
                + #"<circle cx="17" cy="9" r="2.5"/><path d="M16 15c3 0 5 2 5 4"/>"#
        case .play: return #"<path d="M8 5l11 7-11 7z" fill="currentColor"/>"#
        case .check: return #"<path d="M5 12l5 5 9-10"/>"#
        case .chev: return #"<path d="M7 10l5 5 5-5"/>"#
        case .mic: return #"<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0014 0M12 18v3"/>"#
        case .call: return #"<path d="M5 4h4l2 5-3 2a11 11 0 005 5l2-3 5 2v4a2 2 0 01-2 2A17 17 0 013 6a2 2 0 012-2z"/>"#
        case .imp: return #"<path d="M12 3v12M7 10l5 5 5-5M4 21h16"/>"#
        case .cal: return #"<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>"#
        case .x: return #"<path d="M6 6l12 12M18 6L6 18"/>"#
        case .lib: return #"<path d="M4 4h4v16H4zM10 4h4v16h-4zM16 5l3 15"/>"#
        case .gear: return #"<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2"/>"#
        case .power: return #"<path d="M12 3v9M6 7a8 8 0 1012 0"/>"#
        case .wave: return #"<path d="M3 12h2M7 8v8M11 5v14M15 9v6M19 11v2"/>"#
        case .doc: return #"<path d="M6 3h9l4 4v14H6z"/><path d="M14 3v5h5"/>"#
        case .lock: return #"<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 018 0v3"/>"#
        case .inbox: return #"<path d="M3 13l3-8h12l3 8v6H3z"/><path d="M3 13h5l1 3h6l1-3h5"/>"#
        case .sum: return #"<path d="M5 6h14M5 12h10M5 18h7"/>"#
        case .book: return #"<path d="M5 4h11a3 3 0 013 3v13H8a3 3 0 01-3-3z"/><path d="M5 17a3 3 0 013-3h11"/>"#
        case .ext: return #"<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>"#
        }
    }

    /// The icon as drawable shapes.
    /// - Throws: ``LineIconShape/ParseError`` if the SVG cannot be read.
    public func shapes() throws -> [LineIconShape] { try LineIconShape.parse(svg) }
}

/// One outline of a line icon, in 24-unit grid coordinates.
public struct LineIconShape: Hashable, Sendable {
    /// A drawing step. Arcs are turned into cubic curves when read.
    public enum Op: Hashable, Sendable {
        case move(GlyphPoint)
        case line(GlyphPoint)
        case cubic(GlyphPoint, GlyphPoint, GlyphPoint)
        case close
    }

    /// Why an icon could not be read.
    public enum ParseError: Error, Equatable {
        /// A path command the reader does not support.
        case unsupportedCommand(Character)
        /// A command ran out of numbers.
        case missingNumber
        /// An element other than `path`, `circle` or `rect`.
        case unsupportedElement(String)
    }

    /// The steps, in order.
    public var ops: [Op]
    /// Whether the shape is filled rather than stroked.
    public var filled: Bool

    /// Creates a shape.
    public init(ops: [Op], filled: Bool = false) {
        self.ops = ops
        self.filled = filled
    }

    /// The box through every point the steps name, including curve control
    /// points (a slight over-estimate for curves), or `nil` if there are none.
    public static func bounds(_ shapes: [LineIconShape]) -> GlyphBounds? {
        var pts: [GlyphPoint] = []
        for s in shapes {
            for op in s.ops {
                switch op {
                case let .move(p), let .line(p): pts.append(p)
                case let .cubic(a, b, c): pts += [a, b, c]
                case .close: break
                }
            }
        }
        guard let f = pts.first else { return nil }
        return pts.reduce(GlyphBounds(minX: f.x, minY: f.y, maxX: f.x, maxY: f.y)) { b, p in
            GlyphBounds(minX: min(b.minX, p.x), minY: min(b.minY, p.y), maxX: max(b.maxX, p.x), maxY: max(b.maxY, p.y))
        }
    }

    /// Reads `path`, `circle` and `rect` elements.
    /// - Throws: ``ParseError`` for anything else.
    public static func parse(_ svg: String) throws -> [LineIconShape] {
        var out: [LineIconShape] = []
        var rest = Substring(svg)
        while let open = rest.firstIndex(of: "<") {
            guard let close = rest[open...].firstIndex(of: ">") else { break }
            let tag = String(rest[rest.index(after: open)..<close])
            rest = rest[rest.index(after: close)...]
            let name = String(tag.prefix { $0.isLetter })
            let attrs = attributes(tag)
            let filled = attrs["fill"].map { $0 != "none" } ?? false
            func num(_ k: String) throws -> Double {
                guard let v = attrs[k].flatMap(Double.init) else { throw ParseError.missingNumber }
                return v
            }
            switch name {
            case "path":
                var s = try parsePath(attrs["d"] ?? "")
                s.filled = filled
                out.append(s)
            case "circle":
                out.append(LineIconShape(ops: ellipse(cx: try num("cx"), cy: try num("cy"), r: try num("r")), filled: filled))
            case "rect":
                out.append(LineIconShape(ops: roundedRect(x: try num("x"), y: try num("y"), w: try num("width"),
                                                          h: try num("height"), r: (try? num("rx")) ?? 0), filled: filled))
            default:
                throw ParseError.unsupportedElement(name)
            }
        }
        return out
    }

    /// Reads SVG path data with the commands M, L, H, V, C, S, A and Z, in
    /// either case. Numbers may be packed as SVG allows: `1012` after an arc's
    /// radii and rotation is the flags 1 and 0 and then 12.
    /// - Throws: ``ParseError`` for other commands or missing numbers.
    public static func parsePath(_ d: String) throws -> LineIconShape {
        var ops: [Op] = []
        var sc = Scanner(Array(d))
        var cur = GlyphPoint(0, 0), start = cur
        var lastControl: GlyphPoint?
        var cmd: Character?
        while true {
            sc.skipSeparators()
            guard let c = sc.peek else { break }
            if c.isLetter { cmd = c; sc.i += 1 } else if cmd == nil { throw ParseError.missingNumber }
            guard let k = cmd else { break }
            let rel = k.isLowercase
            func pt() throws -> GlyphPoint {
                let x = try sc.number(), y = try sc.number()
                return rel ? GlyphPoint(cur.x + x, cur.y + y) : GlyphPoint(x, y)
            }
            var control: GlyphPoint?
            switch k.uppercased().first! {
            case "M":
                cur = try pt(); start = cur; ops.append(.move(cur))
                cmd = rel ? "l" : "L"
            case "L": cur = try pt(); ops.append(.line(cur))
            case "H": let x = try sc.number(); cur = GlyphPoint(rel ? cur.x + x : x, cur.y); ops.append(.line(cur))
            case "V": let y = try sc.number(); cur = GlyphPoint(cur.x, rel ? cur.y + y : y); ops.append(.line(cur))
            case "C":
                let a = try pt(), b = try pt(), e = try pt()
                ops.append(.cubic(a, b, e)); cur = e; control = b
            case "S":
                let a = lastControl.map { GlyphPoint(2 * cur.x - $0.x, 2 * cur.y - $0.y) } ?? cur
                let b = try pt(), e = try pt()
                ops.append(.cubic(a, b, e)); cur = e; control = b
            case "A":
                let rx = try sc.number(), ry = try sc.number(), rot = try sc.number()
                let large = try sc.flag(), sweep = try sc.flag()
                let e = try pt()
                ops += arc(from: cur, to: e, rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep)
                cur = e
            case "Z":
                ops.append(.close); cur = start; cmd = nil
            default:
                throw ParseError.unsupportedCommand(k)
            }
            lastControl = control
        }
        return LineIconShape(ops: ops)
    }

    // MARK: - Helpers

    private static func attributes(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        let parts = tag.split(separator: "\"", omittingEmptySubsequences: false)
        var i = 0
        while i + 1 < parts.count {
            let key = parts[i].split(whereSeparator: { $0 == " " || $0 == "=" }).last.map(String.init) ?? ""
            out[key] = String(parts[i + 1])
            i += 2
        }
        return out
    }

    /// Four quarter-circle curves; kappa is the usual 4(√2 − 1)/3.
    private static func ellipse(cx: Double, cy: Double, r: Double) -> [Op] {
        let k = 0.5522847498 * r
        return [
            .move(.init(cx + r, cy)),
            .cubic(.init(cx + r, cy + k), .init(cx + k, cy + r), .init(cx, cy + r)),
            .cubic(.init(cx - k, cy + r), .init(cx - r, cy + k), .init(cx - r, cy)),
            .cubic(.init(cx - r, cy - k), .init(cx - k, cy - r), .init(cx, cy - r)),
            .cubic(.init(cx + k, cy - r), .init(cx + r, cy - k), .init(cx + r, cy)),
            .close,
        ]
    }

    private static func roundedRect(x: Double, y: Double, w: Double, h: Double, r rIn: Double) -> [Op] {
        let r = min(rIn, w / 2, h / 2), k = 0.5522847498 * r
        guard r > 0 else {
            return [.move(.init(x, y)), .line(.init(x + w, y)), .line(.init(x + w, y + h)), .line(.init(x, y + h)), .close]
        }
        return [
            .move(.init(x + r, y)), .line(.init(x + w - r, y)),
            .cubic(.init(x + w - r + k, y), .init(x + w, y + r - k), .init(x + w, y + r)),
            .line(.init(x + w, y + h - r)),
            .cubic(.init(x + w, y + h - r + k), .init(x + w - r + k, y + h), .init(x + w - r, y + h)),
            .line(.init(x + r, y + h)),
            .cubic(.init(x + r - k, y + h), .init(x, y + h - r + k), .init(x, y + h - r)),
            .line(.init(x, y + r)),
            .cubic(.init(x, y + r - k), .init(x + r - k, y), .init(x + r, y)),
            .close,
        ]
    }

    /// An SVG elliptical arc as cubic curves of at most 90° each, using the
    /// endpoint-to-centre conversion in the SVG specification (appendix F.6.5).
    private static func arc(from p0: GlyphPoint, to p1: GlyphPoint, rx rxIn: Double, ry ryIn: Double,
                            rotation: Double, large: Bool, sweep: Bool) -> [Op] {
        var rx = abs(rxIn), ry = abs(ryIn)
        guard rx > 0, ry > 0, p0 != p1 else { return [.line(p1)] }
        let phi = rotation * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = (max(0, num) / den).squareRoot()
        if large == sweep { co = -co }
        let cx1 = co * rx * y1 / ry, cy1 = -co * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (p0.x + p1.x) / 2
        let cy = sp * cx1 + cp * cy1 + (p0.y + p1.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let t1 = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var dt = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, dt > 0 { dt -= 2 * .pi } else if sweep, dt < 0 { dt += 2 * .pi }
        let n = max(1, Int((abs(dt) / (.pi / 2)).rounded(.up)))
        let step = dt / Double(n)
        let alpha = 4.0 / 3.0 * tan(step / 4)
        func point(_ t: Double) -> GlyphPoint {
            let x = rx * cos(t), y = ry * sin(t)
            return GlyphPoint(cp * x - sp * y + cx, sp * x + cp * y + cy)
        }
        func deriv(_ t: Double) -> GlyphPoint {
            let x = -rx * sin(t), y = ry * cos(t)
            return GlyphPoint(cp * x - sp * y, sp * x + cp * y)
        }
        var ops: [Op] = []
        var t = t1
        for i in 0..<n {
            let a = point(t), da = deriv(t), tn = t + step
            let b = i == n - 1 ? p1 : point(tn), db = deriv(tn)
            ops.append(.cubic(GlyphPoint(a.x + alpha * da.x, a.y + alpha * da.y),
                              GlyphPoint(b.x - alpha * db.x, b.y - alpha * db.y), b))
            t = tn
        }
        return ops
    }

    /// Reads numbers from SVG path data.
    private struct Scanner {
        let s: [Character]
        var i = 0
        init(_ s: [Character]) { self.s = s }
        var peek: Character? { i < s.count ? s[i] : nil }

        mutating func skipSeparators() {
            while let c = peek, c == " " || c == "," || c == "\n" || c == "\t" { i += 1 }
        }

        mutating func flag() throws -> Bool {
            skipSeparators()
            guard let c = peek, c == "0" || c == "1" else { throw ParseError.missingNumber }
            i += 1
            return c == "1"
        }

        mutating func number() throws -> Double {
            skipSeparators()
            var t = ""
            if let c = peek, c == "-" || c == "+" { t.append(c); i += 1 }
            var dot = false
            while let c = peek, c.isNumber || (c == "." && !dot) {
                if c == "." { dot = true }
                t.append(c); i += 1
            }
            guard let v = Double(t) else { throw ParseError.missingNumber }
            return v
        }
    }
}
