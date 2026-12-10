import Foundation

/// A language Matu offers for transcription.
///
/// Most are one language, named by the system. Two are offered for meetings
/// that mix an Indian language with English in the same sentence, as is
/// common in Bengaluru and across north India: Kannada and English
/// ("Kanglish", `kn_IN`) and Hindi and English ("Hinglish", `hi_IN`).
///
/// Why these two identifiers work for mixed speech: on macOS 27, Apple's
/// speech model for `kn_IN` and `hi_IN` kept the English words of a mixed
/// sentence and wrote the Kannada or Hindi words in Latin letters by sound
/// (measured on 2026-12-09 with synthetic test sentences; see CHANGELOG). The
/// summary model is then told so, since those words otherwise read like
/// misheard English (``summaryNote(for:)``).
public struct TranscriptionLanguage: Hashable, Sendable, Identifiable {
    /// The locale identifier, such as `en_US`, stored in the settings.
    public let identifier: String
    /// The name shown in Settings.
    public let name: String
    /// The other language mixed with English, for a mixed language.
    let mixedWith: String?

    /// The identifier.
    public var id: String { identifier }

    /// The languages Matu offers, in the order Settings lists them.
    public static let all: [TranscriptionLanguage] =
        ["en_US", "en_GB", "en_IN", "en_SG", "en_AU", "en_CA"].map {
            TranscriptionLanguage(identifier: $0, name: systemName($0), mixedWith: nil)
        } + [
            TranscriptionLanguage(identifier: "kn_IN", name: "Kannada and English (India)", mixedWith: "Kannada"),
            TranscriptionLanguage(identifier: "hi_IN", name: "Hindi and English (India)", mixedWith: "Hindi"),
        ]

    /// The display name of a language identifier: Matu's own name for a
    /// listed language, otherwise the system's English name, otherwise the
    /// identifier itself.
    /// - Parameter identifier: A locale identifier such as `en_US`.
    /// - Returns: A name such as "English (United States)".
    public static func name(for identifier: String) -> String {
        all.first { $0.identifier == identifier }?.name ?? systemName(identifier)
    }

    /// The paragraph that tells the summary model a meeting mixes languages.
    /// - Parameter identifier: The transcription language.
    /// - Returns: The paragraph, or `nil` for a single language.
    public static func summaryNote(for identifier: String) -> String? {
        guard let other = all.first(where: { $0.identifier == identifier })?.mixedWith else { return nil }
        return "People in this meeting speak \(other) and English, often in the same sentence. "
            + "Speech recognition writes the \(other) words in Latin letters by how they sound, "
            + "so they can look like misheard English. Write the notes in English: translate what was said "
            + "in \(other), and keep names, numbers and English terms as they were said."
    }

    /// `template` with the language's ``summaryNote(for:)`` added as the last
    /// paragraph of its instructions; unchanged for a single language.
    /// - Parameters:
    ///   - template: The meeting's summary template.
    ///   - identifier: The transcription language.
    /// - Returns: The template to summarise with.
    public static func template(_ template: SummaryTemplate, for identifier: String) -> SummaryTemplate {
        guard let note = summaryNote(for: identifier) else { return template }
        var t = template
        let own = t.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        t.instructions = own.isEmpty ? note : own + "\n\n" + note
        return t
    }

    private static func systemName(_ identifier: String) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: identifier) ?? identifier
    }
}
