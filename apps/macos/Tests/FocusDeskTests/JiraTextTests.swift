#if os(macOS)
import Foundation
import PocketHostFFI
import Testing
@testable import FocusDesk

@Suite("Lời văn của Jira")
struct JiraTextTests {
    @Test func linksOpenTheIssueAndTheWorkItem() {
        #expect(JiraText.jiraURL(site: "https://x.atlassian.net/", key: "ABC-1")?.absoluteString
                == "https://x.atlassian.net/browse/ABC-1")
        #expect(JiraText.jiraURL(site: "", key: "ABC-1") == nil)
        let ado = AdoConfig(host: "https://dev.azure.com", org: "my org", project: "Catalyst", team: "", hasPat: true)
        #expect(JiraText.adoURL(ado, id: 42)?.absoluteString
                == "https://dev.azure.com/my%20org/Catalyst/_workitems/edit/42")
    }

    @Test func everyNoteCodeIsWordedAndAnUnknownOneIsNotLost() {
        let codes = ["doneOnAdo", "unmappedStatus", "outsideSprint", "keptAdo", "completedFromEstimate",
                     "doneHeld", "parentMissing", "commentsFailed", "upToDate"]
        for code in codes {
            let text = JiraText.note(JiraNote(code: code, args: ["a", "b", "c"]))
            #expect(text != code, "\(code) has words")
        }
        #expect(JiraText.note(JiraNote(code: "future", args: [])) == "future")
        #expect(JiraText.note(JiraNote(code: "keptAdo", args: ["targetDate", "1", "2"])).contains("1"))
    }

    @Test func aDescriptionShowsAsPlainText() {
        #expect(JiraText.display("description", "<p>a &lt; b</p><ul><li>x</li></ul>") == "a < b x")
        #expect(JiraText.display("title", "<p>kept</p>") == "<p>kept</p>")
    }

    @Test func datesHoursAndPriorityReadAsWords() {
        #expect(JiraText.display("completedWork", "3.5") == "3,5 giờ")
        #expect(JiraText.display("priority", "1") == "P1")
        #expect(JiraText.display("targetDate", "2020-02-03").contains("2020"))
        #expect(JiraText.display("targetDate", "soon") == "soon")
        #expect(JiraText.display("remainingWork", "") == "")
    }

    @Test func aRowLeadsWithTheChangeThatMovesTheWork() {
        func changed(_ names: String...) -> String? {
            var t = ticket("A-1")
            t.changes = names.map { JiraFieldDiff(name: $0, from: "a", to: "b") }
            return JiraText.headline(t)?.name
        }
        #expect(changed("description", "targetDate", "state") == "state")
        #expect(changed("description", "targetDate") == "targetDate")
        #expect(changed("description") == "description")
        #expect(changed() == nil)
    }

    @Test func aRunIsSummedUpAndLostCommentsAreCounted() {
        var failed = ticket("A-1"); failed.outcome = .failed
        var held = ticket("A-2"); held.outcome = .skipped
        #expect(JiraText.summary([ticket("A-3"), failed, held]) == "1 cập nhật · 1 giữ nguyên · 1 hỏng")
        var late = ticket("A-4"); late.notes = [JiraNote(code: "commentsFailed", args: ["2"])]
        #expect(JiraText.failedComments(late) == 2)
        #expect(JiraText.failedComments(held) == 0)
    }

    @Test func aRejectedTokenHidesTheEnglishDetailButAPathStays() {
        #expect(JiraText.failure(.adoUnauthorized, "Azure DevOps rejected the token") == HostErrors.text(JiraErrorKind.adoUnauthorized))
        #expect(JiraText.failure(.areaMissing, "KAI\\Gone").hasSuffix("KAI\\Gone"))
        #expect(JiraText.fixedInSettings(.areaMissing) && !JiraText.fixedInSettings(.adoNetwork))
    }

    @Test func fieldIdsAreNeverShownRaw() {
        for id in ["type", "title", "state", "priority", "iteration", "description", "startDate",
                   "targetDate", "originalEstimate", "remainingWork", "completedWork", "parent"] {
            #expect(JiraText.field(id) != id)
        }
    }

    private func ticket(_ key: String, parent: String? = nil) -> JiraTicket {
        JiraTicket(key: "\(key) - 1", jiraKey: key, title: key, outcome: .updated, workItemType: "Task",
                   adoId: nil, parentKey: parent, error: nil, detail: nil, changes: [], notes: [], calls: [])
    }

    @Test func subTasksListUnderTheirParentAndAnAbsentParentGetsAHeader() {
        let lines = JiraText.grouped([ticket("C-1", parent: "P-1"), ticket("P-1"), ticket("X-1", parent: "GONE-9"), ticket("C-2", parent: "P-1")])
        let shape = lines.map { l -> String in
            switch l {
            case .ticket(let t, let indented): (indented ? "  " : "") + t.jiraKey
            case .orphanParent(let k): "[\(k)]"
            }
        }
        #expect(shape == ["P-1", "  C-1", "  C-2", "[GONE-9]", "  X-1"])
    }

    @Test func anAdoFailureIsNeverWordedAsAJiraOne() {
        #expect(HostErrors.text(JiraErrorKind.adoUnauthorized).contains("ADO"))
        #expect(!HostErrors.text(JiraErrorKind.adoUnauthorized).contains("Jira"))
        let missing = HostFfiError.jira(kind: .areaMissing, detail: "KAI\\Gone")
        #expect(HostErrors.text(missing, jira: true).hasSuffix("KAI\\Gone"))
    }

    @Test func weeksSinceAnchorAdvanceTheSprint() {
        let day = { (s: String) -> Date in
            let f = DateFormatter(); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
            return f.date(from: s)!
        }
        #expect(currentSprintPath(root: "T\\W", anchorSprint: 91, anchorDate: "2026-12-18", now: day("2026-12-19")) == "T\\W\\Sprint 91")
        #expect(currentSprintPath(root: "T\\W", anchorSprint: 91, anchorDate: "2026-12-18", now: day("2026-12-21")) == "T\\W\\Sprint 92")
    }
}
#endif
