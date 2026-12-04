import AppKit
import MatuCore
import MatuPlatform
import SwiftUI

/// The notepad editor: a plain text view with a gutter that shows, beside
/// each line, the time it was typed (`NotepadModel.gutter`).
///
/// A SwiftUI `TextEditor` cannot report where each paragraph is laid out, so
/// the gutter needs an `NSTextView` and a ruler that reads its layout.
struct NotepadTextView: NSViewRepresentable {
    let text: String
    let gutter: [GutterLine]
    let onEdit: (String) -> Void
    /// Width of the time gutter, in points.
    static let gutterWidth: CGFloat = 66

    func makeCoordinator() -> Coordinator { Coordinator(onEdit: onEdit) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.font = NSFont(name: Ros.fonts.regular ?? "", size: Theme.TypeSize.m.points)
            ?? .systemFont(ofSize: Theme.TypeSize.m.points)
        tv.textColor = .ros(.text)
        tv.insertionPointColor = .ros(.focusMark)
        tv.textContainerInset = NSSize(width: 0, height: Ros.space(.s2))
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = Ros.space(.s1)
        tv.defaultParagraphStyle = style
        tv.typingAttributes[.paragraphStyle] = style
        tv.string = text

        let ruler = GutterRuler(scrollView: scroll, textView: tv)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.ruler = ruler
        ruler.lines = gutter
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onEdit = onEdit
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text {
            let sel = tv.selectedRanges.map(\.rangeValue)
            tv.string = text
            // Never set an empty or out-of-range selection: AppKit throws.
            tv.selectedRanges = TextSelection.clamped(sel, toLength: (text as NSString).length)
                .map { NSValue(range: $0) }
        }
        context.coordinator.ruler?.lines = gutter
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var onEdit: (String) -> Void
        weak var ruler: GutterRuler?
        init(onEdit: @escaping (String) -> Void) { self.onEdit = onEdit }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            onEdit(tv.string)
            ruler?.needsDisplay = true
        }
    }
}

/// Draws each paragraph's time at the baseline of its first line. Marks get
/// the Mark glyph beside the time.
final class GutterRuler: NSRulerView {
    var lines: [GutterLine] = [] { didSet { if lines != oldValue { needsDisplay = true } } }
    private weak var textView: NSTextView?

    init(scrollView: NSScrollView, textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        ruleThickness = NotepadTextView.gutterWidth
        NotificationCenter.default.addObserver(self, selector: #selector(redraw),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView)
        scrollView.contentView.postsBoundsChangedNotifications = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func redraw() { needsDisplay = true }

    override var isFlipped: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = textView, let lm = tv.layoutManager else { return }
        // Fill only the rect asked for. The rule between gutter and text is
        // drawn by SwiftUI (`NotesEditor`): drawn here, it ran past the
        // scroll view in the offscreen renders.
        NSColor.ros(.panel).setFill()
        rect.intersection(bounds).fill()

        let string = tv.string as NSString
        var starts = [0]
        var i = 0
        while i < string.length {
            let r = string.range(of: "\n", range: NSRange(location: i, length: string.length - i))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            i = r.location + 1
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: Theme.TypeSize.xs.points, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.ros(.dim)]
        let origin = tv.textContainerOrigin
        for (n, start) in starts.enumerated() where n < lines.count {
            let g = lines[n]
            guard !g.label.isEmpty else { continue }
            let lineRect: NSRect
            if start >= string.length {
                lineRect = lm.extraLineFragmentRect
            } else {
                let glyph = lm.glyphIndexForCharacter(at: start)
                lineRect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }
            let inText = NSPoint(x: 0, y: lineRect.minY + origin.y)
            let y = convert(inText, from: tv).y
            let label = NSAttributedString(string: g.label, attributes: attrs)
            let size = label.size()
            let baseline = y + (lineRect.height - size.height) / 2
            label.draw(at: NSPoint(x: bounds.maxX - size.width - 8, y: baseline))
            if g.isMark {
                NSColor.ros(.muted).setFill()
                let glyphSize = 10.0
                let path = GlyphRenderer.path(.mark, size: glyphSize)
                guard let ctx = NSGraphicsContext.current?.cgContext else { continue }
                ctx.saveGState()
                ctx.translateBy(x: bounds.maxX - size.width - 8 - glyphSize - 3, y: baseline + (size.height - glyphSize) / 2)
                ctx.addPath(path)
                ctx.setFillColor(NSColor.ros(.muted).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
    }
}
