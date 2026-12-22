package dev.pocketdesk

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.TextUnit
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import java.text.DateFormat
import java.util.Date

/** Landscape session screen: task tree on the left, clock on the right (mirrors apps/macos FocusView). */
@Composable
fun FocusScreen(vm: PocketCore) {
    val f by vm.focus.collectAsState()
    val link by vm.link.collectAsState()
    val source by vm.source.collectAsState()
    var nowHost by remember { mutableLongStateOf(vm.hostNow()) }
    var shift by remember { mutableStateOf(Offset.Zero) }
    var confirmEnd by remember { mutableStateOf(false) }
    // Hết task thì không doạ người dùng nữa: đếm ngược ngay trong nút, bấm lại là huỷ.
    var endIn by remember { mutableIntStateOf(0) }
    LaunchedEffect(endIn > 0) {
        if (endIn == 0) return@LaunchedEffect
        while (endIn > 0) { delay(1000); endIn-- }
        vm.send("stopFocus")
    }
    LaunchedEffect(f.isRunning) { while (f.isRunning) { nowHost = vm.hostNow(); delay(250) }; nowHost = vm.hostNow() }
    // Slow drift so the big static clock does not burn into an OLED panel.
    LaunchedEffect(Unit) { while (true) { delay(60_000); shift = Offset((-5..5).random().toFloat(), (-5..5).random().toFloat()) } }

    BoxWithConstraints(Modifier.fillMaxSize().background(C.ink)) {
        val u = minOf(maxHeight.value / 100f, maxWidth.value * 0.62f / 115f)
        val density = LocalDensity.current
        // ponytail: the clock is sized from dp so it always fits the pane.
        fun sp(x: Float) = with(density) { x.dp.toSp() }
        // Labels follow the system font scale, but this landscape layout has no room past 1.5x — it clips the pills instead of scrolling.
        val cap = minOf(density.fontScale, 1.5f) / density.fontScale
        fun fs(x: Float) = (x * cap).sp
        fun label() = t(fs(maxOf(9f, 3.4f * u)), color = C.fg2)
        Row(Modifier.fillMaxSize()) {
            Column(Modifier.tid("focus.tasks").weight(0.38f).fillMaxHeight().padding(top = (8 * u).dp, start = (6 * u).dp, end = (3 * u).dp)) {
                val habit = f.habit
                if (habit != null) HabitColumn(habit, f.view.habits[habit.id], u, ::fs)
                else {
                    val left = f.focusTasks.count { it.id !in f.done }
                    val project = f.project
                    Text((if (project != null) stringResource(R.string.focus_project_header, project.name, left) else stringResource(R.string.focus_header, left, f.focusTasks.size)).uppercase(), style = label())
                    Spacer(Modifier.height((3.5f * u).dp))
                    Column(Modifier.verticalScroll(rememberScrollState())) {
                        if (project != null && f.groups.isEmpty()) Text(stringResource(R.string.focus_project_empty), style = label())
                        f.groups.forEachIndexed { gi, g ->
                            g.parent?.let { Text(it.title, style = t(fs(maxOf(9f, 3.4f * u)), color = C.fg2), maxLines = 1,
                                modifier = Modifier.padding(top = if (gi == 0) 0.dp else (3 * u).dp)) }
                            g.items.forEachIndexed { i, item -> FocusRow(item, f, u, g.parent != null, i == g.items.lastIndex, vm) }
                        }
                    }
                }
            }
            Box(Modifier.width(1.dp).fillMaxHeight().background(C.line))
            Column(Modifier.weight(0.62f).fillMaxHeight().graphicsShift(shift)) {
                val linked = source == Source.Phone || link == Link.Connected
                Row(Modifier.align(Alignment.End).padding(top = (3 * u).dp, end = (5 * u).dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy((1.6f * u).dp)) {
                    if (source == Source.Mac && link == Link.Connected) SoundPill(vm, fs(maxOf(9f, 3.4f * u)))
                    Text(DateFormat.getTimeInstance(DateFormat.SHORT).format(Date()), style = label())
                    if (!linked) Text(linkText(link), style = t(fs(maxOf(9f, 3.4f * u)), color = C.accent))
                    val pulse by if (linked) remember { mutableFloatStateOf(1f) } else rememberInfiniteTransition(label = "pulse").animateFloat(
                        1f, 0.55f, infiniteRepeatable(tween(1100, easing = FastOutSlowInEasing), RepeatMode.Reverse), label = "dot",
                    )
                    Box(Modifier.size((1.3f * u).dp).graphicsLayer { scaleX = pulse; scaleY = pulse; alpha = 0.5f + pulse * 0.5f }
                        .clip(CircleShape).background(if (linked) C.positive else C.accent))
                }
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy((3 * u).dp)) {
                    // 25 phút không đủ hay thừa chỉ lộ ra khi đang chạy, nên đây là chỗ đổi chế độ; nghỉ thì lõi từ chối.
                    val canFlip = f.phase == "focus"
                    AnimatedContent(modeLabel(f).uppercase(), transitionSpec = {
                        (fadeIn(tween(Motion.MEDIUM, delayMillis = 60, easing = Motion.enter)) + slideInVertically(tween(Motion.MEDIUM, 60, Motion.enter)) { it / 3 })
                            .togetherWith(fadeOut(tween(90, easing = Motion.exit)))
                    }, label = "mode") { label ->
                        Text(
                            label, style = t(fs(maxOf(9f, 3.4f * u)), color = C.fg),
                            modifier = Modifier.tid("focus.mode", label, if (canFlip) "tap to switch" else "locked")
                                .clip(CircleShape)
                                .clickable(enabled = canFlip, onClickLabel = stringResource(R.string.focus_switch_mode)) {
                                    vm.send("selectMode", mapOf("mode" to if (f.isPomodoro) "timer" else "pomodoro"))
                                }
                                .padding(horizontal = 10.dp, vertical = 4.dp),
                        )
                    }
                    val ms = if (f.overtime) f.overtime(nowHost) else if (f.isPomodoro) f.remaining(nowHost) else f.elapsed(nowHost)
                    val text = if (f.overtime) "+" + clock(ms, false) else clock(ms, f.isPomodoro)
                    AnimatedClock(
                        text, f.isPomodoro && !f.overtime, sp(34 * u), f.isRunning,
                        Modifier.tid("focus.clock", text, if (f.isRunning) "running" else "paused")
                            .clickable(indication = null, interactionSource = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }) {
                                vm.send(if (f.isRunning) "pause" else "resume")
                            },
                    )
                    if (f.isPomodoro) RoundDots(f, u, nowHost)
                    val cur = f.current
                    Row(horizontalArrangement = Arrangement.spacedBy((1.4f * u).dp), modifier = Modifier.padding(horizontal = (6 * u).dp)) {
                        val area = f.clockArea
                        if (area != null) Text(area.name, style = t(fs(maxOf(12f, 6 * u)), FontWeight.Medium), maxLines = 1, modifier = Modifier.tid("focus.area", area.name))
                        else if (cur != null) {
                            Text("#${cur.id}", style = t(fs(maxOf(10f, 4 * u)), FontWeight.Medium, C.fg2))
                            Text(cur.title, style = t(fs(maxOf(10f, 4 * u)), color = C.fg2), maxLines = 1)
                        } else Text(stringResource(R.string.focus_no_tasks_left), style = t(fs(maxOf(10f, 4 * u)), color = C.fg2))
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy((1.4f * u).dp), modifier = Modifier.padding(top = (1.5f * u).dp)) {
                        // While overtime runs, stopping work is what starts the break, so the button says that.
                        Pill(stringResource(if (f.overtime) R.string.focus_break_now else if (f.isRunning) R.string.focus_pause else R.string.focus_resume), "focus.pause", size = fs(13f)) { vm.send(if (f.isRunning) "pause" else "resume") }
                        f.project?.takeIf { cur != null }?.let { p ->
                            Pill(stringResource(R.string.focus_whole_project), "focus.wholeProject", size = fs(13f)) { vm.startArea(p.id) }
                        }
                        if (cur != null) Pill(stringResource(R.string.focus_done), "focus.done", size = fs(13f)) { vm.send("taskDone", mapOf("taskId" to cur.id)) }
                        val sweep by animateFloatAsState(if (endIn > 0) 1f else 0f,
                            tween(if (endIn > 0) endIn * 1000 else 150, easing = LinearEasing), label = "end")
                        Pill(
                            if (endIn > 0) stringResource(R.string.focus_end_in, endIn) else stringResource(R.string.focus_end),
                            "focus.end", Modifier.clip(CircleShape).drawBehind { drawRect(C.fg3, size = size.copy(width = size.width * sweep)) },
                            fill = Color.Transparent, color = C.fg2, size = fs(13f),
                        ) {
                            when {
                                endIn > 0 -> endIn = 0
                                cur != null || f.clockArea != null -> confirmEnd = true
                                else -> endIn = 5
                            }
                        }
                    }
                }
                }
                f.sprint?.let { SprintStrip(it, u, dim = !f.isRunning || f.phase != "focus", Modifier.align(Alignment.CenterHorizontally).padding(bottom = (3 * u).dp)) }
            }
        }
        if (confirmEnd) AlertDialog(
            onDismissRequest = { confirmEnd = false }, containerColor = C.raise,
            title = { Text(stringResource(R.string.focus_end_title), style = t(15f, FontWeight.SemiBold)) },
            text = { Text(stringResource(R.string.focus_end_message), style = t(12.5f, color = C.fg2)) },
            confirmButton = {
                TextButton({ confirmEnd = false; vm.send("stopFocus") }, Modifier.tid("focus.end.confirm", stringResource(R.string.focus_end_confirm))) {
                    Text(stringResource(R.string.focus_end_confirm), style = t(14f, FontWeight.SemiBold, C.accent))
                }
            },
            dismissButton = {
                TextButton({ confirmEnd = false }, Modifier.tid("focus.end.cancel", stringResource(R.string.cancel))) {
                    Text(stringResource(R.string.cancel), style = t(14f, color = C.fg2))
                }
            },
        )
    }
}

/** A habit session has no tasks; the left column says how far along it is instead. */
@Composable
private fun HabitColumn(area: Area, day: HabitToday?, u: Float, fs: (Float) -> TextUnit) {
    val small = t(fs(maxOf(9f, 3.4f * u)), color = C.fg2)
    Column(verticalArrangement = Arrangement.spacedBy((3.5f * u).dp)) {
        Text(stringResource(R.string.focus_habit_header).uppercase(), style = small)
        Text(area.name, style = t(fs(maxOf(11f, 4.6f * u)), FontWeight.Medium))
        area.habit?.let { Text(stringResource(R.string.focus_habit_target, it.amount(it.target)), style = small) }
        day?.let { Text(stringResource(R.string.habit_week, it.score, it.planned), style = small) }
    }
}

/** One line under the clock: sprint name, hours left, a bar weighted by estimate, tasks done. Not interactive. */
@Composable
private fun SprintStrip(sprint: Sprint, u: Float, dim: Boolean, modifier: Modifier = Modifier) {
    val tint = if (sprint.isComplete) C.positive else C.accent
    val style = t(maxOf(9f, 3f * u).sp, color = C.fg2)
    val name = sprint.name.ifEmpty { stringResource(R.string.focus_sprint_name) }
    val summary = stringResource(R.string.focus_sprint_a11y, name, hoursText(sprint.hoursLeft), sprint.done, sprint.total)
    Row(
        modifier.alpha(if (dim) 0.7f else 1f).tid("focus.sprint", summary),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy((2.2f * u).dp),
    ) {
        Text(name.uppercase(), style = style, maxLines = 1)
        Text(
            if (sprint.isComplete) stringResource(R.string.focus_sprint_complete) else stringResource(R.string.focus_sprint_left, hoursText(sprint.hoursLeft)),
            style = style.copy(color = if (sprint.isComplete) C.positive else C.fg, fontWeight = FontWeight.Medium), maxLines = 1,
        )
        Box(Modifier.width((24 * u).dp).height(maxOf(4f, 1.4f * u).dp).clip(CircleShape).background(C.fg.copy(alpha = 0.14f))) {
            Box(Modifier.fillMaxHeight().fillMaxWidth(sprint.fraction.toFloat().coerceIn(0f, 1f)).background(tint))
        }
        Text("${sprint.done}/${sprint.total}", style = style.copy(color = C.fg, fontWeight = FontWeight.Medium), maxLines = 1)
    }
}

private fun Modifier.graphicsShift(o: Offset) = this.then(Modifier.drawBehind {}).offset(o.x.dp, o.y.dp)

@Composable
private fun modeLabel(f: FocusState) = when {
    !f.isPomodoro -> stringResource(R.string.focus_mode_timer)
    f.overtime -> stringResource(R.string.focus_overtime)
    f.phase == "shortBreak" -> stringResource(R.string.focus_short_break)
    f.phase == "longBreak" -> stringResource(R.string.focus_long_break)
    else -> stringResource(R.string.focus_mode_pomodoro_round, f.round)
}

@Composable
private fun FocusRow(task: PTask, f: FocusState, u: Float, child: Boolean, last: Boolean, vm: PocketCore) {
    val isCurrent = task.id == f.currentId
    val isDone = task.id in f.done
    val titleSize = maxOf(11f, 4.6f * u)
    val pad = 1.6f * u
    val cell = titleSize * 0.6f
    val target = if (isCurrent) C.fg else if (isDone) C.fg2.copy(alpha = 0.6f) else C.fg2
    val color by animateColorAsState(target, tween(Motion.MEDIUM), label = "focusRow")
    Column(
        Modifier.tid("focus.task.${task.id}", task.title, if (isCurrent) "current" else if (isDone) "done" else "queued").fillMaxWidth()
            .drawBehind {
                if (child) {
                    val x = (cell * 0.5f).dp.toPx(); val y = (pad + titleSize * 0.66f).dp.toPx()
                    val c = if (isCurrent) C.fg2 else C.fg3
                    drawLine(c, Offset(x, 0f), Offset(x, if (last) y else size.height), 1.dp.toPx())
                    drawLine(c, Offset(x, y), Offset((cell * 2).dp.toPx(), y), 1.dp.toPx())
                }
            }
            .clickable { vm.send("selectTask", mapOf("taskId" to task.id)) }
            .padding(start = if (child) (titleSize * 0.6f * 3).dp else 0.dp, top = pad.dp, bottom = pad.dp),
    ) {
        Text(task.title, style = t(titleSize.sp, FontWeight.Medium, color).copy(textDecoration = if (isDone) TextDecoration.LineThrough else null), maxLines = 2)
        Text("#${task.id} · ${task.state} · P${task.priority}", style = t(maxOf(9f, 3.2f * u).sp, color = color))
    }
}

/** Each digit rolls like an odometer in the direction the clock moves; clipped so the old digit never ghosts outside its cell. */
@Composable
private fun AnimatedClock(text: String, countingDown: Boolean, size: TextUnit, running: Boolean, modifier: Modifier) {
    val color by animateColorAsState(if (running) C.fg else C.fg2, tween(Motion.MEDIUM), label = "clockColor")
    Row(modifier) {
        text.forEachIndexed { i, ch ->
            key(i) {
                AnimatedContent(
                    ch,
                    modifier = Modifier.clipToBounds(),
                    transitionSpec = {
                        val dir = if (countingDown) 1 else -1
                        (slideInVertically(tween(180, easing = Motion.enter)) { -it * dir } + fadeIn(tween(120)))
                            .togetherWith(slideOutVertically(tween(180, easing = Motion.exit)) { it * dir } + fadeOut(tween(120)))
                    },
                    label = "digit$i",
                ) { c -> Text(c.toString(), style = t(size, FontWeight.ExtraLight, color)) }
            }
        }
    }
}

@Composable
private fun RoundDots(f: FocusState, u: Float, nowHost: Long) {
    val size = maxOf(10f, 1.8f * u).dp
    val line = maxOf(1f, 0.25f * u).dp
    val remaining = f.remaining(nowHost)
    val target = if (f.phase == "focus" && f.totalMs > 0) 1f - remaining.toFloat() / f.totalMs else 1f
    val progress by animateFloatAsState(target.coerceIn(0f, 1f), tween(250), label = "roundProgress")
    Row(horizontalArrangement = Arrangement.spacedBy((1.6f * u).dp)) {
        for (i in 1..4) {
            val finished = i < f.round; val current = i == f.round
            val fillScale by animateFloatAsState(if (finished) 1f else 0f, spring(Spring.DampingRatioMediumBouncy), label = "dotFill$i")
            val grow by animateFloatAsState(if (current) 1.25f else 1f, spring(Spring.DampingRatioMediumBouncy), label = "dotGrow$i")
            Box(Modifier.size(size).graphicsLayer { scaleX = grow; scaleY = grow }.drawBehind {
                drawCircle(C.fg2, style = Stroke(line.toPx()))
                if (fillScale > 0f) drawCircle(C.fg, radius = this.size.minDimension / 2 * fillScale)
                if (current) {
                    drawArc(C.accent, -90f, 360f * progress, false, style = Stroke(line.toPx(), cap = StrokeCap.Round))
                    drawCircle(C.accent, radius = this.size.minDimension * 0.15f)
                }
            })
        }
    }
}
