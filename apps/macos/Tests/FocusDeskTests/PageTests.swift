#if os(macOS)
import Testing
@testable import FocusDesk

@Suite("Đường vào từng trang")
struct PageTests {
    @Test func everyPageIsBehindASidebarRow() {
        #expect(Page.sidebar == [.today, .sources, .settings])
        for page in Page.allCases {
            #expect(Page.sidebar.contains(page.home), "\(page) has no way in")
            #expect(page.home.siblings.contains(page))
        }
        for row in Page.sidebar { #expect(row.home == row) }
    }

    @Test func pagesSitWhereADR0043PutsThem() {
        #expect(Page.today.siblings == [.today, .week, .tasks])
        #expect(Page.sources.siblings == [.sources, .jira])
        #expect(Set(Page.settings.siblings) == [.settings, .areas, .stats, .sounds, .devices, .activity])
    }

    // Agents open pages by these names (docs/agent.md), and FOCUS_PAGE takes them too.
    @Test func pageNamesStay() {
        #expect(Set(Page.allCases.map(\.rawValue)) == ["today", "week", "tasks", "areas", "stats", "sounds", "sources", "devices", "jira", "activity", "settings"])
    }
}
#endif
