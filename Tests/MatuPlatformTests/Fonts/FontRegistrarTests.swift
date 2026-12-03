import Foundation
import Testing
@testable import MatuCore
@testable import MatuPlatform

/// Registers the repo's vendored fonts (Resources/Fonts) for this process only.
@Suite("Fonts: registration", .serialized)
struct FontRegistrarTests {
    static let repoFonts = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Fonts")

    static func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("matu-fonts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test("Functional: the vendored fonts register and every role gets its face")
    func registersVendored() {
        let c = FontRegistrar.register(directory: Self.repoFonts)
        #expect(c.regular == "Inter-Regular")
        #expect(c.semibold == "Inter-SemiBold")
        #expect(c.mono == "IBMPlexMono-Regular")
        #expect(c.warnings.isEmpty)
    }

    @Test("The licences sit beside the fonts")
    func licences() {
        for l in FontPlan.licences {
            #expect(FileManager.default.fileExists(atPath: Self.repoFonts.appendingPathComponent(l).path))
        }
    }

    @Test("Determinism: registering twice gives the same choice (already registered is fine)")
    func twice() {
        #expect(FontRegistrar.register(directory: Self.repoFonts) == FontRegistrar.register(directory: Self.repoFonts))
    }

    @Test("Guard: an empty folder falls back to the system font with a warning per face")
    func emptyFolder() throws {
        let d = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: d) }
        let c = FontRegistrar.register(directory: d)
        #expect(c.usesSystemFallback)
        #expect(c.regular == nil && c.semibold == nil && c.mono == nil)
        #expect(c.warnings.count == 3)
    }

    @Test("Guard: a corrupt font file is not used and is reported")
    func corrupt() throws {
        let d = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: d) }
        try Data("not a font".utf8).write(to: d.appendingPathComponent("Inter-Regular.ttf"))
        let c = FontRegistrar.register(directory: d)
        #expect(c.regular == nil)
        #expect(c.warnings.contains { $0.hasPrefix("Font Inter-Regular.ttf") })
    }

    @Test("Guard: a font file whose face is not the one named is not used")
    func wrongFace() throws {
        let d = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.copyItem(at: Self.repoFonts.appendingPathComponent("IBMPlexMono-Regular.ttf"),
                                         to: d.appendingPathComponent("Inter-Regular.ttf"))
        let c = FontRegistrar.register(directory: d)
        #expect(c.regular == nil)
    }

    @Test("Guard: a folder that does not exist falls back without crashing")
    func missingFolder() {
        let c = FontRegistrar.register(directory: URL(fileURLWithPath: "/nonexistent/matu/fonts"))
        #expect(c.warnings.count == 3)
    }
}
