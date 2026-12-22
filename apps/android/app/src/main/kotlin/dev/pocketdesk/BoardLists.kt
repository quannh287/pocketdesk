package dev.pocketdesk

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringArrayResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import java.time.LocalDate

/** "T4 23/12". */
@Composable
fun shortDay(day: String): String {
    val d = LocalDate.parse(day)
    return stringResource(R.string.date_short, stringArrayResource(R.array.weekdays_short)[d.dayOfWeek.value - 1], d.dayOfMonth, d.monthValue)
}

@Composable
fun Habit.amount(n: Int): String = when {
    !isCount -> stringResource(R.string.habit_minutes, n)
    noun != null -> stringResource(R.string.habit_count, n, noun)
    else -> stringResource(R.string.habit_times, n)
}

/** What a row can do; the screen owns the snackbar and the sheets behind these. */
class RowActions(val complete: (PTask) -> Unit, val defer: (PTask) -> Unit, val edit: (PTask) -> Unit, val toggle: (PTask) -> Unit)

/** Today: the session, then what is queued, area by area (ADR 0030). */
fun LazyListScope.todayItems(f: FocusState, hidden: Set<Int>, act: RowActions, vm: PocketCore, opened: List<Int>, open: (Int) -> Unit, deferLeft: () -> Unit) {
    val v = f.view
    if (v.hidden > 0) item(key = "hidden", contentType = "note") {
        Row(Modifier.animateItem().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.today_hidden, v.hidden), style = t(12f, color = C.fg2))
            TextButton({ vm.pickPlace("all") }, Modifier.tid("today.hidden.show", stringResource(R.string.today_hidden_show))) {
                Text(stringResource(R.string.today_hidden_show), style = t(12f, FontWeight.SemiBold, C.accent))
            }
        }
    }
    if (v.left.isNotEmpty()) item(key = "officeOver", contentType = "note") {
        Row(Modifier.animateItem().tid("today.officeOver").fillMaxWidth().padding(vertical = 4.dp).clip(RoundedCornerShape(12.dp)).background(C.raise).padding(start = 12.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(painterResource(R.drawable.ic_bedtime), null, Modifier.size(18.dp), tint = C.accent)
            Text(stringResource(R.string.today_office_over, v.left.size), style = t(12f), modifier = Modifier.weight(1f))
            val label = stringResource(R.string.today_office_defer, shortDay(v.nextWorkday))
            TextButton(deferLeft, Modifier.tid("today.officeOver.defer", label)) { Text(label, style = t(12f, FontWeight.SemiBold, C.accent)) }
        }
    }
    val doing = v.doing.mapNotNull { f.byId[it] }.filter { it.id !in hidden }
    item(key = "doing", contentType = "lane") {
        LaneHeader(stringResource(R.string.today_doing, doing.size, TodayView.DOING_LIMIT), if (doing.size > TodayView.DOING_LIMIT) stringResource(R.string.today_doing_over) else null, C.accent)
    }
    if (doing.isEmpty()) item(key = "doingEmpty", contentType = "note") { Note(stringResource(if (v.projects.isEmpty()) R.string.today_doing_empty else R.string.today_doing_empty_projects)) }
    taskItems(doing, f, act)
    if (doing.isNotEmpty()) item(key = "hint", contentType = "note") { Note(stringResource(R.string.tasks_hint_start), "tasks.hint") }

    val laneTasks = v.lanes.associate { l -> l.area to l.tasks.mapNotNull { f.byId[it] }.filter { it.id !in hidden } }
    fun project(id: Int, looseMin: Int) {
        val tasks = laneTasks[id].orEmpty()
        item(key = "project$id", contentType = "project") { ProjectRow(f.areas.firstOrNull { it.id == id }, tasks, looseMin, id in opened, f, vm) { open(id) } }
        if (id in opened) taskItems(tasks, f, act)
    }
    if (v.projects.isNotEmpty()) item(key = "projects", contentType = "lane") { LaneHeader(stringResource(R.string.today_projects), null) }
    v.projects.forEach { project(it.area, it.looseMin) }
    val folds = v.projects.isNotEmpty()
    if (folds && laneTasks[0].orEmpty().isNotEmpty()) project(0, 0)

    val shown = v.projects.mapTo(HashSet()) { it.area }.also { if (folds) it += 0 }
    for (lane in v.lanes) {
        if (lane.area in shown) continue
        val tasks = laneTasks.getValue(lane.area)
        val area = f.areas.firstOrNull { it.id == lane.area }
        val day = v.habits[lane.area]?.takeIf { it.due }
        if (tasks.isEmpty() && day == null) continue
        item(key = "lane${lane.area}", contentType = "lane") {
            val name = area?.name ?: stringResource(if (f.areas.isEmpty()) R.string.today_queue else R.string.today_no_area)
            LaneHeader(name, if (day != null) stringResource(R.string.habit_week, day.score, day.planned) else tasks.size.toString())
        }
        if (area?.habit != null && day != null) item(key = "habit${lane.area}", contentType = "habit") { HabitRow(area, area.habit, day, v.today, vm) }
        taskItems(tasks, f, act)
    }
    val undated = v.undated.mapNotNull { f.byId[it] }.filter { it.id !in hidden }
    if (undated.isNotEmpty()) {
        item(key = "undated", contentType = "lane") { LaneHeader(stringResource(R.string.today_undated), undated.size.toString()) }
        taskItems(undated, f, act)
    }
    if (v.lanes.isEmpty() && undated.isEmpty() && !folds) item(key = "queueEmpty", contentType = "note") { Note(stringResource(R.string.today_empty)) }
}

/** One day of the week, or the tasks with no day when [day] is null. */
fun LazyListScope.weekItems(f: FocusState, day: String?, hidden: Set<Int>, act: RowActions) {
    val lanes = f.view.weekLanes(day)
    for (lane in lanes) {
        val tasks = lane.tasks.mapNotNull { f.byId[it] }.filter { it.id !in hidden }
        if (tasks.isEmpty()) continue
        // Without areas there is one lane, and naming it says nothing.
        if (f.areas.isNotEmpty()) item(key = "lane${lane.area}", contentType = "lane") {
            LaneHeader(f.areas.firstOrNull { it.id == lane.area }?.name ?: stringResource(R.string.today_no_area), tasks.size.toString())
        }
        taskItems(tasks, f, act)
    }
    if (lanes.isEmpty()) item(key = "weekEmpty", contentType = "note") { Note(stringResource(R.string.week_empty)) }
}

private fun LazyListScope.taskItems(tasks: List<PTask>, f: FocusState, act: RowActions) {
    for (task in tasks) item(key = task.id, contentType = "task") { SwipeRow(task, f, act) { TaskRow(task, f, act) } }
}

@Composable
fun LazyItemScope.SwipeRow(task: PTask, f: FocusState, act: RowActions, content: @Composable () -> Unit) {
    val to = f.view.deferTo[task.id]
    Swipe({ act.complete(task) }, to?.let { { act.defer(task) } }, to?.let { shortDay(it) }, Modifier.animateItem(), content)
}

@Composable
private fun LaneHeader(name: String, trailing: String?, color: androidx.compose.ui.graphics.Color = C.fg2) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp).padding(top = 14.dp, bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(name, style = t(12f, FontWeight.Medium, C.fg2), maxLines = 1, modifier = Modifier.weight(1f))
        trailing?.let { Text(it, style = t(11f, color = color)) }
    }
}

@Composable
private fun Note(text: String, id: String? = null) =
    Text(text, style = t(12f, color = C.fg2), modifier = (if (id == null) Modifier else Modifier.tid(id)).padding(horizontal = 10.dp, vertical = 6.dp))

/** Dashed until the task is in the session: a solid empty circle means "mark done", as on a habit. */
@Composable
fun DoingMark(value: CheckValue) {
    if (value == CheckValue.Mixed) return Check(value)
    val on = value == CheckValue.On
    val color = if (on) C.accent else C.fg2
    Box(Modifier.size(18.dp).drawBehind {
        val w = 1.5.dp.toPx()
        val r = size.minDimension / 2 - w / 2
        val dash = (2 * Math.PI * r / 16).toFloat()
        drawCircle(color, r, style = Stroke(w, pathEffect = if (on) null else PathEffect.dashPathEffect(floatArrayOf(dash, dash))))
        if (on) drawCircle(color, r * 0.5f)
    })
}

/** One project on Today: how much waits, and a clock for all of it (ADR 0034). A null [area] holds the tasks in none. */
@Composable
private fun LazyItemScope.ProjectRow(area: Area?, tasks: List<PTask>, looseMin: Int, open: Boolean, f: FocusState, vm: PocketCore, toggle: () -> Unit) {
    val id = area?.id ?: 0
    val late = tasks.count { task -> f.view.days[task.id]?.let { it < f.view.today } == true }
    val turn by animateFloatAsState(if (open) 0f else -90f, label = "chevron")
    Row(Modifier.animateItem().fillMaxWidth().padding(end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).tid("project.$id", area?.name ?: stringResource(R.string.today_no_area), if (open) "open" else "closed")
                .clip(RoundedCornerShape(12.dp))
                .clickable(enabled = tasks.isNotEmpty(), onClickLabel = stringResource(if (open) R.string.project_close else R.string.project_open), onClick = toggle)
                .padding(vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
                if (tasks.isNotEmpty()) Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.size(20.dp).rotate(turn), tint = C.fg2)
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(area?.name ?: stringResource(R.string.today_no_area), style = t(14f, FontWeight.Medium), maxLines = 1)
                @OptIn(ExperimentalLayoutApi::class)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(if (tasks.isEmpty()) stringResource(R.string.project_nothing) else stringResource(R.string.project_waiting, tasks.size), style = t(12f, color = C.fg2))
                    if (late > 0) Text(stringResource(R.string.project_late, late), style = t(12f, color = C.accent))
                    if (looseMin > 0) Text(stringResource(R.string.project_loose, looseMin), style = t(12f, color = C.fg2))
                }
            }
        }
        if (area != null) Pill(stringResource(R.string.habit_focus), "project.$id.focus", label = stringResource(R.string.project_focus_a11y, area.name), icon = R.drawable.ic_play_arrow) {
            // As for tasks: the mode of the last session must not decide this one (ADR 0015).
            vm.send("selectMode", mapOf("mode" to "pomodoro"))
            vm.startArea(area.id)
        }
    }
}

/** Today's session of a habit: how far along, and the ways to move it on (ADR 0031). */
@Composable
private fun HabitRow(area: Area, habit: Habit, day: HabitToday, today: String, vm: PocketCore) {
    fun log(on: String, vararg fields: Pair<String, Any?>) = vm.send("logHabit", mapOf("areaId" to area.id, "day" to on, *fields))
    val mark = stringResource(if (day.done) R.string.habit_unmark else R.string.habit_mark)
    val target = habit.amount(habit.target)
    Row(Modifier.fillMaxWidth().padding(end = 8.dp)) {
        IconButton({ log(today, "done" to !day.done) }, Modifier.tid("habit.${area.id}.done", mark, if (day.done) "done" else "not done")) {
            if (day.done) Check(CheckValue.On) else Check(CheckValue.Off)
        }
        Column(Modifier.weight(1f).padding(top = 14.dp)) {
            Text(
                when {
                    day.done -> stringResource(R.string.habit_done)
                    day.got > 0 -> stringResource(R.string.habit_progress, day.got, target)
                    day.owed != null -> stringResource(R.string.habit_owed, stringArrayResource(R.array.weekdays_long)[LocalDate.parse(day.owed).dayOfWeek.value - 1], target)
                    else -> stringResource(R.string.habit_today, target)
                },
                style = t(14f, FontWeight.Medium), modifier = Modifier.tid("habit.${area.id}.status"),
            )
            @OptIn(ExperimentalLayoutApi::class)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (day.owed != null && !day.done) Pill(stringResource(R.string.habit_skip), "habit.${area.id}.skip") { log(day.owed, "skip" to true) }
                if (habit.isCount) {
                    if (day.got > 0) Pill(stringResource(R.string.habit_less), "habit.${area.id}.less", label = stringResource(R.string.habit_less_a11y)) { log(today, "add" to -1) }
                    Pill(stringResource(R.string.habit_add, habit.amount(1)), "habit.${area.id}.add") { log(today, "add" to 1) }
                }
                if (!day.done) Pill(stringResource(R.string.habit_focus), "habit.${area.id}.focus", icon = R.drawable.ic_play_arrow) {
                    // As for tasks: the mode of the last session must not decide this one (ADR 0015).
                    vm.send("selectMode", mapOf("mode" to "pomodoro"))
                    vm.send("startHabit", mapOf("areaId" to area.id, "day" to today))
                }
            }
        }
    }
}

/** `all`, `office` or `home`; what is shown follows the office hours until one is picked. */
@Composable
fun PlaceChips(f: FocusState, vm: PocketCore) {
    Row(Modifier.padding(horizontal = 20.dp).padding(bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        listOf("all" to R.string.today_place_all, "office" to R.string.today_place_office, "home" to R.string.today_place_home).forEach { (key, res) ->
            DayChip(stringResource(res), "today.place.$key", (f.view.place ?: "all") == key) { vm.pickPlace(key) }
        }
    }
}

@Composable
private fun DayChip(label: String, id: String, on: Boolean, pick: () -> Unit) = FilterChip(
    on, pick, { Text(label, style = t(13f, FontWeight.Medium, if (on) C.onAccent else C.fg2)) },
    Modifier.tid(id, label, if (on) "selected" else "not selected"), shape = CircleShape,
    colors = FilterChipDefaults.filterChipColors(containerColor = C.raise, selectedContainerColor = C.accent),
    border = null,
)

/** Which part of the plan the Week tab shows. */
const val WEEK_ALL = "all"
const val WEEK_UNDATED = "none"

@Composable
fun WeekPicker(f: FocusState, monday: LocalDate, picked: String, pick: (String) -> Unit, turn: (Long) -> Unit) {
    val short = stringArrayResource(R.array.weekdays_short)
    Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 4.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            for (i in 0L..6L) {
                val date = monday.plusDays(i)
                val day = date.toString()
                val on = day == picked
                val n = f.view.count(day)
                Column(
                    Modifier.weight(1f).tid("week.day.${i + 1}", stringResource(R.string.week_day_a11y, shortDay(day), n), if (on) "selected" else "not selected")
                        .clip(RoundedCornerShape(12.dp)).background(if (on) C.accent else C.graphite).clickable { pick(day) }.padding(vertical = 7.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    val soft = if (on) C.onAccent else C.fg2
                    Text(short[i.toInt()], style = t(11f, color = soft))
                    Text(date.dayOfMonth.toString(), style = t(15f, FontWeight.Medium, if (on) C.onAccent else if (day == f.view.today) C.accent else C.fg))
                    Text(if (n > 0) n.toString() else "", style = t(11f, color = soft), textAlign = TextAlign.Center)
                }
            }
        }
        Row(Modifier.padding(start = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            DayChip(stringResource(R.string.week_undated, f.view.count(null)), "week.undated", picked == WEEK_UNDATED) { pick(WEEK_UNDATED) }
            DayChip(stringResource(R.string.week_all), "week.all", picked == WEEK_ALL) { pick(WEEK_ALL) }
            Spacer(Modifier.weight(1f))
            IconButton({ turn(-1) }, Modifier.tid("week.previous", stringResource(R.string.week_previous))) { Icon(painterResource(R.drawable.ic_chevron_left), null, tint = C.fg2) }
            IconButton({ turn(1) }, Modifier.tid("week.next", stringResource(R.string.week_next))) { Icon(painterResource(R.drawable.ic_chevron_right), null, tint = C.fg2) }
        }
    }
}
