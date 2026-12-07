package dev.pocketdesk

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** Portrait "Task của tôi": add field, mode tabs, task tree, start button (mirrors apps/macos Pocket/PocketTodoView). */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun TasksScreen(vm: PocketCore, openSettings: () -> Unit) {
    val f by vm.focus.collectAsState()
    val link by vm.link.collectAsState()
    val source by vm.source.collectAsState()
    var draft by remember { mutableStateOf("") }
    var collapsed by remember { mutableStateOf(setOf<Int>()) }
    var showsDone by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<PTask?>(null) }
    var addingTo by remember { mutableStateOf<PTask?>(null) }
    var menuFor by remember { mutableStateOf<PTask?>(null) }
    val canSend = source == Source.Phone || link == Link.Connected

    fun add() {
        val s = draft.trim()
        if (s.isNotEmpty()) { vm.send("addTask", mapOf("title" to s)); draft = "" }
    }

    Box(Modifier.fillMaxSize().background(C.graphite)) {
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        if (source == Source.Mac) LinkBanner(link)
        Column(Modifier.padding(horizontal = 20.dp).padding(top = 14.dp, bottom = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("${f.openTasks.size} việc · ${f.selected.size} đã chọn".uppercase(), style = t(11f, color = C.fg2), modifier = Modifier.tid("tasks.summary"))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Task của tôi", style = t(26f, FontWeight.SemiBold), modifier = Modifier.weight(1f))
                AssistChip(
                    onClick = openSettings, modifier = Modifier.tid("tasks.source", "Nguồn dữ liệu", "source=${source.name},link=${link.name}"),
                    label = { Text(if (source == Source.Phone) "Điện thoại" else "Mac", style = t(12f, FontWeight.Medium, C.fg2)) },
                    leadingIcon = { Box(Modifier.size(7.dp).clip(CircleShape).background(if (canSend) C.positive else C.accent)) },
                    shape = CircleShape, colors = AssistChipDefaults.assistChipColors(containerColor = C.raise),
                    border = null,
                )
                IconButton(openSettings, Modifier.tid("tasks.settings", "Cài đặt")) { Icon(painterResource(R.drawable.ic_settings), null, Modifier.size(22.dp), tint = C.fg2) }
            }
            TextField(
                draft, { draft = it }, Modifier.fillMaxWidth().tid("tasks.add.field", "Thêm task"), singleLine = true,
                textStyle = t(14f), shape = RoundedCornerShape(12.dp),
                placeholder = { Text("Thêm task…", style = t(14f, color = C.fg2)) },
                leadingIcon = { Icon(painterResource(R.drawable.ic_add), null, Modifier.size(20.dp), tint = C.fg2) },
                trailingIcon = { if (draft.isNotEmpty()) TextButton({ add() }, Modifier.tid("tasks.add.submit", "Thêm")) { Text("Thêm", style = t(13f, FontWeight.SemiBold, C.accent)) } },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { add() }),
                colors = TextFieldDefaults.colors(focusedContainerColor = C.raise, unfocusedContainerColor = C.raise,
                    focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, cursorColor = C.accent),
            )
            ModeTabs(f.mode) { vm.send("selectMode", mapOf("mode" to it)) }
            Text(if (f.isPomodoro) "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" else "Đếm lên, dừng khi bạn muốn", style = t(11.5f, color = C.fg2))
        }

        Box(Modifier.weight(1f).fillMaxWidth()) { Crossfade(f.tasks.isEmpty(), animationSpec = tween(Motion.MEDIUM), label = "tasksOrEmpty") { empty ->
        if (empty) {
            Box(Modifier.fillMaxSize().tid("tasks.empty"), contentAlignment = Alignment.Center) {
                Text("Chưa có task nào\nGõ vào ô phía trên để thêm việc đầu tiên.", style = t(13f, color = C.fg3))
            }
        } else LazyColumn(Modifier.fillMaxSize().padding(horizontal = 12.dp), contentPadding = PaddingValues(bottom = 88.dp)) {
            for (root in f.roots) {
                val kids = f.children(root.id)
                if (kids.isEmpty()) item(key = root.id) { TaskRow(root, f, false, { menuFor = it }, vm, Modifier.animateItem()) }
                else {
                    item(key = root.id) {
                        ParentRow(root, kids, f, root.id !in collapsed, vm, Modifier.animateItem(),
                            toggle = { collapsed = if (root.id in collapsed) collapsed - root.id else collapsed + root.id }, menu = { menuFor = it })
                    }
                    if (root.id !in collapsed) for (k in kids) item(key = k.id) { TaskRow(k, f, true, { menuFor = it }, vm, Modifier.animateItem()) }
                }
            }
            if (f.doneTasks.isNotEmpty()) {
                item {
                    Text((if (showsDone) "▾ " else "▸ ") + "Đã xong · ${f.doneTasks.size}".uppercase(), style = t(11f, color = C.fg3),
                        modifier = Modifier.tid("tasks.done.toggle", "Đã xong", if (showsDone) "expanded" else "collapsed").clickable { showsDone = !showsDone }.padding(12.dp))
                }
                if (showsDone) items(f.doneTasks.size) { i ->
                    val d = f.doneTasks[i]
                    Row(Modifier.tid("tasks.done.${d.id}", d.title).fillMaxWidth().clickable { vm.send("completeTask", mapOf("taskId" to d.id, "on" to false, "rev" to d.rev)) }.padding(10.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Check(CheckValue.On)
                        Text(d.title, style = t(13f, color = C.fg3).copy(textDecoration = androidx.compose.ui.text.style.TextDecoration.LineThrough))
                    }
                }
            }
        }
        } }
    }
    StartPill(f.focusTasks.isNotEmpty() && canSend, f.isPomodoro, Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = 20.dp, bottom = 14.dp)) { vm.send("startFocus") }
    }

    menuFor?.let { task ->
        AlertDialog(onDismissRequest = { menuFor = null }, containerColor = C.raise, title = { Text(task.title, style = t(15f, FontWeight.SemiBold)) }, confirmButton = {}, text = {
            Column {
                @Composable fun item(key: String, label: String, color: androidx.compose.ui.graphics.Color = C.fg, go: () -> Unit) =
                    Text(label, style = t(14f, color = color), modifier = Modifier.tid("tasks.menu.$key", label).fillMaxWidth().clickable { menuFor = null; go() }.padding(vertical = 12.dp))
                item("edit", "Sửa") { editing = task }
                item("addChild", "Thêm task con") { addingTo = task }
                item("complete", "Hoàn thành") { vm.send("completeTask", mapOf("taskId" to task.id, "on" to true, "rev" to task.rev)) }
                item("delete", "Xoá (Mac xác nhận)", androidx.compose.ui.graphics.Color(0xFFFF6B6B)) { vm.send("deleteTask", mapOf("taskId" to task.id, "rev" to task.rev)) }
            }
        })
    }
    editing?.let { task -> TextDialog("Sửa task", task.title, "Lưu", { editing = null }) { vm.send("editTask", mapOf("taskId" to task.id, "title" to it, "rev" to task.rev)) } }
    addingTo?.let { p -> TextDialog("Thêm task con", "", "Thêm", { addingTo = null }) { vm.send("addTask", mapOf("title" to it, "parentId" to p.id)) } }
}

@Composable
private fun StartPill(on: Boolean, pomodoro: Boolean, modifier: Modifier, go: () -> Unit) {
    val src = remember { MutableInteractionSource() }
    val pressed by src.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.96f else 1f, tween(120), label = "pillScale")
    val line by animateColorAsState(if (on) C.accent else C.fg3, tween(Motion.SHORT), label = "pillLine")
    val text by animateColorAsState(if (on) C.fg else C.fg3, tween(Motion.SHORT), label = "pillText")
    val haptic = LocalHapticFeedback.current
    Row(
        modifier.tid("tasks.start", "Bắt đầu focus", if (on) "enabled" else "disabled").graphicsLayer { scaleX = scale; scaleY = scale }
            .height(44.dp).clip(CircleShape).background(C.graphite).border(1.5.dp, line, CircleShape)
            .clickable(src, null, enabled = on) { haptic.performHapticFeedback(HapticFeedbackType.LongPress); go() }
            .padding(horizontal = 18.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(painterResource(R.drawable.ic_play_arrow), null, Modifier.size(20.dp), tint = line)
        Text(if (pomodoro) "25:00" else "0:00↑", style = t(13f, FontWeight.SemiBold, text))
    }
}

@Composable
private fun TextDialog(title: String, initial: String, ok: String, dismiss: () -> Unit, submit: (String) -> Unit) {
    var text by remember { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = dismiss, containerColor = C.raise,
        title = { Text(title, style = t(15f, FontWeight.SemiBold)) },
        text = { OutlinedTextField(text, { text = it }, Modifier.tid("dialog.field", title).fillMaxWidth(), singleLine = true, textStyle = t(14f)) },
        confirmButton = { TextButton({ if (text.isNotBlank()) submit(text.trim()); dismiss() }, Modifier.tid("dialog.confirm", ok)) { Text(ok, style = t(14f, FontWeight.SemiBold, C.accent)) } },
        dismissButton = { TextButton(dismiss, Modifier.tid("dialog.cancel", "Huỷ")) { Text("Huỷ", style = t(14f, color = C.fg2)) } })
}

@Composable
fun ModeTabs(mode: String, pick: (String) -> Unit) {
    val items = listOf("pomodoro" to "Pomodoro", "timer" to "Timer")
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        items.forEachIndexed { i, (id, label) ->
            val on = mode == id
            SegmentedButton(
                on, { pick(id) }, SegmentedButtonDefaults.itemShape(i, items.size),
                Modifier.tid("tasks.mode.$id", label, if (on) "selected" else "not selected"),
                colors = SegmentedButtonDefaults.colors(activeContainerColor = C.accent, activeContentColor = C.onAccent, inactiveContainerColor = C.raise, inactiveContentColor = C.fg2,
                    activeBorderColor = C.accent, inactiveBorderColor = C.raise),
                icon = {},
            ) { Text(label, style = t(13f, FontWeight.SemiBold, if (on) C.onAccent else C.fg2)) }
        }
    }
}

@Composable
private fun Meta(task: PTask, f: FocusState, parent: Boolean) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Badge(if (parent) "PBI" else "TASK")
        Text("#${task.id}", style = t(11f, color = C.fg2))
        Text(task.state, style = t(11f, color = if (task.state == "Active") C.fg else C.fg2))
        Text("P${task.priority}", style = t(11f, color = C.fg2))
        f.pomodoros[task.id]?.takeIf { it > 0 }?.let { Text("●".repeat(minOf(it, 8)), style = t(11f, color = C.fg2)) }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TaskRow(task: PTask, f: FocusState, child: Boolean, menu: (PTask) -> Unit, vm: PocketCore, modifier: Modifier = Modifier) {
    val on = task.id in f.selected
    val bg by animateColorAsState(if (on) C.raise else Color.Transparent, tween(Motion.SHORT), label = "rowBg")
    Row(
        modifier.tid("tasks.row.${task.id}", task.title, if (on) "selected" else "not selected").fillMaxWidth().padding(start = if (child) 26.dp else 0.dp).padding(vertical = 1.dp)
            .then(if (child) Modifier.drawBehind { drawLine(C.fg3.copy(alpha = 0.6f), Offset(-7.dp.toPx(), 0f), Offset(-7.dp.toPx(), size.height), 1.dp.toPx()) } else Modifier)
            .clip(RoundedCornerShape(12.dp)).background(bg)
            .combinedClickable(onClick = { vm.send("toggleSelected", mapOf("taskId" to task.id)) }, onLongClick = { menu(task) })
            .padding(if (child) 8.dp else 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Check(if (on) CheckValue.On else CheckValue.Off, if (child) 16.dp else 18.dp)
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(task.title, style = t(if (child) 13f else 14f, FontWeight.Medium))
            Meta(task, f, false)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ParentRow(task: PTask, kids: List<PTask>, f: FocusState, open: Boolean, vm: PocketCore, modifier: Modifier, toggle: () -> Unit, menu: (PTask) -> Unit) {
    val picked = kids.count { it.id in f.selected }
    val turn by animateFloatAsState(if (open) 0f else -90f, tween(Motion.MEDIUM, easing = Motion.enter), label = "chevron")
    Row(modifier.fillMaxWidth().padding(horizontal = 10.dp).padding(top = 14.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.weight(1f).tid("tasks.group.${task.id}", task.title, "$picked/${kids.size} selected").combinedClickable(onClick = { vm.send("toggleGroup", mapOf("groupId" to task.id)) }, onLongClick = { menu(task) }),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Check(when (picked) { 0 -> CheckValue.Off; kids.size -> CheckValue.On; else -> CheckValue.Mixed })
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(task.title, style = t(15f, FontWeight.SemiBold))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Meta(task, f, true)
                    Text("$picked/${kids.size}", style = t(11f, color = if (picked > 0) C.fg else C.fg2))
                }
            }
        }
        Text("⌄", style = t(16f, color = C.fg2), modifier = Modifier.graphicsLayer { rotationZ = turn }.tid("tasks.group.${task.id}.toggle", "Thu gọn", if (open) "expanded" else "collapsed").clickable(onClick = toggle).padding(horizontal = 8.dp))
    }
}

@Composable
fun LinkBanner(link: Link) {
    // Keep the last text while the banner collapses, so it does not flip to another message mid-exit.
    var shown by remember { mutableStateOf(Link.Waiting) }
    if (link == Link.Waiting || link == Link.Lost) shown = link
    val (text, color) = if (shown == Link.Lost) "Mất kết nối · timer vẫn đếm theo mốc cuối" to C.accent else "Đang chờ Mac…" to C.fg2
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
