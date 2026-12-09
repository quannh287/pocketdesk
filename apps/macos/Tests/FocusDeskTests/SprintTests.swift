import Testing
@testable import FocusDesk

private func task(_ id: Int, _ state: String, est: Double?, worked: Double = 0, it: String? = "KAI\\Sprint 24") -> PTask {
    PTask(id: id, title: "t\(id)", type: "Task", state: state, priority: 2, parentId: nil, estimate: est, completedWork: worked, iteration: it)
}

@Test func sprintWeighsProgressByEstimate() {
    var f = FocusSnapshot.empty
    f.tasks = [task(1, "Done", est: 3), task(2, "Active", est: 1, worked: 0.25), task(3, "New", est: nil), task(4, "New", est: 5, it: "KAI\\Sprint 25")]
    let s = f.sprint
    #expect(s?.name == "Sprint 24")
    #expect(s?.done == 1 && s?.total == 3)
    #expect(s?.hoursLeft == 0.75)
    #expect(s?.fraction == 0.75)
}

@Test func sprintFallsBackToCountWithoutEstimates() {
    var f = FocusSnapshot.empty
    f.tasks = [task(1, "Done", est: nil), task(2, "New", est: nil)]
    #expect(f.sprint?.fraction == 0.5)
}

@Test func sprintFollowsCurrentTaskAndCoversWholeListWithoutIteration() {
    var f = FocusSnapshot.empty
    f.tasks = [task(1, "New", est: 1), task(2, "New", est: 1, it: "KAI\\Sprint 25"), task(3, "New", est: 1)]
    f.currentId = 2
    #expect(f.sprint?.name == "Sprint 25" && f.sprint?.total == 1)
    f.tasks = [task(1, "New", est: 1, it: nil), task(2, "Done", est: 1, it: nil)]
    #expect(f.sprint?.name == "" && f.sprint?.total == 2 && f.sprint?.done == 1)
    f.tasks = []
    #expect(f.sprint == nil)
}

@Test func typedSprintNameOnlyNamesListsWithoutIteration() {
    var f = FocusSnapshot.empty
    f.sprintName = "Sprint 9"
    f.tasks = [task(1, "New", est: 1, it: nil)]
    #expect(f.sprint?.name == "Sprint 9" && !f.hasIteration)
    f.tasks = [task(1, "New", est: 1)]
    #expect(f.sprint?.name == "Sprint 24" && f.hasIteration)
}

@Test func sprintHoursUseDecimalComma() {
    #expect(SprintStrip.hours(13.5) == "13,5")
    #expect(SprintStrip.hours(9) == "9")
}
