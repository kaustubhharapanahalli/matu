import Foundation
import Testing
@testable import MatuCore

@Suite("Fonts: plan and fallback")
struct FontPlanTests {
    static let all: Set<String> = Set(FontPlan.fonts.map(\.postScriptName))

    @Test("The plan ships Inter Regular and SemiBold and IBM Plex Mono Regular, with both licences")
    func plan() {
        #expect(FontPlan.fonts.map(\.file) == ["Inter-Regular.ttf", "Inter-SemiBold.ttf", "IBMPlexMono-Regular.ttf"])
        #expect(FontPlan.fonts.map(\.postScriptName) == ["Inter-Regular", "Inter-SemiBold", "IBMPlexMono-Regular"])
        #expect(FontPlan.licences == ["Inter-OFL.txt", "IBMPlexMono-OFL.txt"])
    }

    @Test("Every bundled font registered: each role uses its own face, with no warning")
    func allRegistered() {
        let c = FontPlan.choice(registered: Self.all)
        #expect(c.regular == "Inter-Regular")
        #expect(c.semibold == "Inter-SemiBold")
        #expect(c.mono == "IBMPlexMono-Regular")
        #expect(c.warnings.isEmpty)
        #expect(!c.usesSystemFallback)
    }

    @Test("Guard: nothing registered falls back to the system font for every role, with one warning each")
    func noneRegistered() {
        let c = FontPlan.choice(registered: [])
        #expect(c.regular == nil && c.semibold == nil && c.mono == nil)
        #expect(c.warnings.count == 3)
        #expect(c.warnings[0] == "Font Inter-Regular.ttf could not be loaded; using the system font for regular text.")
        #expect(c.usesSystemFallback)
    }

    @Test("Guard: Inter SemiBold missing alone falls back for semibold only")
    func semiboldMissing() {
        let c = FontPlan.choice(registered: Self.all.subtracting(["Inter-SemiBold"]))
        #expect(c.regular == "Inter-Regular")
        #expect(c.semibold == nil)
        #expect(c.mono == "IBMPlexMono-Regular")
        #expect(c.warnings == ["Font Inter-SemiBold.ttf could not be loaded; using the system font for semibold text."])
    }

    @Test("Guard: names not in the plan are ignored")
    func strangers() {
        #expect(FontPlan.choice(registered: ["Helvetica"]) == FontPlan.choice(registered: []))
    }

    @Test("The first fonts folder that exists wins: the app bundle, then the source tree")
    func directory() {
        let bundle = URL(fileURLWithPath: "/A.app/Contents/Resources/Fonts")
        let tree = URL(fileURLWithPath: "/repo/Resources/Fonts")
        #expect(FontPlan.directory(candidates: [bundle, tree], exists: { _ in true }) == bundle)
        #expect(FontPlan.directory(candidates: [bundle, tree], exists: { $0 == tree }) == tree)
        #expect(FontPlan.directory(candidates: [bundle, tree], exists: { _ in false }) == nil)
    }

    @Test("Determinism: the same registrations give the same choice")
    func determinism() {
        for subset in [Set<String>(), Self.all, ["Inter-Regular"]] {
            #expect(FontPlan.choice(registered: subset) == FontPlan.choice(registered: subset))
        }
    }
}
