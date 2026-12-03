import CoreGraphics
import Foundation
import Testing
@testable import MatuCore
@testable import MatuPlatform

@Suite("Glyphs: rendering")
struct GlyphRenderTests {
    static let sizes: [Double] = [16, 20]

    @Test("Functional: each glyph renders with ink inside its frame at 16 and 20 pt, in both themes",
          arguments: Glyph.allCases)
    func rendersInBounds(_ glyph: Glyph) throws {
        for appearance in Appearance.allCases {
            let palette = Theme.palette(appearance)
            for size in Self.sizes {
                let r = try #require(GlyphRenderer.render(glyph, size: size, scale: 2,
                                                          ink: palette[.text].rgb, background: palette[.page].rgb))
                #expect(r.inkPixels > 0, "\(glyph) \(appearance) \(size): nothing drawn")
                #expect(r.inkOnEdge == 0, "\(glyph) \(appearance) \(size): \(r.inkOnEdge) ink pixels touch the edge")
            }
        }
    }

    @Test("Determinism: rendering twice gives the same pixels")
    func determinism() throws {
        let p = Theme.palette(.light)
        let a = try #require(GlyphRenderer.render(.ask, size: 20, scale: 2, ink: p[.text].rgb, background: p[.page].rgb))
        let b = try #require(GlyphRenderer.render(.ask, size: 20, scale: 2, ink: p[.text].rgb, background: p[.page].rgb))
        #expect(a.pixels == b.pixels)
    }

    @Test("Guard: a size of zero or less renders nothing")
    func badSize() {
        let p = Theme.palette(.light)
        #expect(GlyphRenderer.render(.mark, size: 0, scale: 2, ink: p[.text].rgb, background: p[.page].rgb) == nil)
        #expect(GlyphRenderer.render(.mark, size: 16, scale: 0, ink: p[.text].rgb, background: p[.page].rgb) == nil)
    }

    @Test("The path scales with the requested size")
    func pathScales() {
        let small = GlyphRenderer.path(.recordCall, size: 16).boundingBoxOfPath
        let large = GlyphRenderer.path(.recordCall, size: 32).boundingBoxOfPath
        #expect(abs(large.width - 2 * small.width) < 0.01)
    }
}
