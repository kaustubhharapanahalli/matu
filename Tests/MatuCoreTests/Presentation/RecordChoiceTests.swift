import Foundation
import Testing
@testable import MatuCore

@Suite("Record buttons")
struct RecordChoiceTests {
    @Test("A running call app makes Record call the filled default with ⇧⌘R")
    func callDetected() {
        let b = RecordChoice.buttons(runningCallApps: ["Zoom"])
        #expect(b.map(\.mode) == [.call, .inPerson])
        #expect(b.map(\.title) == ["Record call", "Record in person"])
        #expect(b.map(\.detail) == ["Zoom detected", "Uses this Mac's microphone"])
        #expect(b.map(\.isDetected) == [true, false])
        #expect(b.map(\.shortcut) == ["⇧⌘R", nil])
    }

    @Test("No call app makes Record in person the default")
    func noCall() {
        let b = RecordChoice.buttons(runningCallApps: [])
        #expect(b.map(\.detail) == ["No call app running", "Uses this Mac's microphone"])
        #expect(b.map(\.isDetected) == [false, true])
        #expect(b.map(\.shortcut) == [nil, "⇧⌘R"])
    }

    @Test("Several call apps are named in order")
    func several() {
        #expect(RecordChoice.buttons(runningCallApps: ["Zoom", "Microsoft Teams"])[0].detail
                == "Zoom, Microsoft Teams detected")
    }

    @Test("⇧⌘R starts the detected mode, the same one the filled button shows")
    func shortcutMatchesButton() {
        for apps in [[], ["Zoom"]] as [[String]] {
            let filled = RecordChoice.buttons(runningCallApps: apps).first { $0.isDetected }!
            #expect(RecordChoice.detectedMode(runningCallApps: apps) == filled.mode)
        }
    }

    @Test("Guard: exactly one button is filled and carries the shortcut")
    func exactlyOne() {
        for apps in [[], ["Zoom"], ["A", "B"]] as [[String]] {
            let b = RecordChoice.buttons(runningCallApps: apps)
            #expect(b.filter(\.isDetected).count == 1)
            #expect(b.compactMap(\.shortcut).count == 1)
        }
    }

    @Test("Guard: blank app names are ignored")
    func blankNames() {
        #expect(RecordChoice.buttons(runningCallApps: [" "])[0].detail == "No call app running")
        #expect(RecordChoice.detectedMode(runningCallApps: [""]) == .inPerson)
    }

    @Test("Determinism")
    func determinism() {
        #expect(RecordChoice.buttons(runningCallApps: ["Zoom"]) == RecordChoice.buttons(runningCallApps: ["Zoom"]))
    }
}
