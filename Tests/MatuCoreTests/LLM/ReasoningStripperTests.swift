import Foundation
import Testing
@testable import MatuCore

/// Unit tests for `ReasoningStripper`.
@Suite("ReasoningStripper")
struct ReasoningStripperTests {
    @Test("Text without reasoning is only trimmed")
    func noReasoning() {
        #expect(ReasoningStripper.strip("  Hello.\n") == "Hello.")
    }

    @Test("Empty input gives empty output")
    func emptyInput() {
        #expect(ReasoningStripper.strip("") == "")
    }

    @Test("One leading think block is removed")
    func singleBlock() {
        #expect(ReasoningStripper.strip("<think>plan it</think>\n\nThe answer.") == "The answer.")
    }

    @Test("A multiline think block is removed")
    func multilineBlock() {
        let input = "<think>\nline one\nline two\n\n</think>\n## Overview\nText"
        #expect(ReasoningStripper.strip(input) == "## Overview\nText")
    }

    @Test("Several think blocks are all removed, text between them kept")
    func multipleBlocks() {
        let input = "<think>a</think>First.<think>b\nc</think> Second."
        #expect(ReasoningStripper.strip(input) == "First. Second.")
    }

    @Test("Reasoning with only a closing tag (opening tag in the chat template) is removed")
    func orphanClosingTag() {
        let input = "Okay, the user wants a summary.\nLet me think.\n</think>\n\nSummary here."
        #expect(ReasoningStripper.strip(input) == "Summary here.")
    }

    @Test("An unclosed think block (output cut off mid-reasoning) is removed to the end")
    func unclosedOpeningTag() {
        #expect(ReasoningStripper.strip("Answer.<think>still thinking") == "Answer.")
        #expect(ReasoningStripper.strip("<think>only reasoning, never finished") == "")
    }

    @Test("Text that only mentions the word think is untouched")
    func wordThinkKept() {
        #expect(ReasoningStripper.strip("I think we agreed.") == "I think we agreed.")
    }

    @Test("Stripping is deterministic and idempotent")
    func idempotent() {
        let input = "x</think><think>y</think> z <think>w"
        let once = ReasoningStripper.strip(input)
        #expect(once == "z")
        #expect(ReasoningStripper.strip(once) == once)
        #expect(ReasoningStripper.strip(input) == once)
    }
}
