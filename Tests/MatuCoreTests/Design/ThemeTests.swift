import Foundation
import Testing
@testable import MatuCore

/// The vendored design-token files (Resources/design-tokens), read from
/// the repo so the test checks exactly what ships.
enum VendoredTokens {
    static let dir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Design
        .deletingLastPathComponent()   // MatuCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo
        .appendingPathComponent("Resources/design-tokens")

    static func load() throws -> DesignTokens {
        try DesignTokens(light: Data(contentsOf: dir.appendingPathComponent("tokens.json")),
                         dark: Data(contentsOf: dir.appendingPathComponent("dark.json")))
    }
}

@Suite("Theme: tokens")
struct ThemeTokenTests {
    @Test("Every Theme colour equals the vendored token it names, in both appearances")
    func coloursMatchTokens() throws {
        let tokens = try VendoredTokens.load()
        for appearance in Appearance.allCases {
            let palette = Theme.palette(appearance)
            for role in ColorRole.allCases {
                let resolved = try tokens.hex(role.token, appearance: appearance)
                #expect(palette[role].hex == resolved, "\(appearance) \(role) (\(role.token))")
                #expect(palette[role].token == role.token)
            }
        }
    }

    @Test("Type, spacing, radius, stroke, icon and motion values equal the vendored tokens")
    func scalesMatchTokens() throws {
        let t = try VendoredTokens.load()
        #expect(Theme.TypeSize.allCases.map(\.points)
                == (try ["xs", "s", "m", "l", "xl"].map { try t.number("type.app.\($0)") }))
        #expect(Theme.tracking == (try t.number("font.tracking.caps")))
        // The guide gives one screen base (4) and builds every step from it.
        let base = try t.number("space.screen")
        #expect(Theme.Space.base == base)
        #expect(Theme.Space.allCases.allSatisfy { $0.points.truncatingRemainder(dividingBy: base) == 0 })
        #expect(Theme.Radius.small == (try t.number("radius.s")))
        #expect(Theme.Radius.medium == (try t.number("radius.m")))
        // stroke.hairline is 0.75 pt for print; on screen the hairline is 1 px.
        #expect(try t.number("stroke.hairline") == 0.75)
        #expect(Theme.Stroke.hairline == 1)
        #expect(Theme.Stroke.regular == (try t.number("stroke.regular")))
        #expect(Theme.Icon.stroke == (try t.number("icon.stroke")))
        #expect(Theme.Icon.text == (try t.number("icon.size.text")))
        #expect(Theme.Icon.button == (try t.number("icon.size.button")))
        #expect(Theme.Icon.header == (try t.number("icon.size.header")))
        #expect(Theme.Motion.Speed.allCases.map { $0.milliseconds }
                == (try ["fast", "medium", "slow"].map { try t.number("motion.\($0)") }))
        #expect(Theme.Motion.reducedFactor == (try t.number("motion.reduced-factor")))
        #expect(Theme.Motion.ease == (try t.numbers("motion.ease")))
    }

    @Test("The vendored files are the guide's version 0.1.0")
    func version() throws {
        #expect(try VendoredTokens.load().version == "0.1.0")
        #expect(Theme.guideVersion == "0.1.0")
    }

    @Test("Hex parsing and WCAG luminance on known values")
    func luminance() throws {
        let white = try #require(RGB(hex: "#FFFFFF"))
        let black = try #require(RGB(hex: "#000000"))
        #expect(white.relativeLuminance == 1)
        #expect(black.relativeLuminance == 0)
        #expect(Contrast.ratio(white, black) == 21)
        #expect(Contrast.ratio(black, white) == 21)
        let mid = try #require(RGB(hex: "#777777"))
        #expect(abs(Contrast.ratio(mid, white) - 4.48) < 0.01)
    }

    @Test("Reduce Motion halves every duration")
    func reducedMotion() {
        #expect(Theme.Motion.seconds(.fast, reduceMotion: false) == 0.12)
        #expect(Theme.Motion.seconds(.fast, reduceMotion: true) == 0.06)
        #expect(Theme.Motion.seconds(.slow, reduceMotion: true) == 0.16)
    }

    @Test("Determinism: two loads resolve every role to the same hex")
    func determinism() throws {
        let a = try VendoredTokens.load(), b = try VendoredTokens.load()
        for appearance in Appearance.allCases {
            for role in ColorRole.allCases {
                #expect(try a.hex(role.token, appearance: appearance)
                        == (try b.hex(role.token, appearance: appearance)))
            }
        }
    }

    @Test("Guard: a path that does not exist throws missing")
    func missingPath() throws {
        let t = try VendoredTokens.load()
        #expect(throws: DesignTokenError.missing("color.nope.ink")) {
            try t.hex("color.nope.ink", appearance: .light)
        }
    }

    @Test("Guard: an alias loop throws aliasCycle instead of hanging")
    func aliasCycle() throws {
        let json = #"{"a":{"$value":"{b}"},"b":{"$value":"{a}"}}"#
        let t = try DesignTokens(light: Data(json.utf8), dark: Data("{}".utf8))
        #expect(throws: DesignTokenError.aliasCycle("a")) { try t.hex("a", appearance: .light) }
    }

    @Test("Guard: asking a number token for a colour throws notAColor")
    func notAColour() throws {
        let t = try VendoredTokens.load()
        #expect(throws: DesignTokenError.notAColor("type.app.xs")) {
            try t.hex("type.app.xs", appearance: .light)
        }
    }

    @Test("Guard: a file that is not a JSON object throws malformed")
    func malformed() {
        #expect(throws: DesignTokenError.malformed) {
            try DesignTokens(light: Data("[1]".utf8), dark: Data("{}".utf8))
        }
    }

    @Test("Guard: a malformed hex does not parse")
    func badHex() {
        #expect(RGB(hex: "#12") == nil)
        #expect(RGB(hex: "123456") == nil)
        #expect(RGB(hex: "#GGGGGG") == nil)
    }

    @Test("Guard: the dark file overrides only what it names; the rest falls through to light")
    func darkFallsThrough() throws {
        let light = ##"{"x":{"$value":"{y}"},"y":{"$value":{"hex":"#111111"}},"z":{"$value":{"hex":"#222222"}}}"##
        let dark = ##"{"y":{"$value":{"hex":"#333333"}}}"##
        let t = try DesignTokens(light: Data(light.utf8), dark: Data(dark.utf8))
        #expect(try t.hex("x", appearance: .dark) == "#333333")
        #expect(try t.hex("z", appearance: .dark) == "#222222")
        #expect(try t.hex("x", appearance: .light) == "#111111")
    }
}

@Suite("Theme: contrast")
struct ThemeContrastTests {
    @Test("Every text and background pair the app uses reaches 4.5:1 in both themes")
    func text() {
        for appearance in Appearance.allCases {
            let p = Theme.palette(appearance)
            for pair in ThemeUsage.textPairs {
                let r = Contrast.ratio(p[pair.foreground].rgb, p[pair.background].rgb)
                #expect(r >= 4.5, "\(appearance): \(pair.foreground) on \(pair.background) is \(r) (\(pair.use))")
            }
        }
    }

    @Test("Every control mark the app relies on reaches 3:1 against its background in both themes")
    func controls() {
        for appearance in Appearance.allCases {
            let p = Theme.palette(appearance)
            for pair in ThemeUsage.controlPairs {
                let r = Contrast.ratio(p[pair.foreground].rgb, p[pair.background].rgb)
                #expect(r >= 3, "\(appearance): \(pair.foreground) on \(pair.background) is \(r) (\(pair.use))")
            }
        }
    }

    @Test("The pair lists are not empty and name no pair twice")
    func listsAreReal() {
        #expect(ThemeUsage.textPairs.count >= 20)
        #expect(ThemeUsage.controlPairs.count >= 8)
        let keys = ThemeUsage.textPairs.map { "\($0.foreground)/\($0.background)" }
        #expect(Set(keys).count == keys.count)
    }
}
