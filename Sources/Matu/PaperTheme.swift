import AppKit
import MatuCore
import MatuPlatform
import os
import SwiftUI

// The thin SwiftUI side of the app's theme. Every value comes from
// `MatuCore.Theme`, which the tests check against the vendored tokens;
// nothing here names a colour, size or duration of its own.

// MARK: - Colour

extension Color {
    /// A theme colour that follows the system's light or dark appearance.
    static func ros(_ role: ColorRole) -> Color {
        Color(nsColor: NSColor.ros(role))
    }
}

extension NSColor {
    /// A dynamic colour: the light or dark palette entry for `role`.
    static func ros(_ role: ColorRole) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: Theme.palette(dark ? .dark : .light)[role].rgb)
        }
    }

    convenience init(rgb: RGB) {
        self.init(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}

// MARK: - Type

/// Fonts and motion for the views.
@MainActor
enum Ros {
    /// The faces registered at launch; the system font until then.
    static var fonts = FontPlan.choice(registered: [])
    private static let log = Logger(subsystem: "Matu", category: "fonts")

    /// Registers the bundled fonts once, from the app bundle or, under
    /// `swift run`, from the source tree. Logs one warning per face that
    /// falls back to the system font.
    static func registerFonts() {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts")
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("Fonts"), source].compactMap { $0 }
        if let dir = FontPlan.directory(candidates: candidates, exists: { FileManager.default.fileExists(atPath: $0.path) }) {
            fonts = FontRegistrar.register(directory: dir)
        } else {
            fonts = FontPlan.choice(registered: [])
            log.warning("No fonts folder found; using the system font.")
        }
        for w in fonts.warnings { log.warning("\(w, privacy: .public)") }
    }

    /// Inter at a step of the app type scale, weight 400 or 600.
    static func font(_ size: Theme.TypeSize, semibold: Bool = false) -> Font {
        let name = semibold ? fonts.semibold : fonts.regular
        if let name { return .custom(name, fixedSize: size.points) }
        return .system(size: size.points, weight: semibold ? .semibold : .regular)
    }

    /// Inter at a size between the scale's steps, for the few places the
    /// design sets one (12.5 pt picker rows, 11 pt footer labels).
    static func font(points: Double, semibold: Bool = false) -> Font {
        let name = semibold ? fonts.semibold : fonts.regular
        if let name { return .custom(name, fixedSize: points) }
        return .system(size: points, weight: semibold ? .semibold : .regular)
    }

    /// IBM Plex Mono at a size between the scale's steps (11.5 pt shortcuts).
    static func mono(points: Double) -> Font {
        if let name = fonts.mono { return .custom(name, fixedSize: points) }
        return .system(size: points, design: .monospaced)
    }

    /// IBM Plex Mono, for code only.
    static func mono(_ size: Theme.TypeSize) -> Font {
        if let name = fonts.mono { return .custom(name, fixedSize: size.points) }
        return .system(size: size.points, design: .monospaced)
    }

    /// An ease-out animation at a motion speed, halved under Reduce Motion.
    static func animation(_ speed: Theme.Motion.Speed, reduceMotion: Bool) -> Animation {
        let e = Theme.Motion.ease
        return .timingCurve(e[0], e[1], e[2], e[3], duration: Theme.Motion.seconds(speed, reduceMotion: reduceMotion))
    }

    static func space(_ s: Theme.Space) -> CGFloat { CGFloat(s.points) }
}

extension View {
    /// Text in Inter at a scale step and colour role.
    func rosText(_ size: Theme.TypeSize, _ role: ColorRole = .text, semibold: Bool = false) -> some View {
        font(Ros.font(size, semibold: semibold)).foregroundStyle(Color.ros(role))
    }
}

/// A small-caps section label over a hairline rule.
struct SectionLabel: View {
    let text: String
    var role: ColorRole = .muted

    var body: some View {
        // The design's section heading: 11.5 pt semibold capitals, no rule.
        Text(text.uppercased())
            .font(Ros.font(points: 11.5, semibold: true))
            .tracking(Theme.tracking * 11.5)
            .foregroundStyle(Color.ros(role))
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Icons

/// A Matu glyph as a SwiftUI shape, filled in the current foreground style.
struct GlyphShape: Shape {
    let glyph: Glyph
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return Path(GlyphRenderer.path(glyph, size: side))
            .offsetBy(dx: rect.minX + (rect.width - side) / 2, dy: rect.minY + (rect.height - side) / 2)
    }
}

/// A glyph at one of the guide's icon sizes.
struct GlyphIcon: View {
    let glyph: Glyph
    var size: Double = Theme.Icon.text
    var body: some View {
        GlyphShape(glyph: glyph).frame(width: size, height: size).accessibilityHidden(true)
    }
}

extension NSImage {
    /// A glyph as a template image, for the menu-bar label.
    static func glyph(_ glyph: Glyph, size: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(GlyphRenderer.path(glyph, size: size))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The app's mark, ಮಾತು written as "ma", as an 18 pt vector template image for the
    /// menu bar. It is drawn from its outline at whatever scale the bar uses.
    static let logoGlyph: NSImage = {
        let size = LogoGlyph.menuBarSize
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.addPath(LogoGlyph.path(size: size))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Matu"
        return image
    }()
}

// MARK: - Work states

/// A work state in the guide's form: a pastel pill with icon and word, or
/// (pending, loading) the word and icon alone. Only `running` pulses.
struct StatePill: View {
    let state: WorkState

    var body: some View {
        switch state {
        case .pending:
            label("clock", .pendingMark, .pendingInk)
        case .loading(let word):
            HStack(spacing: Ros.space(.s1)) {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                Text(word).rosText(.s, .muted)
            }
        case .running:
            pill(fill: .focusWash) {
                HStack(spacing: Ros.space(.s1)) {
                    RecordingDot(size: 8)
                    Text(state.word).rosText(.s, .focusInk)
                }
            }
        case .done: pill(fill: .goodFill) { label("checkmark.circle", .text, .text) }
        case .error: pill(fill: .badFill) { label("xmark.circle", .text, .text) }
        case .offline: pill(fill: .badFill) { label("powerplug", .text, .text) }
        }
    }

    private func label(_ symbol: String, _ mark: ColorRole, _ ink: ColorRole) -> some View {
        HStack(spacing: Ros.space(.s1)) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Color.ros(mark))
            Text(state.word).rosText(.s, ink)
        }
    }

    private func pill<C: View>(fill: ColorRole, @ViewBuilder _ c: () -> C) -> some View {
        c().padding(.horizontal, Ros.space(.s2)).padding(.vertical, 2)
            .background(Color.ros(fill), in: Capsule())
    }
}

/// The recording indicator: the one element that pulses (motion token
/// `pulse`), and holds still under Reduce Motion.
struct RecordingDot: View {
    var size: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var dim = false

    var body: some View {
        Circle().fill(Color.ros(.badMark)).frame(width: size, height: size)
            .opacity(dim ? 0.45 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: Theme.Motion.pulse / 2).repeatForever(autoreverses: true)) { dim = true }
            }
            .accessibilityLabel("Recording")
    }
}

// MARK: - Buttons

/// The button room: 8 px top and bottom,
/// 16 px left and right, so a button with body text is about 36 px tall.
enum ButtonMetrics {
    static let height: CGFloat = 36
}

/// An icon and its word, 8 px apart (the guide's one icon gap), with the icon
/// in a fixed square so rows of buttons line up.
struct ButtonLabelStyle: LabelStyle {
    var icon: Double = Theme.Icon.button

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Ros.space(.s2)) {
            configuration.icon
                .font(.system(size: icon * 0.8))
                .frame(width: icon, height: icon)
            configuration.title
        }
    }
}

/// Lays its children out in rows that wrap, with one gap across and one down.
/// Used for the header pills and the page's action links.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// A quiet metadata pill in the status-tag form: 13 px text, 2 px by 8 px padding, fully rounded, on the band fill.
/// It is never coloured as a status.
struct MetaPill: View {
    let pill: HeaderPill

    var body: some View {
        Text(pill.text)
            .rosText(.s, .muted)
            .lineLimit(1)
            // The guide's tag padding: 2 px top and bottom (half the 4 px step), 8 px across.
            .padding(.vertical, Ros.space(.s1) / 2).padding(.horizontal, Ros.space(.s2))
            .background(Color.ros(.band), in: Capsule())
            .help(pill.help ?? pill.text)
    }
}

/// A side-note callout: a fill with no border,
/// the lead-in in weight 600 then the text in 400, radius m, 12 px padding.
struct Callout<Accessory: View>: View {
    let leadIn: String
    let text: String
    /// The fill: `.band` on the page; `.raised` on the panel, where band would not show.
    var fill: ColorRole = .band
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: Ros.space(.s2)) {
            Text("\(Text(leadIn).font(Ros.font(.s, semibold: true))) \(Text(text).font(Ros.font(.s)))")
                .foregroundStyle(Color.ros(.text))
                .fixedSize(horizontal: false, vertical: true)
            accessory()
        }
        .padding(Ros.space(.s3))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.ros(fill), in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
    }
}

/// The one filled, primary button of a view.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .font(Ros.font(.m, semibold: true))
                .labelStyle(ButtonLabelStyle())
                .foregroundStyle(Color.ros(enabled ? .onPrimary : .disabled))
                .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s2))
                .frame(minHeight: ButtonMetrics.height)
                .background(Color.ros(enabled ? (hover || configuration.isPressed ? .primaryHover : .primary) : .band),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .onHover { hover = $0 }
        }
    }
}

/// A filled secondary button (sepia), for actions such as Import.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .font(Ros.font(.m, semibold: true))
                .labelStyle(ButtonLabelStyle())
                .foregroundStyle(Color.ros(enabled ? .onSecondary : .disabled))
                .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s2))
                .frame(minHeight: ButtonMetrics.height)
                .background(Color.ros(enabled ? (hover || configuration.isPressed ? .secondaryHover : .secondary) : .band),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .onHover { hover = $0 }
        }
    }
}

/// An outlined button: the text colour on the panel, a muted border that reaches 3:1.
struct OutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .font(Ros.font(.m, semibold: true))
                .labelStyle(ButtonLabelStyle())
                .foregroundStyle(Color.ros(enabled ? .text : .disabled))
                .padding(.horizontal, Ros.space(.s4)).padding(.vertical, Ros.space(.s2))
                .frame(minHeight: ButtonMetrics.height)
                .background(Color.ros(hover || configuration.isPressed ? .band : .raised),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small)
                    .stroke(Color.ros(.muted), lineWidth: Theme.Stroke.hairline))
                .onHover { hover = $0 }
        }
    }
}

/// A quiet text action: muted word, an icon beside it, text colour on hover.
struct QuietButtonStyle: ButtonStyle {
    /// The word's colour at rest: `.muted` for chrome, `.accent` for the page's action links.
    var ink: ColorRole = .muted
    var size: Theme.TypeSize = .s

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, ink: ink, size: size) }

    private struct Styled: View {
        let configuration: Configuration
        let ink: ColorRole
        let size: Theme.TypeSize
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .font(Ros.font(size))
                .labelStyle(ButtonLabelStyle(icon: Theme.Icon.text))
                .foregroundStyle(Color.ros(!enabled ? .disabled : hover && ink == .muted ? .text : ink))
                .underline(hover && ink == .accent)
                .padding(.vertical, Ros.space(.s1))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// A timestamp link in the teal accent; clicking jumps to the transcript and plays.
struct MarginTime: View {
    let time: Double?
    let action: (Double) -> Void

    var body: some View {
        if let t = time {
            // Dim mono figures, as the design draws them; the accent shows on hover.
            Button(SummaryPage.marginLabel(t)) { action(t) }
                .buttonStyle(.plain)
                .font(Ros.mono(points: 12))
                .foregroundStyle(Color.ros(hover ? .accent : .dim))
                .underline(hover)
                .onHover { hover = $0 }
                .help("Open the transcript here and play")
        } else {
            Text(" ").font(Ros.mono(points: 12))
        }
    }

    @ViewState private var hover = false
}

/// The design's small secondary button (`.btn.s.sm`): 12.5 pt, 24 high,
/// radius 4, on the secondary colour.
struct SmallSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .font(Ros.font(points: 12.5, semibold: true))
                .foregroundStyle(Color.ros(enabled ? .onSecondary : .disabled))
                .padding(.horizontal, 10).frame(minHeight: 24)
                .background(Color.ros(enabled ? (hover || configuration.isPressed ? .secondaryHover : .secondary) : .band),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                .onHover { hover = $0 }
        }
    }
}

/// The design's titlebar button (`.tbtn`): borderless, 13 pt, muted, at
/// least 28 by 28, with the panel colour and a line border on hover.
struct TitlebarButtonStyle: ButtonStyle {
    /// Drawn as hovered while its panel is open.
    var on = false

    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration, on: on) }

    private struct Styled: View {
        let configuration: Configuration
        let on: Bool
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            let lit = hover || on || configuration.isPressed
            configuration.label
                .font(Ros.font(.s))
                .foregroundStyle(Color.ros(enabled ? (lit ? .text : .muted) : .disabled))
                .padding(.horizontal, 9).padding(.vertical, 3)
                .frame(minWidth: 28, minHeight: 28)
                .background(lit ? Color.ros(.panel) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(lit ? Color.ros(.line) : .clear, lineWidth: 1))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The design's segmented control (`.pseg`): a panel track with a line
/// border, radius 7, and the chosen segment raised, semibold, with an edge
/// shadow under it.
struct PillSegments<T: Hashable>: View {
    @Binding var selection: T
    let options: [T]
    let label: (T) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { o in
                let on = o == selection
                Button { selection = o } label: {
                    Text(label(o))
                        .font(Ros.font(points: 12.5, semibold: on))
                        .foregroundStyle(Color.ros(on ? .text : .muted))
                        .padding(.horizontal, 16).padding(.vertical, 2)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5).fill(Color.ros(.raised))
                                    .shadow(color: Color.ros(.edge), radius: 0, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.ros(.panel), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.ros(.line), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }
}

/// The design's icon button: a 28-point square, muted, with the panel
/// colour under it on hover.
struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(Color.ros(enabled ? (hover ? .text : .muted) : .disabled))
                .frame(minWidth: 28, minHeight: 28)
                .background(hover ? Color.ros(.panel) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// The design's checkbox: a 15-point box with a 1.5-point muted edge, filled
/// in the primary colour with a tick when on.
struct BoxToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3)
        Button { configuration.isOn.toggle() } label: {
            ZStack {
                if configuration.isOn {
                    shape.fill(Color.ros(.primary))
                    LineIconView(icon: .check, size: 11).foregroundStyle(Color.ros(.onPrimary))
                } else {
                    shape.strokeBorder(Color.ros(.muted), lineWidth: 1.5)
                }
            }
            .frame(width: 15, height: 15)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "Done" : "Open")
    }
}
