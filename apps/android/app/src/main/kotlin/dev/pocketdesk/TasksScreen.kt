package dev.pocketdesk

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.scaleIn
import androidx.compose.animation.togetherWith
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.LocalIndication
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.shrinkHorizontally
import androidx.activity.compose.BackHandler
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Portrait "Task của tôi": add field, mode tabs, task tree, start button (mirrors apps/macos Pocket/PocketTodoView). */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TasksScreen(vm: PocketCore, openSettings: () -> Unit) {
    val f by vm.focus.collectAsState()
    val link by vm.link.collectAsState()
    val source by vm.source.collectAsState()
    var collapsed by remember { mutableStateOf(setOf<Int>()) }
    var showsDone by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<PTask?>(null) }
    var creating by remember { mutableStateOf(false) }
    var hidden by remember { mutableStateOf(setOf<Int>()) }
    var query by remember { mutableStateOf("") }
    var day by remember { mutableStateOf(todayPriority()) }
    val snack = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val ctx = LocalContext.current
    val canSend = source == Source.Phone || link == Link.Connected
    // Long press enters selection; while anything is selected a tap toggles instead of opening the editor.
    val selecting = f.selected.isNotEmpty()
    fun clearSelection() = f.selected.forEach { vm.send("toggleSelected", mapOf("taskId" to it)) }
    BackHandler(selecting) { clearSelection() }

    fun complete(task: PTask) = vm.send("completeTask", mapOf("taskId" to task.id, "on" to true, "rev" to task.rev))

    // The Mac asks its owner before deleting (ADR 0008); the phone's own list offers Undo instead of a dialog (ADR 0010).
    fun delete(task: PTask) {
        val args = mapOf("taskId" to task.id, "rev" to task.rev)
        if (source == Source.Mac) return vm.send("deleteTask", args)
        // A swipe can confirm twice; a second call would queue another snackbar that deletes after Undo.
        if (task.id in hidden) return
        hidden = hidden + task.id
        scope.launch {
            val r = snack.showSnackbar(ctx.getString(R.string.tasks_deleted, task.title), ctx.getString(R.string.tasks_undo), duration = SnackbarDuration.Short)
            if (r != SnackbarResult.ActionPerformed) vm.send("deleteTask", args)
            hidden = hidden - task.id
        }
    }

    Box(Modifier.fillMaxSize().background(C.graphite)) {
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        if (source == Source.Mac) LinkBanner(link)
        // The title says nothing while you are typing, so the field takes its place instead of its own row.
        var searching by remember { mutableStateOf(false) }
        AnimatedContent(
            searching, Modifier.padding(horizontal = 20.dp).padding(top = 14.dp, bottom = 6.dp),
            transitionSpec = { fadeThrough() }, label = "titleOrSearch",
        ) { onSearch ->
            if (onSearch) {
                SearchField(query, { query = it }) { searching = false; query = "" }
            } else {
                Row(Modifier.heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                    // One line: the row is 56dp tall, and the icons beside it leave the title just enough width.
                    Text(stringResource(R.string.tasks_title), style = t(24f, FontWeight.SemiBold), maxLines = 1, modifier = Modifier.weight(1f))
                    IconButton({ searching = true }, Modifier.size(40.dp).tid("tasks.search.open", stringResource(R.string.tasks_search))) {
                        Icon(painterResource(R.drawable.ic_search), null, Modifier.size(22.dp), tint = C.fg2)
                    }
                    AssistChip(
                        onClick = openSettings, modifier = Modifier.tid("tasks.source", stringResource(R.string.data_source), "source=${source.name},link=${link.name}"),
                        label = { Text(stringResource(if (source == Source.Phone) R.string.source_phone else R.string.source_mac), style = t(12f, FontWeight.Medium, C.fg2)) },
                        leadingIcon = { Box(Modifier.size(7.dp).clip(CircleShape).background(if (canSend) C.positive else C.accent)) },
                        shape = CircleShape, colors = AssistChipDefaults.assistChipColors(containerColor = C.raise),
                        border = null,
                    )
                    IconButton(openSettings, Modifier.size(40.dp).tid("tasks.settings", stringResource(R.string.settings))) { Icon(painterResource(R.drawable.ic_settings), null, Modifier.size(22.dp), tint = C.fg2) }
                }
            }
        }
        BackHandler(searching) { searching = false; query = "" }

        // Outside the LazyColumn: an item scrolled off is disposed, and the field would lose focus mid-typing.
        DayTabs(day, Modifier.padding(horizontal = 20.dp).padding(bottom = 8.dp)) { day = it }

        val roots = f.roots.filter { it.id !in hidden && (day == null || it.priority == day) && f.matches(it, query) }
        val doneTasks = f.doneTasks.filter { it.matches(query) }
        // navigationBarsPadding: the FAB is inset too, so 88dp alone leaves the last row under it.
        val listState = rememberLazyListState()
        LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 12.dp).navigationBarsPadding().scrollbar(listState), state = listState, contentPadding = PaddingValues(bottom = 88.dp)) {
            item(key = "chrome", contentType = "chrome") {
                Column(Modifier.padding(horizontal = 8.dp).padding(bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(Modifier.heightIn(min = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                        val summary = stringResource(R.string.tasks_summary, roots.size, f.selected.size).uppercase()
                        AnimatedContent(summary, Modifier.weight(1f), transitionSpec = { fadeThrough() }, label = "summary") {
                            Text(it, style = t(11f, color = C.fg2), modifier = Modifier.tid("tasks.summary"))
                        }
                        AnimatedVisibility(selecting, enter = fadeIn(tween(Motion.SHORT)), exit = fadeOut(tween(Motion.SHORT))) {
                            Text(stringResource(R.string.tasks_clear_selection), style = t(12f, FontWeight.SemiBold, C.accent),
                                modifier = Modifier.tid("tasks.clear", stringResource(R.string.tasks_clear_selection)).minimumInteractiveComponentSize().clip(CircleShape).clickable { clearSelection() }.padding(horizontal = 8.dp, vertical = 2.dp))
                        }
                    }
                    // Long press is the only way to the stopwatch, so name it exactly when the button can start one.
                    AnimatedVisibility(selecting, enter = fadeIn(tween(Motion.MEDIUM, easing = Motion.enter)) + expandVertically(tween(Motion.MEDIUM, easing = Motion.enter)),
                        exit = fadeOut(tween(Motion.SHORT)) + shrinkVertically(tween(Motion.SHORT, easing = Motion.exit))) {
                        Text(stringResource(R.string.tasks_hint_start), style = t(11.5f, color = C.fg2), modifier = Modifier.tid("tasks.hint"))
                    }
                }
            }
            if (f.tasks.isEmpty()) item(key = "empty", contentType = "empty") {
                Box(Modifier.fillParentMaxHeight(0.6f).fillMaxWidth().tid("tasks.empty"), contentAlignment = Alignment.Center) {
                    Text(stringResource(if (canSend) R.string.tasks_empty else R.string.tasks_empty_disconnected), style = t(13f, color = C.fg2))
                }
            } else if (roots.isEmpty() && doneTasks.isEmpty()) item(key = "nomatch", contentType = "empty") {
                Box(Modifier.fillParentMaxHeight(0.4f).fillMaxWidth().tid("tasks.nomatch"), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.tasks_no_match), style = t(13f, color = C.fg2))
                }
            } else {
            for (root in roots) {
                val kids = f.children(root.id).filter { it.id !in hidden }
                if (kids.isEmpty()) item(key = root.id, contentType = "task") { Swipe({ complete(root) }, { delete(root) }, Modifier.animateItem()) { TaskRow(root, f, false, selecting, { editing = it }, vm) } }
                else {
                    item(key = root.id, contentType = "parent") {
                        Swipe({ complete(root) }, { delete(root) }, Modifier.animateItem()) {
                            ParentRow(root, kids, f, root.id !in collapsed, selecting, vm,
                                toggle = { collapsed = if (root.id in collapsed) collapsed - root.id else collapsed + root.id }, edit = { editing = it })
                        }
                    }
                    if (root.id !in collapsed) for (k in kids) item(key = k.id, contentType = "task") { Swipe({ complete(k) }, { delete(k) }, Modifier.animateItem()) { TaskRow(k, f, true, selecting, { editing = it }, vm) } }
                }
            }
            if (doneTasks.isNotEmpty()) {
                item {
                    val turn by animateFloatAsState(if (showsDone) 0f else -90f, tween(Motion.MEDIUM, easing = Motion.enter), label = "doneChevron")
                    Row(Modifier.tid("tasks.done.toggle", stringResource(R.string.tasks_done), if (showsDone) "expanded" else "collapsed").clickable { showsDone = !showsDone }.padding(12.dp),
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
            }
        }
    }
    SnackbarHost(snack, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 64.dp)) {
        Snackbar(it, containerColor = C.fg, contentColor = C.graphite, actionColor = C.graphite)
    }
    // Starting focus is the app's point (ADR 0010 makes manual entry secondary), so it owns the FAB once tasks are picked.
    StartFab(
        selecting,
        start = { timer ->
            vm.send("selectMode", mapOf("mode" to if (timer) "timer" else "pomodoro"))
            vm.send("startFocus")
        },
        add = { creating = true },
        modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = 20.dp, bottom = 14.dp),
    )
    }

    // Two levels only: a parent is an open root, and a task with children cannot move under another.
    fun parents(task: PTask?) = if (task != null && f.children(task.id).isNotEmpty()) null else f.openTasks.filter { it.parentId == null && it.id != task?.id }
    editing?.let { task -> EditSheet(task, parents(task), { editing = null }) { vm.send("editTask", it) } }
    if (creating) EditSheet(null, parents(null), { creating = false }) { vm.send("addTask", it) }
}

/** P1-P4 are Mon-Thu columns on the Mac board (TasksBoard.swift); from Friday no priority maps, so the phone opens on everything. */
private fun todayPriority(): Int? = java.time.LocalDate.now().dayOfWeek.value.takeIf { it <= 4 }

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
private fun StartFab(selecting: Boolean, start: (timer: Boolean) -> Unit, add: () -> Unit, modifier: Modifier = Modifier) {
    val haptic = LocalHapticFeedback.current
    val src = remember { MutableInteractionSource() }
    val pressed by src.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.96f else 1f, tween(Motion.SHORT, easing = Motion.enter), label = "fabPress")
    Surface(
        modifier
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .tid(if (selecting) "tasks.start" else "tasks.add", stringResource(if (selecting) R.string.tasks_start_focus else R.string.edit_add_title))
            .clip(RoundedCornerShape(16.dp))
            .combinedClickable(
                src, LocalIndication.current,
                onClick = { if (selecting) { haptic.performHapticFeedback(HapticFeedbackType.LongPress); start(false) } else add() },
                onLongClick = if (!selecting) null else { -> haptic.performHapticFeedback(HapticFeedbackType.LongPress); start(true) },
                onLongClickLabel = stringResource(R.string.tasks_start_timer),
            ),
        color = C.accent, contentColor = C.onAccent, shape = RoundedCornerShape(16.dp), shadowElevation = 6.dp,
    ) {
        Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Icon(painterResource(if (selecting) R.drawable.ic_play_arrow else R.drawable.ic_add), null)
            AnimatedVisibility(selecting, enter = expandHorizontally(tween(Motion.MEDIUM, easing = Motion.enter)) + fadeIn(tween(Motion.MEDIUM)),
                exit = shrinkHorizontally(tween(Motion.SHORT, easing = Motion.exit)) + fadeOut(tween(Motion.SHORT))) {
                Text("25:00", style = t(14f, FontWeight.SemiBold, C.onAccent))
            }
        }
    }
}

/** Days are the task's priority, like the Mac kanban columns; today is picked first. */
@Composable
private fun DayTabs(day: Int?, modifier: Modifier = Modifier, pick: (Int?) -> Unit) {
    val items = listOf<Pair<Int?, Int>>(null to R.string.tasks_day_all, 1 to R.string.tasks_day_mon, 2 to R.string.tasks_day_tue,
        3 to R.string.tasks_day_wed, 4 to R.string.tasks_day_thu)
    Row(modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items.forEach { (p, res) ->
            val on = day == p
            val label = stringResource(res)
            FilterChip(
                on, { pick(p) }, { Text(label, style = t(13f, FontWeight.Medium, if (on) C.onAccent else C.fg2)) },
                Modifier.tid("tasks.day.${p ?: "all"}", label, if (on) "selected" else "not selected"), shape = CircleShape,
                colors = FilterChipDefaults.filterChipColors(containerColor = C.raise, selectedContainerColor = C.accent),
                border = null,
            )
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
        if (Math.round(task.completedWork * 60) > 0 || task.estimate != null)
            Text(duration(task.completedWork) + (task.estimate?.let { " / ${duration(it)}" } ?: ""), style = t(11f, color = C.fg2), modifier = Modifier.tid("tasks.row.${task.id}.time"))
    }
}

/** Swipe right to complete, left to delete (ADR 0010). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Swipe(done: () -> Unit, delete: () -> Unit, modifier: Modifier, content: @Composable () -> Unit) {
    // Returning false snaps the row back; completing or deleting removes it through the next snapshot instead.
    val state = rememberSwipeToDismissBoxState(confirmValueChange = { v ->
        if (v == SwipeToDismissBoxValue.StartToEnd) done() else if (v == SwipeToDismissBoxValue.EndToStart) delete()
        false
    })
    SwipeToDismissBox(
        state, modifier = modifier,
        backgroundContent = {
            val dir = state.dismissDirection
            val toDone = dir == SwipeToDismissBoxValue.StartToEnd
            val color = when (dir) { SwipeToDismissBoxValue.Settled -> Color.Transparent; SwipeToDismissBoxValue.StartToEnd -> C.positive; else -> MaterialTheme.colorScheme.error }
            Box(Modifier.fillMaxSize().clip(RoundedCornerShape(12.dp)).background(color).padding(horizontal = 20.dp),
                contentAlignment = if (toDone) Alignment.CenterStart else Alignment.CenterEnd) {
                if (dir != SwipeToDismissBoxValue.Settled) Icon(painterResource(if (toDone) R.drawable.ic_check else R.drawable.ic_delete), null, tint = C.onAccent)
            }
        },
    ) { content() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EditSheet(task: PTask?, parents: List<PTask>?, dismiss: () -> Unit, save: (Map<String, Any?>) -> Unit) {
    var title by remember { mutableStateOf(task?.title ?: "") }
    var notes by remember { mutableStateOf(task?.notes ?: "") }
    var priority by remember { mutableIntStateOf(task?.priority ?: 2) }
    var parent by remember { mutableStateOf(task?.parentId) }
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
                    save((if (task == null) fields else fields + mapOf("taskId" to task.id, "rev" to task.rev)) + moved)
                    dismiss()
                },
                Modifier.fillMaxWidth().height(48.dp).tid("edit.save", stringResource(if (task == null) R.string.add else R.string.save)), enabled = title.isNotBlank(),
            ) { Text(stringResource(if (task == null) R.string.add else R.string.save), style = t(15f, FontWeight.SemiBold, C.onAccent)) }
        }
    }
}

@Composable
private fun ParentPicker(parent: Int?, parents: List<PTask>, pick: (Int?) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val none = stringResource(R.string.edit_parent_none)
    Row(Modifier.fillMaxWidth().tid("edit.parent", stringResource(R.string.edit_parent_a11y)).clip(RoundedCornerShape(8.dp)).clickable { open = true }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.edit_parent), style = t(14f, FontWeight.Medium), modifier = Modifier.weight(1f))
        Box {
            Text(parents.find { it.id == parent }?.title ?: none, style = t(14f, color = C.fg2), maxLines = 1)
            DropdownMenu(open, { open = false }, containerColor = C.raise) {
                (listOf<PTask?>(null) + parents).forEach { p ->
                    DropdownMenuItem({ Text(p?.title ?: none, style = t(14f, color = if (p?.id == parent) C.accent else C.fg)) },
                        { pick(p?.id); open = false }, Modifier.tid("edit.parent.${p?.id ?: "none"}", p?.title ?: none))
                }
            }
        }
    }
}

/** The check only shows while selecting, so a list you are not about to focus on stays quiet. */
@Composable
private fun SelectCheck(selecting: Boolean, value: CheckValue, size: androidx.compose.ui.unit.Dp = 18.dp) =
    AnimatedVisibility(selecting, enter = expandHorizontally(tween(Motion.MEDIUM, easing = Motion.enter)) + fadeIn(tween(Motion.MEDIUM)),
        exit = shrinkHorizontally(tween(Motion.SHORT, easing = Motion.exit)) + fadeOut(tween(Motion.SHORT))) {
        Box(Modifier.padding(end = 12.dp)) { Check(value, size) }
    }

/** Sinks while held and springs back when the selection flips, so a long press reads as picking the task up. */
@Composable
private fun Modifier.pickUp(src: MutableInteractionSource, on: Boolean): Modifier {
    val pressed by src.collectIsPressedAsState()
    val press by animateFloatAsState(if (pressed) 0.97f else 1f, tween(Motion.SHORT), label = "press")
    val pop = remember { Animatable(1f) }
    var seen by remember { mutableStateOf(on) }
    LaunchedEffect(on) {
        if (on == seen) return@LaunchedEffect
        seen = on
        pop.snapTo(0.94f)
        pop.animateTo(1f, spring(Spring.DampingRatioMediumBouncy, Spring.StiffnessMediumLow))
    }
    return graphicsLayer { val k = press * pop.value; scaleX = k; scaleY = k }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TaskRow(task: PTask, f: FocusState, child: Boolean, selecting: Boolean, edit: (PTask) -> Unit, vm: PocketCore, modifier: Modifier = Modifier) {
    val on = task.id in f.selected
    val haptic = LocalHapticFeedback.current
    val toggle = { vm.send("toggleSelected", mapOf("taskId" to task.id)) }
    val src = remember { MutableInteractionSource() }
    val bg by animateColorAsState(if (on) C.raise else C.graphite, tween(Motion.SHORT), label = "rowBg")
    Row(
        modifier.tid("tasks.row.${task.id}", task.title, if (on) "selected" else "not selected").fillMaxWidth().padding(start = if (child) 26.dp else 0.dp).padding(vertical = 1.dp)
            .then(if (child) Modifier.drawBehind { drawLine(C.fg3.copy(alpha = 0.6f), Offset(-7.dp.toPx(), 0f), Offset(-7.dp.toPx(), size.height), 1.dp.toPx()) } else Modifier)
            .pickUp(src, on).clip(RoundedCornerShape(12.dp)).background(bg)
            .combinedClickable(src, LocalIndication.current, onClick = { if (selecting) toggle() else edit(task) }, onLongClick = { haptic.performHapticFeedback(HapticFeedbackType.LongPress); toggle() })
            .padding(if (child) 8.dp else 10.dp),
    ) {
        SelectCheck(selecting, if (on) CheckValue.On else CheckValue.Off, if (child) 16.dp else 18.dp)
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(task.title, style = t(if (child) 13f else 14f, FontWeight.Medium))
            Meta(task, f, false)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ParentRow(task: PTask, kids: List<PTask>, f: FocusState, open: Boolean, selecting: Boolean, vm: PocketCore, toggle: () -> Unit, edit: (PTask) -> Unit) {
    val picked = kids.count { it.id in f.selected }
    val haptic = LocalHapticFeedback.current
    val pick = { vm.send("toggleGroup", mapOf("groupId" to task.id)) }
    val src = remember { MutableInteractionSource() }
    val turn by animateFloatAsState(if (open) 0f else -90f, tween(Motion.MEDIUM, easing = Motion.enter), label = "chevron")
    Row(Modifier.fillMaxWidth().background(C.graphite).padding(horizontal = 10.dp).padding(top = 14.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.weight(1f).tid("tasks.group.${task.id}", task.title, "$picked/${kids.size} selected").pickUp(src, picked > 0).combinedClickable(src, LocalIndication.current, onClick = { if (selecting) pick() else edit(task) }, onLongClick = { haptic.performHapticFeedback(HapticFeedbackType.LongPress); pick() })) {
            SelectCheck(selecting, when (picked) { 0 -> CheckValue.Off; kids.size -> CheckValue.On; else -> CheckValue.Mixed })
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(task.title, style = t(15f, FontWeight.SemiBold))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Meta(task, f, true)
                    Text("$picked/${kids.size}", style = t(11f, color = if (picked > 0) C.fg else C.fg2))
                }
            }
        }
        Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.tid("tasks.group.${task.id}.toggle", stringResource(R.string.tasks_group_collapse), if (open) "expanded" else "collapsed").minimumInteractiveComponentSize().clip(CircleShape).clickable(onClick = toggle).padding(6.dp).size(20.dp).graphicsLayer { rotationZ = turn }, tint = C.fg2)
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
