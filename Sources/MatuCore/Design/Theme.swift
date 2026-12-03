import Foundation

/// An sRGB colour with 8-bit channels, parsed from a `#RRGGBB` hex.
public struct RGB: Hashable, Sendable {
    /// Red channel, 0…1.
    public var red: Double
    /// Green channel, 0…1.
    public var green: Double
    /// Blue channel, 0…1.
    public var blue: Double

    /// - Parameter hex: Exactly `#` followed by six hex digits.
    /// - Returns: `nil` for anything else.
    public init?(hex: String) {
        guard hex.count == 7, hex.first == "#",
              let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        red = Double((v >> 16) & 0xFF) / 255
        green = Double((v >> 8) & 0xFF) / 255
        blue = Double(v & 0xFF) / 255
    }

    /// WCAG 2.x relative luminance, 0 for black to 1 for white.
    public var relativeLuminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }
}

/// WCAG contrast.
public enum Contrast {
    /// The WCAG contrast ratio of two colours, 1 to 21, order-independent.
    /// - Parameters:
    ///   - a: One colour.
    ///   - b: The other.
    /// - Returns: `(L1 + 0.05) / (L2 + 0.05)` with L1 the lighter luminance.
    public static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (a.relativeLuminance, b.relativeLuminance)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// Every colour Matu paints with, each named by the design token it
/// comes from. No colour in the app exists outside this list.
public enum ColorRole: String, CaseIterable, Sendable {
    // Surfaces
    case page, panel, raised, band
    // Rules
    case line, edge
    // Text
    case text, muted, dim, disabled, accent
    // Buttons
    case primary, primaryHover, onPrimary, secondary, secondaryHover, onSecondary
    // Focus and selection
    case focusFill, focusMark, focusInk, focusWash
    // Status
    case goodMark, goodInk, goodFill
    case badMark, badInk, badFill
    case pendingMark, pendingInk, pendingFill
    case needsMark, needsInk, needsFill
    // Other
    case highlight, contextMark

    /// The token path in the vendored token files.
    public var token: String {
        switch self {
        case .page: return "app.color.bg"
        case .panel: return "app.color.panel"
        case .raised: return "app.color.raised"
        case .band: return "color.surface.band"
        case .line: return "app.color.line"
        case .edge: return "app.color.edge"
        case .text: return "app.color.text"
        case .muted: return "app.color.muted"
        case .dim: return "app.color.dim"
        case .disabled: return "color.text.disabled"
        case .accent: return "app.color.accent"
        case .primary: return "app.color.primary"
        case .primaryHover: return "app.color.primary-hover"
        case .onPrimary: return "app.color.on-primary"
        case .secondary: return "app.color.secondary"
        case .secondaryHover: return "app.color.secondary-hover"
        case .onSecondary: return "app.color.on-secondary"
        case .focusFill: return "color.role.focus.fill"
        case .focusMark: return "color.role.focus.mark"
        case .focusInk: return "color.role.focus.ink"
        case .focusWash: return "color.role.focus.wash"
        case .goodMark: return "color.status.good.mark"
        case .goodInk: return "color.status.good.ink"
        case .goodFill: return "color.status.good.fill"
        case .badMark: return "color.status.bad.mark"
        case .badInk: return "color.status.bad.ink"
        case .badFill: return "color.status.bad.fill"
        case .pendingMark: return "color.status.pending.mark"
        case .pendingInk: return "color.status.pending.ink"
        case .pendingFill: return "color.status.pending.fill"
        case .needsMark: return "color.status.needs-you.mark"
        case .needsInk: return "color.status.needs-you.ink"
        case .needsFill: return "color.status.needs-you.fill"
        case .highlight: return "color.highlight"
        case .contextMark: return "color.role.context.mark"
        }
    }
}

/// One resolved colour and the token it came from.
public struct ThemeColor: Hashable, Sendable {
    /// The token path the colour came from.
    public var token: String
    /// The colour as `#RRGGBB`.
    public var hex: String
    /// The parsed colour. Every hex in `Theme` is checked by the tests.
    public var rgb: RGB { RGB(hex: hex) ?? RGB(hex: "#000000")! }
}

/// The colours of one appearance, looked up by role.
public struct Palette: Sendable {
    /// Light or dark.
    public let appearance: Appearance
    let hexes: [ColorRole: String]

    /// - Parameter role: The colour's role.
    /// - Returns: The colour with its token path.
    public subscript(role: ColorRole) -> ThemeColor {
        ThemeColor(token: role.token, hex: hexes[role] ?? "#000000")
    }
}

/// The theme as Matu uses it: colours for light and dark,
/// the app type scale, spacing, radii, strokes, icon sizes and motion.
///
/// Values are copied by hand from the vendored token files in
/// `Resources/design-tokens/` (guide version `guideVersion`); the
/// "Theme: tokens" tests resolve every one from those files and fail on any
/// difference. After the token files change, fix what the tests name.
public enum Theme {
    /// The guide version the values were copied from.
    public static let guideVersion = "0.1.0"

    /// The colours of an appearance.
    /// - Parameter appearance: Light (cream paper, sepia ink) or dark (darkroom sepia).
    /// - Returns: Every role's colour.
    public static func palette(_ appearance: Appearance) -> Palette {
        Palette(appearance: appearance, hexes: appearance == .light ? light : dark)
    }

    static let light: [ColorRole: String] = [
        .page: "#F4ECD8", .panel: "#EDE2CD", .raised: "#FAF4EB", .band: "#ECDFCB",
        .line: "#E4D7C3", .edge: "#DDCBAD",
        .text: "#332A19", .muted: "#60533E", .dim: "#6D604B", .disabled: "#96876F", .accent: "#0F766E",
        .primary: "#035E63", .primaryHover: "#024649", .onPrimary: "#F4ECD8",
        .secondary: "#CEBB9A", .secondaryHover: "#B7A27A", .onSecondary: "#332A19",
        .focusFill: "#B0E0E3", .focusMark: "#035E63", .focusInk: "#035E63", .focusWash: "#C8EBEC",
        .goodMark: "#487D54", .goodInk: "#305F3B", .goodFill: "#BEE0C4",
        .badMark: "#A6552D", .badInk: "#823B15", .badFill: "#FFC8AF",
        .pendingMark: "#926422", .pendingInk: "#714905", .pendingFill: "#F0D0AA",
        .needsMark: "#8E6719", .needsInk: "#6C4C02", .needsFill: "#F0D19E",
        .highlight: "#F4E0BF", .contextMark: "#96876F",
    ]

    static let dark: [ColorRole: String] = [
        .page: "#17120B", .panel: "#211B16", .raised: "#2B2218", .band: "#2B2218",
        .line: "#2F271E", .edge: "#3A3026",
        .text: "#EFE6D8", .muted: "#C9B9A3", .dim: "#978A78", .disabled: "#8A7B66", .accent: "#83CDD0",
        .primary: "#83CDD0", .primaryHover: "#B0E0E3", .onPrimary: "#17120B",
        .secondary: "#4A3B1D", .secondaryHover: "#634F2A", .onSecondary: "#EFE6D8",
        .focusFill: "#024649", .focusMark: "#139CA1", .focusInk: "#B0E0E3", .focusWash: "#013032",
        .goodMark: "#63986E", .goodInk: "#BEE0C4", .goodFill: "#1F4729",
        .badMark: "#C47048", .badInk: "#FFC8AF", .badFill: "#642907",
        .pendingMark: "#AE7F3F", .pendingInk: "#F0D0AA", .pendingFill: "#563500",
        .needsMark: "#AD812B", .needsInk: "#F0D19E", .needsFill: "#513801",
        .highlight: "#513801", .contextMark: "#8A7B66",
    ]

    /// The app type scale (token `type.app.*`), in points.
    public enum TypeSize: String, CaseIterable, Sendable {
        /// Timestamps, counts, chip text; the floor.
        case xs
        /// Pills, captions, secondary labels.
        case s
        /// Body text and rows.
        case m
        /// Pane titles.
        case l
        /// Page titles and key numbers.
        case xl

        /// The size in points.
        public var points: Double {
            switch self {
            case .xs: return 12
            case .s: return 13
            case .m: return 14
            case .l: return 16
            case .xl: return 20
            }
        }
    }

    /// Letter spacing of small capitals, in em (token `font.tracking.caps`).
    public static let tracking: Double = 0.08
    /// Line height of long-form reading text, as a multiple of the size.
    public static let readingLineHeight: Double = 1.6
    /// Reading width of the summary page, in points (about 66 characters at 14 pt).
    public static let pageWidth: Double = 600

    /// Screen spacing steps, in points: multiples of the base (token `space.screen`).
    public enum Space: String, CaseIterable, Sendable {
        /// The screen spacing base.
        public static let base: Double = 4

        case s1 = "1", s2 = "2", s3 = "3", s4 = "4", s5 = "5", s6 = "6", s7 = "7"

        /// The step in points.
        public var points: Double {
            switch self {
            case .s1: return 4
            case .s2: return 8
            case .s3: return 12
            case .s4: return 16
            case .s5: return 24
            case .s6: return 32
            case .s7: return 48
            }
        }
    }

    /// Corner radii (token `radius.*`), in points. Inputs, panels and menus are square.
    public enum Radius {
        /// Buttons.
        public static let small: Double = 4
        /// Cards and callouts.
        public static let medium: Double = 8
    }

    /// Line weights (token `stroke.*`), in points.
    public enum Stroke {
        /// Dividers. The token `stroke.hairline` is 0.75 pt for print; the
        /// guide sets it to 1 px on screen.
        public static let hairline: Double = 1
        /// The regular line weight.
        public static let regular: Double = 1.5
    }

    /// Icon grid and sizes (token `icon.*`), in points.
    public enum Icon {
        /// Stroke width on the 24-point grid.
        public static let stroke: Double = 1.5
        /// Beside text.
        public static let text: Double = 16
        /// In a button.
        public static let button: Double = 20
        /// In a header.
        public static let header: Double = 24
    }

    /// Durations and easing (token `motion.*`).
    public enum Motion {
        /// The three durations, shortest first.
        public enum Speed: CaseIterable, Sendable {
            case fast, medium, slow
            /// The duration in milliseconds, before Reduce Motion.
            public var milliseconds: Double {
                switch self {
                case .fast: return 120
                case .medium: return 200
                case .slow: return 320
                }
            }
        }

        /// Reduce Motion multiplies every duration by this.
        public static let reducedFactor: Double = 0.5
        /// Ease-out as cubic Bézier control points.
        public static let ease: [Double] = [0, 0, 0.58, 1]
        /// The one pulse the app has (the recording indicator), in seconds.
        public static let pulse: Double = 1.8

        /// - Parameters:
        ///   - speed: Which duration.
        ///   - reduceMotion: The system Reduce Motion setting.
        /// - Returns: The duration in seconds, halved under Reduce Motion.
        public static func seconds(_ speed: Speed, reduceMotion: Bool) -> Double {
            speed.milliseconds / 1000 * (reduceMotion ? reducedFactor : 1)
        }
    }
}

/// Which colour pairs the app actually puts text or marks on. The contrast
/// tests check each in both themes; a view that paints a new pair adds it here.
public enum ThemeUsage {
    /// A foreground role painted on a background role.
    public struct Pair: Sendable {
        /// The text or mark colour.
        public var foreground: ColorRole
        /// The colour beneath it.
        public var background: ColorRole
        /// Where the app uses it.
        public var use: String
    }

    static func p(_ f: ColorRole, _ b: ColorRole, _ use: String) -> Pair {
        Pair(foreground: f, background: b, use: use)
    }

    /// Text on a background: 4.5:1 or more.
    public static let textPairs: [Pair] = [
        p(.text, .page, "page title, summary body, transcript text"),
        p(.muted, .page, "metadata line, section labels"),
        p(.dim, .page, "margin timestamps, captions"),
        p(.accent, .page, "links, timestamp links and the action links on the page"),
        p(.text, .panel, "sidebar row titles, menu-bar dropdown"),
        p(.muted, .panel, "sidebar row subtitles, group headers"),
        p(.dim, .panel, "dropdown captions and help text"),
        p(.text, .raised, "Ask inspector answers, notepad text, inputs, the recorder's calendar callout, the chosen sidebar filter"),
        p(.muted, .raised, "inspector labels, placeholders"),
        p(.dim, .raised, "notepad gutter times, inspector caption"),
        p(.accent, .raised, "inspector citation links"),
        p(.text, .band, "hover rows, callouts on the page"),
        p(.muted, .band, "hover row subtitles, header metadata pills, unchosen sidebar filters"),
        p(.text, .focusFill, "selected sidebar row and selected segment"),
        p(.muted, .focusFill, "selected sidebar row subtitle"),
        p(.focusInk, .focusFill, "selected segment word"),
        p(.text, .highlight, "the transcript line being played"),
        p(.muted, .highlight, "speaker label on the line being played"),
        p(.focusInk, .highlight, "the \"Me\" speaker label on the line being played"),
        p(.onPrimary, .primary, "the one primary button"),
        p(.onPrimary, .primaryHover, "primary button on hover"),
        p(.onSecondary, .secondary, "secondary buttons"),
        p(.onSecondary, .secondaryHover, "secondary buttons on hover"),
        p(.goodInk, .goodFill, "done pill"),
        p(.text, .goodFill, "done pill word (the guide sets text.primary on the fill)"),
        p(.text, .badFill, "error and offline pill words"),
        p(.badInk, .badFill, "error and offline pills"),
        p(.needsInk, .needsFill, "needs-you pill"),
        p(.focusInk, .focusWash, "recording pill"),
        p(.badInk, .page, "inline error sentence on the page"),
        p(.focusInk, .page, "the \"Me\" speaker label in the transcript"),
        p(.badInk, .panel, "failed sidebar row, dropdown error"),
        p(.badInk, .raised, "notes-save error"),
        p(.pendingInk, .page, "pending step word"),
        p(.pendingInk, .panel, "pending step word in the dropdown"),
        p(.goodInk, .panel, "done step word in the dropdown"),
        p(.goodInk, .page, "\"allowed\" permission word in Settings"),
    ]

    /// Marks that identify a control or state on a background: 3:1 or more.
    public static let controlPairs: [Pair] = [
        p(.focusMark, .page, "focus ring"),
        p(.focusMark, .panel, "focus ring in the sidebar"),
        p(.focusMark, .raised, "focus ring in inputs"),
        p(.primary, .page, "primary button fill"),
        p(.primary, .panel, "primary button fill in the dropdown"),
        p(.badMark, .page, "error icon, recording dot"),
        p(.badMark, .panel, "error icon in the sidebar and dropdown"),
        p(.goodMark, .panel, "done icon"),
        p(.goodMark, .page, "\"allowed\" permission icon in Settings"),
        p(.pendingMark, .panel, "pending icon"),
        p(.muted, .page, "checkbox outline, icons beside words"),
        p(.muted, .panel, "icons in the sidebar and dropdown"),
        p(.muted, .band, "meter fill on its track"),
        p(.focusMark, .band, "playback position on its track"),
        p(.muted, .raised, "outline button border"),
        p(.badMark, .raised, "error icon in a message"),
    ]
}
