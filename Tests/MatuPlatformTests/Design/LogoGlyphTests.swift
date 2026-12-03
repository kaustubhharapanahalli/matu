import CoreGraphics
import Foundation
import Testing
@testable import MatuCore
@testable import MatuPlatform

@Suite("Logo glyph: the menu-bar ಮಾತು")
struct LogoGlyphTests {
    private func ink(_ x: Double, _ y: Double, size: Double = 18) -> Bool {
        LogoGlyph.path(size: size).contains(LogoGlyph.point(x, y, size: size))
    }

    @Test("Functional: the glyph draws inside its 18 pt frame at 1x, 2x and 3x, in both themes")
    func fitsFrame() throws {
        for appearance in Appearance.allCases {
            let p = Theme.palette(appearance)
            for scale in [1.0, 2.0, 3.0] {
                let r = try #require(LogoGlyph.render(size: LogoGlyph.menuBarSize, scale: scale,
                                                      ink: p[.text].rgb, background: p[.page].rgb))
                #expect(r.inkPixels > 0, "\(appearance) @\(scale)x: nothing drawn")
                #expect(r.inkOnEdge == 0, "\(appearance) @\(scale)x: \(r.inkOnEdge) ink pixels touch the edge")
            }
        }
    }

    @Test("Unit: the outline stays inside the frame and spans its width, as a word does")
    func bounds() {
        let box = LogoGlyph.path(size: 18).boundingBoxOfPath
        #expect(box.minX > 0 && box.minY > 0 && box.maxX < 18 && box.maxY < 18, "\(box)")
        #expect(box.width > 16, "the word fills the width: \(box)")
        #expect(box.height > 8 && box.height < 11, "a wide mark, not a square one: \(box)")
        #expect(abs(box.midY - 9) < 0.25, "centred vertically: \(box)")
    }

    @Test("Unit: the letters are where ಮಾತು puts them")
    func letters() {
        #expect(ink(330, 545), "the headline starts left of the m")
        #expect(ink(410, 585), "and curves down into the first stem")
        #expect(ink(420, 700) && ink(560, 700) && ink(700, 700), "the m's three stems")
        #expect(ink(560, 380), "the u's top line")
        #expect(ink(700, 462), "the u's curve, over the third stem")
        #expect(ink(930, 680), "the a's stem")
        #expect(ink(802, 694), "the a's bowl")
    }

    @Test("Unit: the counters stay open, so the u, the m and the a read at 18 pt")
    func counters() {
        #expect(!ink(560, 462), "the u's counter")
        #expect(!ink(490, 700) && !ink(630, 700), "between the m's stems")
        #expect(!ink(866, 694), "the a's bowl")
        #expect(!ink(380, 462), "the u is open on the left, like ು")
    }

    @Test("Unit: Me floats free of the a's tail and talks back across the word")
    func me() {
        let c = LogoGlyph.meCentre, r = LogoGlyph.meRadius
        #expect(ink(c.x + 0.6 * r, c.y), "the back of Me's head is ink")
        #expect(ink(c.x, c.y - 0.6 * r) && ink(c.x, c.y + 0.6 * r), "above and below the mouth is ink")
        #expect(!ink(c.x - 0.6 * r, c.y), "the mouth opens to the left, towards the word")
        // The tail's round cap ends at 990 + 42; the head starts at centre − radius.
        let gap = (990 + LogoGlyph.stroke / 2 + c.x - r) / 2
        #expect(!ink(gap, c.y - 0.3 * r), "a gap between the tail and Me: only people float")
    }

    @Test("Unit: the path scales with the requested size")
    func scales() {
        let a = LogoGlyph.path(size: 18).boundingBoxOfPath
        let b = LogoGlyph.path(size: 36).boundingBoxOfPath
        #expect(abs(b.width - 2 * a.width) < 0.01 && abs(b.height - 2 * a.height) < 0.01)
    }

    @Test("Determinism: rendering twice gives the same pixels")
    func determinism() throws {
        let p = Theme.palette(.dark)
        let a = try #require(LogoGlyph.render(size: 18, scale: 2, ink: p[.text].rgb, background: p[.page].rgb))
        let b = try #require(LogoGlyph.render(size: 18, scale: 2, ink: p[.text].rgb, background: p[.page].rgb))
        #expect(a.pixels == b.pixels)
    }

    @Test("Guard: a size or scale of zero or less renders nothing")
    func badSize() {
        let p = Theme.palette(.light)
        #expect(LogoGlyph.render(size: 0, scale: 2, ink: p[.text].rgb, background: p[.page].rgb) == nil)
        #expect(LogoGlyph.render(size: 18, scale: -1, ink: p[.text].rgb, background: p[.page].rgb) == nil)
    }
}
