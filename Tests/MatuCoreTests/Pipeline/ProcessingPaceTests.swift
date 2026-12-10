import Foundation
import Testing
@testable import MatuCore

@Suite("Processing pace")
struct ProcessingPaceTests {
    @Test("Default: gentle, speeding up after 5 idle minutes")
    func defaults() {
        let p = ProcessingPace()
        #expect(p.mode == .gentleUntilIdle)
        #expect(p.idleMinutes == 5)
    }

    @Test("Gentle never speeds up, however long the Mac is idle")
    func gentle() {
        var p = ProcessingPace(); p.mode = .gentle
        #expect(!p.fullSpeed(idleSeconds: 0))
        #expect(!p.fullSpeed(idleSeconds: 86_400))
    }

    @Test("Full speed is always full speed")
    func full() {
        var p = ProcessingPace(); p.mode = .full
        #expect(p.fullSpeed(idleSeconds: 0))
    }

    @Test("Gentle until idle: full speed from exactly the set idle minutes")
    func untilIdle() {
        var p = ProcessingPace(); p.idleMinutes = 5
        #expect(!p.fullSpeed(idleSeconds: 299))
        #expect(p.fullSpeed(idleSeconds: 300))
        p.idleMinutes = 1
        #expect(p.fullSpeed(idleSeconds: 60))
    }

    @Test("Each choice has a distinct label for Settings")
    func labels() {
        #expect(ProcessingPace.Mode.allCases.map(\.label)
            == ["Gently, on the efficiency cores", "Gently, full speed when the Mac is idle", "Full speed"])
    }

    @Test("Round-trips through JSON; missing keys take their defaults")
    func coding() throws {
        var p = ProcessingPace(); p.mode = .gentle; p.idleMinutes = 15
        let back = try JSONDecoder().decode(ProcessingPace.self, from: JSONEncoder().encode(p))
        #expect(back == p)
        #expect(try JSONDecoder().decode(ProcessingPace.self, from: Data("{}".utf8)) == ProcessingPace())
    }

    @Test("Guard: a damaged value is an error, not a silent reset",
          arguments: [#"{"mode": "fast"}"#, #"{"idleMinutes": 0}"#, #"{"idleMinutes": "5"}"#])
    func damaged(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ProcessingPace.self, from: Data(json.utf8))
        }
    }

    @Test("Determinism: the same idle time gives the same answer")
    func deterministic() {
        let p = ProcessingPace()
        #expect((0..<100).allSatisfy { _ in p.fullSpeed(idleSeconds: 301) == p.fullSpeed(idleSeconds: 301) })
    }
}
