import Foundation
import Testing
@testable import FocusDesk

/// Answers canned JSON per URL so the sync can be driven without ADO.
final class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var routes: [(match: String, json: String)] = []
    nonisolated(unsafe) static var requested: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Stub.requested.append(url)
        let json = Stub.routes.first { url.contains($0.match) }?.json ?? "{}"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func client() -> ADOClient {
    let c = URLSessionConfiguration.ephemeral
    c.protocolClasses = [Stub.self]
    var client = ADOClient(config: ADOConfig(org: "o", project: "p", team: "", pat: "x"))
    client.session = URLSession(configuration: c)
    return client
}

private func item(_ id: Int, _ title: String, state: String = "New", priority: Int = 2, parent: Int? = nil) -> String {
    """
    {"id":\(id),"fields":{"System.Title":"\(title)","System.WorkItemType":"Task","System.State":"\(state)",
    "System.IterationPath":"KAI\\\\Sprint 42","Microsoft.VSTS.Common.Priority":\(priority)
    \(parent.map { ",\"System.Parent\":\($0)" } ?? "")}}
    """
}

// the stub's routes are static, so these must not run side by side
@Suite(.serialized)
struct SyncTests {
@Test func syncFetchesMissingParentsAndSortsActiveFirst() async throws {
    Stub.requested = []
    Stub.routes = [
        ("wiql", #"{"workItems":[{"id":10},{"id":11}]}"#),
        ("ids=10,11", #"{"value":[\#(item(10, "new one", parent: 99)),\#(item(11, "active", state: "Active", priority: 3, parent: 99))]}"#),
        ("ids=99", #"{"value":[\#(item(99, "parent PBI"))]}"#),
    ]
    let tasks = try await client().myTasks()

    #expect(tasks.map(\.id) == [11, 10, 99])  // active first, then priority, then id
    #expect(tasks.first { $0.id == 99 }?.title == "parent PBI")  // a parent outside @Me is pulled in for grouping
    #expect(tasks.first { $0.id == 10 }?.parentId == 99)
    #expect(Stub.requested.filter { $0.contains("ids=") }.count == 2)
}

@Test func syncSkipsTheParentCallWhenEveryParentIsAlreadyLoaded() async throws {
    Stub.requested = []
    Stub.routes = [
        ("wiql", #"{"workItems":[{"id":10},{"id":99}]}"#),
        ("ids=10,99", #"{"value":[\#(item(10, "child", parent: 99)),\#(item(99, "parent"))]}"#),
    ]
    let tasks = try await client().myTasks()

    #expect(tasks.count == 2)
    #expect(Stub.requested.filter { $0.contains("ids=") }.count == 1)
}
}

@Suite("Tìm task")
struct FuzzySearchTests {
    private func task(_ id: Int, _ title: String, parent: Int? = nil) -> PTask {
        PTask(id: id, title: title, type: "Task", state: "New", priority: 2, parentId: parent, rev: 1, notes: nil, estimate: nil, completedWork: nil)
    }

    @Test func matchesSubstringIgnoringCaseAndDiacritics() {
        #expect(searchMatch("[GAL] Activities", "ACTI"))
        #expect(!searchMatch("[GAL] Activities", "gact"))
        #expect(searchMatch("Sửa đăng nhập", "dang nhap"))
        #expect(!searchMatch("[GAL] Activities", "zz"))
        #expect(searchMatch("bất kỳ", ""))
    }

    @Test func rootStaysWhenOnlyAChildMatches() {
        var f = FocusSnapshot.empty
        f.tasks = [task(1, "Sprint PBI"), task(2, "Viết test", parent: 1), task(3, "Khác")]
        #expect(f.roots(matching: "test").map(\.id) == [1])
        #expect(f.roots(matching: "#3").map(\.id) == [3])
        #expect(f.roots(matching: "zzz").isEmpty)
    }
}

@Suite("Quá giờ")
struct OvertimeTests {
    /// Started 26 minutes ago, still in the round: the clock counts up past 25:00.
    private var running: FocusSnapshot {
        var f = FocusSnapshot.empty
        f.isFocusing = true
        f.isRunning = true
        f.overtime = true
        f.startedAt = 0
        return f
    }

    @Test func clockCountsUpFromTheRoundEnd() {
        #expect(running.clockText(now: 26 * 60_000) == "+01:00")
        #expect(running.clockText(now: 25 * 60_000) == "+00:00")
        #expect(running.phaseLabel == "Pomodoro · quá giờ")
    }

    @Test func aNormalRoundStillCountsDown() {
        var f = FocusSnapshot.empty
        f.isFocusing = true
        f.isRunning = true
        f.endsAt = 25 * 60_000
        #expect(f.clockText(now: 24 * 60_000) == "01:00")
        #expect(f.phaseLabel == "Pomodoro · vòng 1/4")
    }
}
