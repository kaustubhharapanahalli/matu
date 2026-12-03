import Foundation
import Testing
@testable import MatuCore

/// Fake embeddings only: no model ships.
@Suite("Voice matching")
struct VoiceMatchingTests {
    static let model = "fake@1"
    static func e(_ v: [Float], model: String = model) -> VoiceEmbedding { VoiceEmbedding(model: model, vector: v) }
    static func persona(_ id: String, _ vectors: [[Float]], model: String = model) -> Persona {
        Persona(id: id, name: id, createdAt: PersonaFixtures.t0,
                voiceSamples: vectors.enumerated().map { VoiceSample(meetingID: "m", segmentIndex: $0.offset,
                                                                     embedding: e($0.element, model: model)) })
    }

    let priya = Self.persona("p-1", [[1, 0, 0], [0.9, 0.1, 0]])
    let sam = Self.persona("p-2", [[0, 1, 0]])
    let silent = Self.persona("p-3", [])

    @Test func cosine() {
        #expect(VoiceMatcher.cosine([1, 0], [1, 0]) == 1)
        #expect(VoiceMatcher.cosine([1, 0], [0, 2]) == 0)
        #expect(abs(VoiceMatcher.cosine([1, 1], [-1, -1]) + 1) < 1e-6)
    }

    @Test func proposesTheClosestPersona() throws {
        let m = try #require(try VoiceMatcher().match(Self.e([1, 0.05, 0]), among: [sam, priya, silent]))
        #expect(m.personaID == "p-1")
        #expect(m.similarity > 0.9)
        #expect(m.margin > 0.5)
    }

    @Test func noMatchBelowThreshold() throws {
        #expect(try VoiceMatcher().match(Self.e([0, 0, 1]), among: [priya, sam]) == nil)
        #expect(try VoiceMatcher().match(Self.e([1, 0, 0]), among: [silent]) == nil)
        #expect(try VoiceMatcher().match(Self.e([1, 0, 0]), among: []) == nil)
    }

    @Test func aTieGivesNoSuggestion() throws {
        let a = Self.persona("p-a", [[1, 0]]), b = Self.persona("p-b", [[0, 1]])
        #expect(try VoiceMatcher(threshold: 0.5).match(Self.e([1, 1]), among: [a, b]) == nil)
        // Close but not tied: still within the margin, still no suggestion.
        #expect(try VoiceMatcher(threshold: 0.5, margin: 0.05).match(Self.e([1, 0.97]), among: [a, b]) == nil)
    }

    @Test func otherModelsSamplesAreSkipped() throws {
        let other = Self.persona("p-x", [[1, 0, 0]], model: "other@2")
        #expect(try VoiceMatcher().match(Self.e([1, 0, 0]), among: [other]) == nil)
    }

    @Test(arguments: [(1.5, 0.05), (0.7, 0), (0.7, -0.1), (Float.nan, 0.05), (0.7, 3)] as [(Float, Float)])
    func guardInvalidThreshold(threshold: Float, margin: Float) {
        #expect(throws: VoiceMatchError.self) { try VoiceMatcher(threshold: threshold, margin: margin) }
    }

    @Test(arguments: [[], [0, 0, 0], [Float.nan, 1, 0], [Float.infinity, 0, 0]] as [[Float]])
    func guardInvalidEmbedding(_ v: [Float]) {
        #expect(throws: VoiceMatchError.invalidEmbedding) { try VoiceMatcher().match(Self.e(v), among: [priya]) }
    }

    @Test func guardDimensionMismatchInMatchingSkipsPersona() throws {
        #expect(try VoiceMatcher().match(Self.e([1, 0]), among: [priya]) == nil)
    }

    @Test func determinism() throws {
        let order1 = try VoiceMatcher().match(Self.e([0.2, 0.9, 0]), among: [priya, sam])
        let order2 = try VoiceMatcher().match(Self.e([0.2, 0.9, 0]), among: [sam, priya])
        #expect(order1 == order2)
        #expect(order1?.personaID == "p-2")
    }

    // MARK: Enrolment

    @Test func enrolAddsAndReplacesSameLine() throws {
        var p = try VoiceEnrolment.enrol(VoiceSample(meetingID: "m2", segmentIndex: 4, embedding: Self.e([0, 1, 0])), into: sam)
        #expect(p.voiceSamples.count == 2)
        p = try VoiceEnrolment.enrol(VoiceSample(meetingID: "m2", segmentIndex: 4, embedding: Self.e([0, 0.9, 0.1])), into: p)
        #expect(p.voiceSamples.count == 2)
        #expect(p.voiceSamples.last?.embedding.vector == [0, 0.9, 0.1])
    }

    @Test func enrolKeepsAtMostMaxSamples() throws {
        var p = silent
        for i in 0..<(VoiceEnrolment.maxSamples + 3) {
            p = try VoiceEnrolment.enrol(VoiceSample(meetingID: "m", segmentIndex: i, embedding: Self.e([1, Float(i), 0])), into: p)
        }
        #expect(p.voiceSamples.count == VoiceEnrolment.maxSamples)
        #expect(p.voiceSamples.first?.segmentIndex == 3)
    }

    @Test func guardsOnEnrolment() {
        #expect(throws: VoiceMatchError.modelMismatch(expected: Self.model, found: "other@2")) {
            try VoiceEnrolment.enrol(VoiceSample(meetingID: "m", segmentIndex: 9, embedding: Self.e([1, 0, 0], model: "other@2")), into: sam)
        }
        #expect(throws: VoiceMatchError.dimensionMismatch(expected: 3, found: 2)) {
            try VoiceEnrolment.enrol(VoiceSample(meetingID: "m", segmentIndex: 9, embedding: Self.e([1, 0])), into: sam)
        }
        #expect(throws: VoiceMatchError.invalidEmbedding) {
            try VoiceEnrolment.enrol(VoiceSample(meetingID: "m", segmentIndex: 9, embedding: Self.e([0, 0, 0])), into: sam)
        }
    }
}
