import Foundation
import Testing
@testable import MatuCore

/// Tests for the built-in templates.
@Suite("BuiltInTemplates")
struct BuiltInTemplatesTests {
    @Test("all lists the five templates in a fixed order")
    func allInOrder() {
        #expect(BuiltInTemplates.all.map(\.id) == ["general", "one-to-one", "standup", "interview", "lecture"])
    }

    @Test("template IDs are unique")
    func uniqueIDs() {
        let ids = BuiltInTemplates.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("every template has non-empty, unique, trimmed section titles")
    func sectionsWellFormed() {
        for t in BuiltInTemplates.all {
            #expect(!t.sections.isEmpty, "\(t.id) has no sections")
            #expect(Set(t.sections).count == t.sections.count, "\(t.id) repeats a section")
            for s in t.sections {
                #expect(!s.isEmpty && s == s.trimmingCharacters(in: .whitespaces), "\(t.id): '\(s)'")
            }
        }
    }

    @Test("title keywords are lower-cased")
    func keywordsLowercased() {
        for t in BuiltInTemplates.all {
            for k in t.titleKeywords { #expect(k == k.lowercased(), "\(t.id): \(k)") }
        }
    }

    @Test("General has decisions, action items and open questions; key points now live in topics")
    func generalSections() {
        #expect(BuiltInTemplates.general.sections == ["Decisions", "Action items", "Open questions"])
    }

    @Test("every built-in template carries its meeting description, topic guidance and a rule per section")
    func promptFields() {
        for t in BuiltInTemplates.all {
            #expect(!t.about.isEmpty, "\(t.id)")
            #expect(!t.topicGuidance.isEmpty, "\(t.id)")
            #expect(Set(t.sectionRules.keys).isSubset(of: Set(t.sections)), "\(t.id): a rule names a missing section")
        }
    }

    @Test("the 1:1 template is named for advisor syncs and matches their titles")
    func oneToOne() {
        let t = BuiltInTemplates.oneToOne
        #expect(t.name == "Advisor sync / 1:1")
        for k in ["1:1", "sync", "advisor", "check-in"] { #expect(t.titleKeywords.contains(k)) }
        #expect(t.sections.contains("Action items"))
    }
}
