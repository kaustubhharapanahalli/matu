import Foundation
import MatuCore
import Testing
@testable import MatuPlatform

/// Tests for the language and model checks of the Transcriber block.
@Suite("TranscriberPreflight")
struct TranscriberPreflightTests {
    private let enUS = Locale(identifier: "en_US")

    @Test("Installed model: the resolved locale is used")
    func installed() throws {
        let l = try TranscriberPreflight.check(requested: Locale(identifier: "en"), resolved: enUS, state: .installed)
        #expect(l.identifier == "en_US")
    }

    @Test("Guard: model not installed throws modelNotInstalled, naming the requested locale",
          arguments: [SpeechAssetState.supported, .downloading])
    func notInstalled(state: SpeechAssetState) {
        #expect(throws: TranscriptionError.modelNotInstalled(localeIdentifier: "en_US")) {
            try TranscriberPreflight.check(requested: enUS, resolved: enUS, state: state)
        }
    }

    @Test("Unsupported locale throws unsupportedLocale")
    func unsupported() {
        let xx = Locale(identifier: "xx_XX")
        #expect(throws: TranscriptionError.unsupportedLocale(localeIdentifier: "xx_XX")) {
            try TranscriberPreflight.check(requested: xx, resolved: nil, state: .unsupported)
        }
        #expect(throws: TranscriptionError.unsupportedLocale(localeIdentifier: "en_US")) {
            try TranscriberPreflight.check(requested: enUS, resolved: enUS, state: .unsupported)
        }
    }

    @Test("Guard: an equivalent locale in another language is refused, never used")
    func otherLanguage() {
        #expect(throws: TranscriptionError.unsupportedLocale(localeIdentifier: "ga_IE")) {
            try TranscriberPreflight.check(requested: Locale(identifier: "ga_IE"),
                                           resolved: Locale(identifier: "en_IE"), state: .installed)
        }
    }

    @Test("Runs become tokens; untimed runs (spaces) attach to the next timed token")
    func runsToTokens() {
        let t = TimedToken.tokens(fromRuns: [
            ("Hello", 0, 0.5), (" ", nil, nil), ("world", 0.6, 1.0), (".", nil, nil),
        ])
        #expect(t == [TimedToken("Hello", 0, 0.5), TimedToken(" world.", 0.6, 1.0)])
    }

    @Test("Trailing untimed text is appended to the last token; all-untimed gives no tokens")
    func untimedOnly() {
        #expect(TimedToken.tokens(fromRuns: [("a", 0, 1), ("!", nil, nil)]) == [TimedToken("a!", 0, 1)])
        #expect(TimedToken.tokens(fromRuns: [("no times", nil, nil)]).isEmpty)
    }
}
