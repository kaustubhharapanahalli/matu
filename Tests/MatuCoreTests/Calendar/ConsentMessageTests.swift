import Foundation
import Testing
@testable import MatuCore

/// Unit tests for `ConsentMessage`.
@Suite("ConsentMessage")
struct ConsentMessageTests {
    @Test("Names are joined naturally for 0, 1, 2 and 3+ attendees",
          arguments: [
              ([String](), "Hi everyone."),
              (["Sam"], "Hi Sam."),
              (["Sam", "Priya"], "Hi Sam and Priya."),
              (["Sam", "Priya", "Lee"], "Hi Sam, Priya and Lee."),
              (["Sam", "Priya", "Lee", "Ana"], "Hi Sam, Priya, Lee and Ana."),
          ])
    func names(_ attendees: [String], _ expected: String) {
        #expect(ConsentMessage.render("Hi {names}.", attendees: attendees) == expected)
    }

    @Test("The default text names the attendees and the app and says audio stays local")
    func defaultText() {
        let text = ConsentMessage.render(ConsentMessage.defaultText, attendees: ["Sam"], appName: "Matu")
        #expect(text.hasPrefix("Hi Sam, I'm recording this call with Matu to take notes."))
        #expect(text.contains("stay on my laptop"))
        #expect(!text.contains("{"))
    }

    @Test("Names are trimmed; blanks and repeats are dropped")
    func cleaning() {
        #expect(ConsentMessage.render("{names}", attendees: [" Sam ", "", "  ", "Priya", "Sam"]) == "Sam and Priya")
        #expect(ConsentMessage.render("{names}", attendees: ["", " "]) == "everyone")
    }

    @Test("A template without placeholders is unchanged; repeated placeholders all fill")
    func placeholders() {
        #expect(ConsentMessage.render("Recording now.", attendees: ["Sam"]) == "Recording now.")
        #expect(ConsentMessage.render("{names}/{names} via {app}", attendees: ["Sam"], appName: "X") == "Sam/Sam via X")
    }

    @Test("Determinism: rendering twice gives identical bytes")
    func deterministic() {
        let a = ConsentMessage.render(ConsentMessage.defaultText, attendees: ["Sam", "Priya", "Lee"])
        let b = ConsentMessage.render(ConsentMessage.defaultText, attendees: ["Sam", "Priya", "Lee"])
        #expect(Data(a.utf8) == Data(b.utf8))
    }
}
