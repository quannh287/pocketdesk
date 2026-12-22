package dev.pocketdesk

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringArrayResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

private enum class Tab { Today, Week }

/** Portrait: Today and Week over one list (ADR 0032); a search looks through every task from either. */
@Composable
fun TasksScreen(vm: PocketCore, openSettings: () -> Unit) {
    val f by vm.focus.collectAsState()
    val link by vm.link.collectAsState()
    val source by vm.source.collectAsState()
    var tab by rememberSaveable { mutableStateOf(Tab.Today) }
    // null is today, so a phone left open overnight moves on with the date.
    var picked by rememberSaveable { mutableStateOf<String?>(null) }
    var weeks by rememberSaveable { mutableLongStateOf(0L) }
    /** Projects shown task by task on Today; the rest are one row each. */
    var opened by rememberSaveable { mutableStateOf(listOf<Int>()) }
    var collapsed by remember { mutableStateOf(setOf<Int>()) }
    var showsDone by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<PTask?>(null) }
    var creating by remember { mutableStateOf(false) }
    var hidden by remember { mutableStateOf(setOf<Int>()) }
    var query by remember { mutableStateOf("") }
    val snack = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val ctx = LocalContext.current
    val canSend = source == Source.Phone || link == Link.Connected
    val shortDays = stringArrayResource(R.array.weekdays_short)
    fun dayText(day: String) = LocalDate.parse(day).let { ctx.getString(R.string.date_short, shortDays[it.dayOfWeek.value - 1], it.dayOfMonth, it.monthValue) }

    val lifecycle = LocalLifecycleOwner.current
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) { vm.refreshView(); delay(60_000 - System.currentTimeMillis() % 60_000) }
        }
    }

    val today = f.view.today.ifEmpty { LocalDate.now().toString() }
    val monday = LocalDate.parse(today).let { it.minusDays(it.dayOfWeek.value - 1L) }.plusWeeks(weeks)
    val day = picked ?: today

    fun offerUndo(text: String, changes: List<Undo>) {
        if (changes.isEmpty()) return
        // Snackbars queue up; the last swipe is the one worth undoing.
        snack.currentSnackbarData?.dismiss()
        scope.launch {
            if (snack.showSnackbar(text, ctx.getString(R.string.tasks_undo), duration = SnackbarDuration.Short) == SnackbarResult.ActionPerformed) vm.undo(changes)
        }
    }

    // The Mac asks its owner before deleting (ADR 0008); the phone's own list offers Undo instead of a dialog (ADR 0010).
    fun delete(task: PTask) {
        val args = mapOf("taskId" to task.id, "rev" to task.rev)
        if (source == Source.Mac) return vm.send("deleteTask", args)
        hidden = hidden + task.id
        scope.launch {
            val r = snack.showSnackbar(ctx.getString(R.string.tasks_deleted, task.title), ctx.getString(R.string.tasks_undo), duration = SnackbarDuration.Short)
            if (r != SnackbarResult.ActionPerformed) vm.send("deleteTask", args)
            hidden = hidden - task.id
        }
    }

    val act = RowActions(
        complete = { task -> vm.complete(task)?.let { offerUndo(ctx.getString(R.string.task_completed, task.title), listOf(it)) } },
        defer = { task -> f.view.deferTo[task.id]?.let { to -> offerUndo(ctx.getString(R.string.task_deferred, dayText(to)), vm.defer(mapOf(task.id to to))) } },
        edit = { editing = it },
        toggle = { vm.send("toggleSelected", mapOf("taskId" to it.id)) },
    )
    fun deferLeft() {
        val to = f.view.nextWorkday
        val changes = vm.defer(f.view.left.associateWith { to })
        offerUndo(ctx.getString(R.string.tasks_deferred_count, changes.size, dayText(to)), changes)
    }

    Column(Modifier.fillMaxSize().background(C.graphite)) {
    Box(Modifier.weight(1f)) {
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        if (source == Source.Mac) LinkBanner(link)
        // The title says nothing while you are typing, so the field takes its place instead of its own row.
        var searching by remember { mutableStateOf(false) }
        AnimatedContent(
            searching, Modifier.padding(start = 20.dp, end = 12.dp).padding(top = 14.dp, bottom = 6.dp),
            transitionSpec = { fadeThrough() }, label = "titleOrSearch",
        ) { onSearch ->
            if (onSearch) {
                SearchField(query, { query = it }) { searching = false; query = "" }
            } else {
                Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(if (tab == Tab.Today) R.string.today_title else R.string.week_title), style = t(24f, FontWeight.SemiBold), maxLines = 1, modifier = Modifier.tid("tasks.title"))
                        val name = stringResource(if (source == Source.Phone) R.string.source_phone else R.string.source_mac)
                        val date = if (tab == Tab.Today) LocalDate.parse(today).let { stringResource(R.string.date_long, stringArrayResource(R.array.weekdays_long)[it.dayOfWeek.value - 1], it.dayOfMonth, it.monthValue) }
                            else monday.plusDays(6).let { stringResource(R.string.date_range, monday.dayOfMonth, monday.monthValue, it.dayOfMonth, it.monthValue) }
                        Row(
                            Modifier.tid("tasks.source", stringResource(R.string.data_source), "source=${source.name},link=${link.name}").clip(CircleShape).clickable(onClick = openSettings).padding(vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Box(Modifier.size(7.dp).clip(CircleShape).background(if (canSend) C.positive else C.accent))
                            Text(stringResource(R.string.source_and_date, name, date), style = t(12f, color = C.fg2), maxLines = 1)
                        }
                    }
                    HeaderButton(R.drawable.ic_search, "tasks.search.open", stringResource(R.string.tasks_search)) { searching = true }
                    HeaderButton(R.drawable.ic_add, "tasks.add", stringResource(R.string.edit_add_title)) { creating = true }
                    HeaderButton(R.drawable.ic_settings, "tasks.settings", stringResource(R.string.settings), openSettings)
                }
            }
        }
        BackHandler(searching) { searching = false; query = "" }

        val finding = query.isNotBlank()
        // No areas means nothing to filter by place: the phone's own list, or a Mac from before ADR 0030.
        if (!finding && tab == Tab.Today && f.areas.isNotEmpty()) PlaceChips(f, vm)
        if (!finding && tab == Tab.Week) WeekPicker(f, monday, day, { picked = it.takeIf { d -> d != today } }) { by ->
            val from = runCatching { LocalDate.parse(day) }.getOrNull()
            weeks += by
            picked = (from?.plusWeeks(by) ?: monday.plusWeeks(by)).toString().takeIf { it != today }
        }

        // Its own state per list, so Week does not open scrolled to where Today was.
        val listState = key(tab, day, finding) { rememberLazyListState() }
        LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 12.dp).scrollbar(listState), state = listState, contentPadding = PaddingValues(bottom = 88.dp)) {
            when {
                f.tasks.isEmpty() && f.areas.isEmpty() -> item(key = "empty", contentType = "empty") {
                    Box(Modifier.fillParentMaxHeight(0.6f).fillMaxWidth().tid("tasks.empty"), contentAlignment = Alignment.Center) {
                        Text(stringResource(if (canSend) R.string.tasks_empty else R.string.tasks_empty_disconnected), style = t(13f, color = C.fg2))
                    }
                }
                finding || tab == Tab.Week && day == WEEK_ALL -> treeItems(f, query, hidden, collapsed, showsDone, act, vm, { collapsed = if (it in collapsed) collapsed - it else collapsed + it }) { showsDone = !showsDone }
                tab == Tab.Week -> weekItems(f, day.takeIf { it != WEEK_UNDATED }, hidden, act)
                else -> todayItems(f, hidden, act, vm, opened, { opened = if (it in opened) opened - it else opened + it }, ::deferLeft)
            }
        }
    }
    SnackbarHost(snack, Modifier.align(Alignment.BottomCenter).padding(bottom = 72.dp)) {
        Snackbar(it, containerColor = C.fg, contentColor = C.graphite, actionColor = C.graphite)
    }
    androidx.compose.animation.AnimatedVisibility(
        f.view.doing.isNotEmpty(), Modifier.align(Alignment.BottomEnd).padding(end = 20.dp, bottom = 14.dp),
        enter = fadeIn(tween(Motion.MEDIUM)) + scaleIn(tween(Motion.MEDIUM, easing = Motion.enter)), exit = fadeOut(tween(Motion.SHORT)) + scaleOut(tween(Motion.SHORT, easing = Motion.exit)),
    ) {
        StartFab { timer ->
            vm.send("selectMode", mapOf("mode" to if (timer) "timer" else "pomodoro"))
            vm.send("startFocus")
        }
    }
    }
    NavigationBar(containerColor = C.raise, tonalElevation = 0.dp) {
        TabItem(tab == Tab.Today, R.drawable.ic_sunny, stringResource(R.string.today_title), "tab.today") { tab = Tab.Today }
        TabItem(tab == Tab.Week, R.drawable.ic_calendar_month, stringResource(R.string.week_title), "tab.week") { tab = Tab.Week }
    }
    }

    // Two levels only: a parent is an open root, and a task with children cannot move under another.
    fun parents(task: PTask?) = if (task != null && f.children(task.id).isNotEmpty()) null else f.openTasks.filter { it.parentId == null && it.id != task?.id }
    // A new task lands on the day being looked at, or it would vanish from the list it was added to.
    val newDay = if (tab == Tab.Today) today else day.takeIf { it != WEEK_ALL && it != WEEK_UNDATED }
    editing?.let { task ->
        EditSheet(task, f, null, parents(task), { editing = null }, { editing = null; delete(task) }) { fields, clearDay ->
            vm.send("editTask", fields)
            if (clearDay) vm.clearDay(task.id)
        }
    }
    if (creating) EditSheet(null, f, newDay, parents(null), { creating = false }, null) { fields, _ -> vm.send("addTask", fields) }
}

/** Every open task as the two-level tree, then the finished ones; also what a search looks through. */
private fun LazyListScope.treeItems(
    f: FocusState, query: String, hidden: Set<Int>, collapsed: Set<Int>, showsDone: Boolean, act: RowActions, vm: PocketCore, collapse: (Int) -> Unit, toggleDone: () -> Unit,
) {
    val roots = f.roots.filter { it.id !in hidden && f.matches(it, query) }
    val doneTasks = f.doneTasks.filter { it.matches(query) }
    if (roots.isEmpty() && doneTasks.isEmpty()) item(key = "nomatch", contentType = "empty") {
        Box(Modifier.fillParentMaxHeight(0.4f).fillMaxWidth().tid("tasks.nomatch"), contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.tasks_no_match), style = t(13f, color = C.fg2))
        }
    }
    for (root in roots) {
        val kids = f.children(root.id).filter { it.id !in hidden }
        if (kids.isEmpty()) item(key = root.id, contentType = "task") { SwipeRow(root, f, act) { TaskRow(root, f, act, tree = true) } }
        else {
            // No swipe to another day on a parent: its children may each have their own.
            item(key = root.id, contentType = "parent") {
                Swipe({ act.complete(root) }, null, null, Modifier.animateItem()) { ParentRow(root, kids, f, root.id !in collapsed, act, vm) { collapse(root.id) } }
            }
            if (root.id !in collapsed) for (k in kids) item(key = k.id, contentType = "task") { SwipeRow(k, f, act) { TaskRow(k, f, act, tree = true, child = true) } }
        }
    }
    if (doneTasks.isEmpty()) return
    item(key = "done", contentType = "done") {
        val turn by animateFloatAsState(if (showsDone) 0f else -90f, tween(Motion.MEDIUM, easing = Motion.enter), label = "doneChevron")
        Row(Modifier.tid("tasks.done.toggle", stringResource(R.string.tasks_done), if (showsDone) "expanded" else "collapsed").clickable(onClick = toggleDone).padding(12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.size(16.dp).graphicsLayer { rotationZ = turn }, tint = C.fg2)
            Text(stringResource(R.string.tasks_done_count, doneTasks.size).uppercase(), style = t(11f, color = C.fg2))
        }
    }
    if (showsDone) items(doneTasks.size) { i ->
        val d = doneTasks[i]
        Row(Modifier.tid("tasks.done.${d.id}", d.title).fillMaxWidth().clickable { vm.send("completeTask", mapOf("taskId" to d.id, "on" to false, "rev" to d.rev)) }.padding(10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Check(CheckValue.On)
            Text(d.title, style = t(13f, color = C.fg2).copy(textDecoration = androidx.compose.ui.text.style.TextDecoration.LineThrough))
        }
    }
}

@Composable
private fun HeaderButton(icon: Int, id: String, label: String, onClick: () -> Unit) =
    IconButton(onClick, Modifier.size(44.dp).tid(id, label)) { Icon(painterResource(icon), null, Modifier.size(22.dp), tint = C.fg2) }

@Composable
private fun RowScope.TabItem(on: Boolean, icon: Int, label: String, id: String, pick: () -> Unit) = NavigationBarItem(
    on, pick, { Icon(painterResource(icon), null) }, Modifier.tid(id, label, if (on) "selected" else "not selected"),
    label = { Text(label, style = t(12f, if (on) FontWeight.SemiBold else FontWeight.Normal, if (on) C.fg else C.fg2)) },
    colors = NavigationBarItemDefaults.colors(selectedIconColor = C.onAccent, indicatorColor = C.accent, unselectedIconColor = C.fg2),
)

@Composable
private fun SearchField(query: String, set: (String) -> Unit, close: () -> Unit) {
    val label = stringResource(R.string.tasks_search)
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    OutlinedTextField(
        query, set, Modifier.fillMaxWidth().focusRequester(focus).tid("tasks.search", label), singleLine = true, textStyle = t(14f), shape = CircleShape,
        placeholder = { Text(label, style = t(14f, color = C.fg2)) },
        leadingIcon = {
            IconButton(close, Modifier.tid("tasks.search.close", stringResource(R.string.back))) {
                Icon(painterResource(R.drawable.ic_arrow_back), null, Modifier.size(18.dp), tint = C.fg2)
            }
        },
        trailingIcon = {
            if (query.isNotEmpty()) IconButton({ set("") }, Modifier.tid("tasks.search.clear", stringResource(R.string.tasks_search_clear))) {
                Icon(painterResource(R.drawable.ic_close), null, Modifier.size(18.dp), tint = C.fg2)
            }
        },
        colors = OutlinedTextFieldDefaults.colors(
            focusedContainerColor = C.raise, unfocusedContainerColor = C.raise,
            focusedBorderColor = C.accent, unfocusedBorderColor = Color.Transparent,
        ),
    )
}

/** M3 fade-through: the outgoing half fades out, the incoming one fades and scales up from 92%. */
private fun <T> AnimatedContentTransitionScope<T>.fadeThrough() =
    (fadeIn(tween(Motion.MEDIUM, delayMillis = 60, easing = Motion.enter)) + scaleIn(tween(Motion.MEDIUM, delayMillis = 60, easing = Motion.enter), initialScale = 0.92f))
        .togetherWith(fadeOut(tween(90, easing = Motion.exit)))

/** Tap runs a 25-minute Pomodoro, long press runs the open-ended stopwatch; the label is the clock it will start. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun StartFab(start: (timer: Boolean) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val src = remember { MutableInteractionSource() }
    val pressed by src.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.96f else 1f, tween(Motion.SHORT, easing = Motion.enter), label = "fabPress")
    fun go(timer: Boolean) { haptic.performHapticFeedback(HapticFeedbackType.LongPress); start(timer) }
    Surface(
        Modifier
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .tid("tasks.start", stringResource(R.string.tasks_start_focus))
            .clip(RoundedCornerShape(16.dp))
            .combinedClickable(src, LocalIndication.current, onClick = { go(false) }, onLongClick = { go(true) }, onLongClickLabel = stringResource(R.string.tasks_start_timer)),
        color = C.accent, contentColor = C.onAccent, shape = RoundedCornerShape(16.dp), shadowElevation = 6.dp,
    ) {
        Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(painterResource(R.drawable.ic_play_arrow), null)
            Text("25:00", style = t(14f, FontWeight.SemiBold, C.onAccent))
        }
    }
}

@Composable
private fun Meta(task: PTask, f: FocusState, parent: Boolean) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Badge(stringResource(if (parent) R.string.tasks_badge_pbi else R.string.tasks_badge_task))
        Text("#${task.id}", style = t(11f, color = C.fg2))
        Text(task.state, style = t(11f, color = if (task.state == "Active") C.fg else C.fg2))
        Text("P${task.priority}", style = t(11f, color = C.fg2))
        f.pomodoros[task.id]?.takeIf { it > 0 }?.let { n -> Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) { repeat(minOf(n, 8)) { Box(Modifier.size(5.dp).clip(CircleShape).background(C.fg2)) } } }
        workText(task)?.let { Text(it, style = t(11f, color = C.fg2), modifier = Modifier.tid("tasks.row.${task.id}.time")) }
    }
}

/** Swipe right to complete, left to put off to [deferDay] (ADR 0032); both are also actions for a screen reader. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Swipe(done: () -> Unit, defer: (() -> Unit)?, deferDay: String?, modifier: Modifier, content: @Composable () -> Unit) {
    // Returning false snaps the row back; the next snapshot is what moves it.
    val state = rememberSwipeToDismissBoxState(confirmValueChange = { v ->
        if (v == SwipeToDismissBoxValue.StartToEnd) done() else if (v == SwipeToDismissBoxValue.EndToStart) defer?.invoke()
        false
    })
    val doneText = stringResource(R.string.task_complete)
    val deferText = stringResource(R.string.task_defer, deferDay.orEmpty())
    SwipeToDismissBox(
        state, enableDismissFromEndToStart = defer != null,
        modifier = modifier.semantics {
            customActions = listOfNotNull(CustomAccessibilityAction(doneText) { done(); true }, defer?.let { CustomAccessibilityAction(deferText) { it(); true } })
        },
        backgroundContent = {
            val dir = state.dismissDirection
            val toDone = dir == SwipeToDismissBoxValue.StartToEnd
            val color = when (dir) { SwipeToDismissBoxValue.Settled -> Color.Transparent; SwipeToDismissBoxValue.StartToEnd -> C.positive; else -> C.accent }
            Row(Modifier.fillMaxSize().clip(RoundedCornerShape(12.dp)).background(color).padding(horizontal = 20.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, if (toDone) Alignment.Start else Alignment.End)) {
                if (dir == SwipeToDismissBoxValue.Settled) return@Row
                if (!toDone) Text(deferDay.orEmpty(), style = t(13f, FontWeight.SemiBold, C.onAccent))
                Icon(painterResource(if (toDone) R.drawable.ic_check else R.drawable.ic_arrow_forward), null, tint = C.onAccent)
            }
        },
    ) { content() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EditSheet(
    task: PTask?, f: FocusState, newDay: String?, parents: List<PTask>?, dismiss: () -> Unit, delete: (() -> Unit)?, save: (fields: Map<String, Any?>, clearDay: Boolean) -> Unit,
) {
    var title by remember { mutableStateOf(task?.title ?: "") }
    var notes by remember { mutableStateOf(task?.notes ?: "") }
    var priority by remember { mutableIntStateOf(task?.priority ?: 2) }
    var parent by remember { mutableStateOf(task?.parentId) }
    // The day it counts under, its own or its parent's; only a change is sent.
    val oldDay = if (task == null) newDay else f.view.days[task.id]
    var day by remember { mutableStateOf(oldDay) }
    var area by remember { mutableStateOf(task?.area) }
    var pomos by remember { mutableIntStateOf(task?.estimate?.let { Math.round(it / POMODORO_HOURS).toInt() } ?: 0) }
    val focusTitle = remember { androidx.compose.ui.focus.FocusRequester() }
    if (task == null) LaunchedEffect(Unit) { focusTitle.requestFocus() }
    // Partial expansion cuts the form off on first open, before the keyboard pushes it up.
    ModalBottomSheet(dismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = C.raise) {
        Column(
            Modifier.windowInsetsPadding(WindowInsets.ime.union(WindowInsets.navigationBars)).verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(stringResource(if (task == null) R.string.edit_add_title else R.string.edit_edit_title), style = t(18f, FontWeight.SemiBold))
            OutlinedTextField(title, { title = it }, Modifier.fillMaxWidth().focusRequester(focusTitle).tid("edit.title", stringResource(R.string.edit_name)), singleLine = true, textStyle = t(15f),
                label = { Text(stringResource(R.string.edit_name), style = t(12f)) })
            OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth().tid("edit.notes", stringResource(R.string.edit_notes)), minLines = 3, maxLines = 6, textStyle = t(14f),
                label = { Text(stringResource(R.string.edit_notes), style = t(12f)) })
            Text(stringResource(R.string.edit_priority), style = t(11f, color = C.fg2))
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                (1..4).forEach { p ->
                    SegmentedButton(priority == p, { priority = p }, SegmentedButtonDefaults.itemShape(p - 1, 4), Modifier.tid("edit.priority.$p", "P$p"), icon = {},
                        colors = SegmentedButtonDefaults.colors(activeContainerColor = C.accent, activeBorderColor = C.accent, inactiveContainerColor = C.graphite)) {
                        Text("P$p", style = t(13f, FontWeight.SemiBold, if (priority == p) C.onAccent else C.fg2))
                    }
                }
            }
            DayRow(day, inherited = task != null && task.plannedOn == null && day != null && day == oldDay, f.view.today, task?.let { f.view.deferTo[it.id] }) { day = it }
            if (f.areas.isNotEmpty()) AreaRow(area, task, f) { area = it }
            if (parents != null) ParentPicker(parent, parents) { parent = it }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(stringResource(R.string.edit_estimate), style = t(14f, FontWeight.Medium))
                    Text(if (pomos == 0) stringResource(R.string.edit_estimate_unset) else stringResource(R.string.edit_estimate_value, pomos, duration(pomos * POMODORO_HOURS)), style = t(12f, color = C.fg2), modifier = Modifier.tid("edit.estimate"))
                    if (task != null) Text(stringResource(R.string.edit_worked, duration(task.completedWork)), style = t(12f, color = C.fg2))
                }
                IconButton({ if (pomos > 0) pomos-- }, Modifier.tid("edit.estimate.minus", stringResource(R.string.edit_estimate_minus)), enabled = pomos > 0) { Icon(painterResource(R.drawable.ic_remove), null) }
                IconButton({ if (pomos < 99) pomos++ }, Modifier.tid("edit.estimate.plus", stringResource(R.string.edit_estimate_plus))) { Icon(painterResource(R.drawable.ic_add), null) }
            }
            Button(
                {
                    val fields = mapOf("title" to title.trim(), "notes" to notes.trim(), "priority" to priority,
                        "estimate" to if (pomos == 0) JSONObject.NULL else pomos * POMODORO_HOURS)
                    // Sent only when changed: the host refuses any parentId for a task that has children.
                    val moved = if (parent != task?.parentId) mapOf("parentId" to (parent ?: JSONObject.NULL)) else emptyMap()
                    val dayField = if (day != null && (task == null || day != oldDay)) mapOf("plannedOn" to day) else emptyMap()
                    val areaField = if (area != task?.area) mapOf("area" to (area ?: JSONObject.NULL)) else emptyMap()
                    save((if (task == null) fields else fields + mapOf("taskId" to task.id, "rev" to task.rev)) + moved + dayField + areaField, task != null && day == null && oldDay != null)
                    dismiss()
                },
                Modifier.fillMaxWidth().height(48.dp).tid("edit.save", stringResource(if (task == null) R.string.add else R.string.save)), enabled = title.isNotBlank(),
            ) { Text(stringResource(if (task == null) R.string.add else R.string.save), style = t(15f, FontWeight.SemiBold, C.onAccent)) }
            if (delete != null) TextButton(delete, Modifier.fillMaxWidth().tid("edit.delete", stringResource(R.string.edit_delete))) {
                Text(stringResource(R.string.edit_delete), style = t(14f, FontWeight.Medium, MaterialTheme.colorScheme.error))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DayRow(day: String?, inherited: Boolean, today: String, next: String?, pick: (String?) -> Unit) {
    var calendar by remember { mutableStateOf(false) }
    val none = stringResource(R.string.edit_day_none)
    val value = day?.let { if (inherited) stringResource(R.string.edit_day_inherited, shortDay(it)) else shortDay(it) } ?: none
    val choices = listOfNotNull(
        Triple("today", stringResource(R.string.today_title)) { pick(today) },
        next?.let { Triple("next", shortDay(it)) { pick(it) } },
        Triple("pick", stringResource(R.string.edit_day_pick)) { calendar = true },
        Triple("none", none) { pick(null) },
    )
    MenuRow(stringResource(R.string.edit_day), value, "edit.day", choices)
    if (calendar) {
        // The picker speaks UTC midnights, whatever the phone's zone.
        val state = rememberDatePickerState((day ?: today).let { LocalDate.parse(it).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli() })
        DatePickerDialog(
            { calendar = false },
            confirmButton = {
                TextButton({ state.selectedDateMillis?.let { pick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toString()) }; calendar = false }, Modifier.tid("edit.day.confirm")) {
                    Text(stringResource(R.string.save), style = t(14f, FontWeight.SemiBold, C.accent))
                }
            },
            dismissButton = { TextButton({ calendar = false }) { Text(stringResource(R.string.cancel), style = t(14f, color = C.fg2)) } },
        ) { DatePicker(state, showModeToggle = false) }
    }
}

@Composable
private fun AreaRow(area: Int?, task: PTask?, f: FocusState, pick: (Int?) -> Unit) {
    val named = f.areas.associate { it.id to it.name }
    // What automatic resolves to is only known while the saved choice is automatic.
    val auto = task?.takeIf { it.area == null }?.let { named[f.taskAreas[it.id]] }
    val autoText = auto?.let { stringResource(R.string.edit_area_auto_named, it) } ?: stringResource(R.string.edit_area_auto)
    val none = stringResource(R.string.edit_area_none)
    val choices = listOf(Triple("auto", autoText) { pick(null) }) +
        f.areas.filter { !it.paused || it.id == area }.map { a -> Triple("${a.id}", a.name) { pick(a.id) } } + Triple("none", none) { pick(0) }
    MenuRow(stringResource(R.string.edit_area), when (area) { null -> autoText; 0 -> none; else -> named[area] ?: none }, "edit.area", choices)
}

/** A labelled value that opens a menu; each choice is an id suffix, its text and what it does. */
@Composable
private fun MenuRow(label: String, value: String, id: String, choices: List<Triple<String, String, () -> Unit>>) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().tid(id, label, value).clip(RoundedCornerShape(8.dp)).clickable { open = true }.padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(label, style = t(14f, FontWeight.Medium))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
            Text(value, style = t(14f, color = C.fg2), maxLines = 1, overflow = TextOverflow.Ellipsis)
            DropdownMenu(open, { open = false }, containerColor = C.raise) {
                choices.forEach { (key, text, act) ->
                    DropdownMenuItem({ Text(text, style = t(14f, color = if (text == value) C.accent else C.fg)) }, { open = false; act() }, Modifier.tid("$id.$key", text))
                }
            }
        }
    }
}

@Composable
private fun ParentPicker(parent: Int?, parents: List<PTask>, pick: (Int?) -> Unit) {
    val none = stringResource(R.string.edit_parent_none)
    val choices = listOf(Triple("none", none) { pick(null) }) + parents.map { p -> Triple("${p.id}", p.title) { pick(p.id) } }
    MenuRow(stringResource(R.string.edit_parent), parents.find { it.id == parent }?.title ?: none, "edit.parent", choices)
}

/** The mark moves the task in and out of the session, the text opens it. [tree] rows keep the full meta line. */
@Composable
fun TaskRow(task: PTask, f: FocusState, act: RowActions, tree: Boolean = false, child: Boolean = false) {
    val on = task.id in f.selected
    val bg by animateColorAsState(if (on) C.raise else C.graphite, tween(Motion.SHORT), label = "rowBg")
    Row(
        Modifier.fillMaxWidth().background(C.graphite).padding(start = if (child) 26.dp else 0.dp).padding(vertical = 1.dp)
            .then(if (child) Modifier.drawBehind { drawLine(C.fg3.copy(alpha = 0.6f), Offset(-7.dp.toPx(), 0f), Offset(-7.dp.toPx(), size.height), 1.dp.toPx()) } else Modifier)
            .clip(RoundedCornerShape(12.dp)).background(bg),
    ) {
        IconButton({ act.toggle(task) }, Modifier.tid("tasks.row.${task.id}.doing", stringResource(if (on) R.string.today_doing_remove else R.string.today_doing_add))) {
            DoingMark(if (on) CheckValue.On else CheckValue.Off)
        }
        Column(
            Modifier.weight(1f).tid("tasks.row.${task.id}", task.title, if (on) "selected" else "not selected").clickable { act.edit(task) }.padding(top = 13.dp, bottom = 11.dp, end = 10.dp),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(task.title, style = t(if (child) 13f else 14f, FontWeight.Medium))
            if (tree) Meta(task, f, false) else PlanMeta(task, f)
        }
    }
}

/** Under a lane the area is already named, so this says what is left: how late, and under which parent. */
@Composable
private fun PlanMeta(task: PTask, f: FocusState) {
    val day = f.view.days[task.id]
    val parts = listOfNotNull("#${task.id}", f.byId[task.parentId]?.title, workText(task))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (day != null && day < f.view.today) Text(stringResource(R.string.today_late, shortDay(day)), style = t(11f, FontWeight.Medium, C.accent), maxLines = 1)
        Text(parts.joinToString(" · "), style = t(11f, color = C.fg2), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Hours worked over the estimate, or null when neither is set. */
private fun workText(task: PTask) =
    if (Math.round(task.completedWork * 60) > 0 || task.estimate != null) duration(task.completedWork) + (task.estimate?.let { " / ${duration(it)}" } ?: "") else null

@Composable
private fun ParentRow(task: PTask, kids: List<PTask>, f: FocusState, open: Boolean, act: RowActions, vm: PocketCore, toggle: () -> Unit) {
    val on = kids.count { it.id in f.selected }
    val turn by animateFloatAsState(if (open) 0f else -90f, tween(Motion.MEDIUM, easing = Motion.enter), label = "chevron")
    Row(Modifier.fillMaxWidth().background(C.graphite).padding(top = 6.dp)) {
        IconButton({ vm.send("toggleGroup", mapOf("groupId" to task.id)) }, Modifier.tid("tasks.group.${task.id}.doing", stringResource(if (on == kids.size) R.string.today_doing_remove else R.string.today_doing_add))) {
            DoingMark(when (on) { 0 -> CheckValue.Off; kids.size -> CheckValue.On; else -> CheckValue.Mixed })
        }
        Column(Modifier.weight(1f).tid("tasks.group.${task.id}", task.title, "$on/${kids.size} selected").clickable { act.edit(task) }.padding(top = 12.dp, bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(task.title, style = t(15f, FontWeight.SemiBold))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Meta(task, f, true)
                Text("$on/${kids.size}", style = t(11f, color = if (on > 0) C.fg else C.fg2))
            }
        }
        IconButton(toggle, Modifier.tid("tasks.group.${task.id}.toggle", stringResource(R.string.tasks_group_collapse), if (open) "expanded" else "collapsed")) {
            Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.graphicsLayer { rotationZ = turn }, tint = C.fg2)
        }
    }
}

@Composable
fun LinkBanner(link: Link) {
    // Keep the last text while the banner collapses, so it does not flip to another message mid-exit.
    var shown by remember { mutableStateOf(Link.Waiting) }
    if (link == Link.Waiting || link == Link.Lost) shown = link
    val (text, color) = if (shown == Link.Lost) stringResource(R.string.link_lost_banner) to C.accent else stringResource(R.string.link_waiting_banner) to C.fg2
    AnimatedVisibility(
        link == Link.Waiting || link == Link.Lost,
        enter = expandVertically(tween(Motion.MEDIUM, easing = Motion.enter)) + fadeIn(tween(Motion.MEDIUM)),
        exit = shrinkVertically(tween(Motion.SHORT, easing = Motion.exit)) + fadeOut(tween(Motion.SHORT)),
    ) {
        Row(Modifier.tid("link.banner", text, link.name).fillMaxWidth().background(C.raise).padding(horizontal = 20.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(7.dp).clip(CircleShape).background(color))
            Text(text, style = t(12f, FontWeight.Medium, color))
        }
    }
}
