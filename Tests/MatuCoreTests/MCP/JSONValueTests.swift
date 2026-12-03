import Foundation
import Testing
@testable import MatuCore

@Suite("MCP JSON value")
struct JSONValueTests {
    @Test("Parses every JSON kind and keeps booleans apart from numbers")
    func parsesKinds() throws {
        let value = try JSONValue.parse(#"{"a":1,"b":true,"c":null,"d":"x","e":[1.5,false],"f":{}}"#)
        #expect(value == .object([
            "a": .number(1), "b": .bool(true), "c": .null, "d": .string("x"),
            "e": .array([.number(1.5), .bool(false)]), "f": .object([:]),
        ]))
    }

    @Test("Rejects text that is not JSON")
    func rejectsGarbage() {
        #expect(throws: JSONValue.ParseError.self) { try JSONValue.parse("{not json") }
        #expect(throws: JSONValue.ParseError.self) { try JSONValue.parse("") }
    }

    @Test("Serialises with sorted keys, on one line, integers without a fraction")
    func serialisesCanonically() {
        let value: JSONValue = .object(["b": .number(2), "a": .array([.number(1.25), .null, .bool(true)]),
                                        "c": .string("line\nbreak \"q\" \\ \u{01} é")])
        #expect(value.serialized() == #"{"a":[1.25,null,true],"b":2,"c":"line\nbreak \"q\" \\ \u0001 é"}"#)
        #expect(!value.serialized().contains("\n"))
    }

    @Test("Serialised output parses back to the same value")
    func roundTrip() throws {
        let value: JSONValue = .object(["k": .array([.string("ü\t/"), .number(-3), .number(0.1)]), "e": .object([:])])
        #expect(try JSONValue.parse(value.serialized()) == value)
    }

    @Test("Large and negative integers keep their digits")
    func integers() {
        #expect(JSONValue.number(1_234_567_890_123).serialized() == "1234567890123")
        #expect(JSONValue.number(-42).serialized() == "-42")
    }
}
