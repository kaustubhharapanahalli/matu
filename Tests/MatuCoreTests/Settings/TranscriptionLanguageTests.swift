import Foundation
import Testing
@testable import MatuCore

@Suite("Transcription languages")
struct TranscriptionLanguageTests {
    @Test("The list keeps the English languages first, then Kannada and Hindi mixed with English")
    func list() {
        let ids = TranscriptionLanguage.all.map(\.identifier)
        #expect(ids == ["en_US", "en_GB", "en_IN", "en_SG", "en_AU", "en_CA", "kn_IN", "hi_IN"])
        #expect(Set(ids).count == ids.count)
    }

    @Test("Mixed languages are named for both languages; others use the system's name")
    func names() {
        #expect(TranscriptionLanguage.name(for: "kn_IN") == "Kannada and English (India)")
        #expect(TranscriptionLanguage.name(for: "hi_IN") == "Hindi and English (India)")
        #expect(TranscriptionLanguage.name(for: "en_US") == "English (United States)")
        #expect(ErrorMessages.languageName("kn_IN") == "Kannada and English (India)")
    }

    @Test("An identifier Matu does not list keeps the system's name, or itself")
    func unknownNames() {
        #expect(TranscriptionLanguage.name(for: "fr_FR") == "French (France)")
        #expect(TranscriptionLanguage.name(for: "zz_not_a_locale").isEmpty == false)
    }

    @Test("Only a mixed language adds a note to the summary prompt, asking for English notes")
    func summaryNotes() throws {
        for id in ["en_US", "en_IN", "fr_FR", ""] { #expect(TranscriptionLanguage.summaryNote(for: id) == nil) }
        let kn = try #require(TranscriptionLanguage.summaryNote(for: "kn_IN"))
        #expect(kn.contains("Kannada and English"))
        #expect(kn.contains("Latin letters"))
        #expect(kn.contains("Write the notes in English"))
        let hi = try #require(TranscriptionLanguage.summaryNote(for: "hi_IN"))
        #expect(hi.contains("Hindi and English"))
        #expect(!hi.contains("Kannada"))
    }

    @Test("A note joins the template's own instructions as a separate paragraph")
    func templateWithNote() {
        var t = BuiltInTemplates.general
        t.instructions = "Be brief."
        #expect(TranscriptionLanguage.template(t, for: "en_US") == t)
        let kn = TranscriptionLanguage.template(t, for: "kn_IN")
        #expect(kn.instructions == "Be brief.\n\n" + TranscriptionLanguage.summaryNote(for: "kn_IN")!)
        t.instructions = "  "
        #expect(TranscriptionLanguage.template(t, for: "hi_IN").instructions
            == TranscriptionLanguage.summaryNote(for: "hi_IN")!)
    }
}
