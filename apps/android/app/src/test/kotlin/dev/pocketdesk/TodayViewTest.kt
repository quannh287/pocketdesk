package dev.pocketdesk

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rules live in the core; this checks that the phone reads what the core writes. */
class TodayViewTest {
    private val file = JSONObject(javaClass.getResource("/today.json")!!.readText())
    private fun case(name: String) = file.getJSONArray("cases").let { a -> (0 until a.length()).map(a::getJSONObject).first { it.getString("name") == name } }
    private fun view(name: String) = TodayView.parse(case(name).getJSONObject("expect").toString())

    @Test fun readsEveryCaseOfTheSharedVector() {
        val cases = file.getJSONArray("cases")
        for (i in 0 until cases.length()) TodayView.parse(cases.getJSONObject(i).getJSONObject("expect").toString())
    }

    @Test fun readsTodayAndKeepsNullsNull() {
        val v = view("after hours, what is left at the office")
        assertEquals("home", v.place)
        assertEquals(listOf(4, 2), v.left)
        assertEquals("2026-12-21", v.habits.getValue(4).owed)
        assertNull(v.habits.getValue(5).owed)
        assertNull(view("both places").place)
        assertNull(view("no workdays, over new year").nextSwitch)
    }

    @Test fun aProjectSessionListsItsOwnWork() {
        val case = case("a session on a whole project")
        val state = JSONObject(file.getJSONObject("base").toString())
        case.getJSONObject("state").let { s -> s.keys().forEach { state.put(it, s.get(it)) } }
        val v = view("a session on a whole project")
        assertEquals(listOf(Project(1, 30)), v.projects)
        val f = FocusState.parse(state.toString()).copy(view = v)
        assertEquals("KAI", f.project?.name)
        assertEquals(listOf(2, 4), f.focusTasks.map { it.id }.sorted())
        assertEquals(listOf(4, 6), FocusState.parse(state.put("currentArea", 5).toString()).focusTasks.map { it.id }.sorted())
    }

    @Test fun cutsTheWeekDownToOneDay() {
        val v = view("both places")
        assertEquals(listOf(Lane(1, listOf(4)), Lane(2, listOf(6)), Lane(0, listOf(7))), v.weekLanes("2026-12-22"))
        assertEquals(listOf(Lane(0, listOf(5))), v.weekLanes(null))
        assertEquals(3, v.count("2026-12-22"))
        assertTrue(v.weekLanes("2027-01-01").isEmpty())
    }

    @Test fun readsAreasHabitsAndPlansFromASnapshot() {
        val state = JSONObject(file.getJSONObject("base").toString())
        val case = case("both places").getJSONObject("state")
        case.keys().forEach { state.put(it, case.get(it)) }
        val f = FocusState.parse(state.put("currentHabit", 5).toString())
        assertEquals(Habit("count", 2, "bài"), f.habit?.habit)
        assertEquals("2026-12-23", f.byId.getValue(3).plannedOn)
        assertNull(f.byId.getValue(2).plannedOn)
        assertTrue(f.areas.first { it.id == 3 }.paused)
        assertEquals(1, f.taskAreas[2])
        state.remove("currentHabit")
        val project = FocusState.parse(state.put("currentArea", 1).put("currentId", JSONObject.NULL).toString())
        assertNull(project.habit)
        assertEquals(1, project.clockArea?.id)
        assertNull(FocusState.parse(state.put("currentId", 2).toString()).clockArea)
    }

    @Test fun readsASnapshotFromBeforeAreas() {
        val f = FocusState.parse("""{"tasks":[{"id":1,"title":"a"}]}""")
        assertTrue(f.areas.isEmpty())
        assertNull(f.currentHabit)
        assertNull(f.byId.getValue(1).area)
    }
}
