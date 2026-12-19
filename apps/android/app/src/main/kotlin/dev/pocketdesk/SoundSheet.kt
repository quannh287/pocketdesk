package dev.pocketdesk

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp

/** The Mac's sound player beside the Focus clock; hidden until the host reports one (ADR 0029). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SoundPill(vm: PocketCore, size: TextUnit) {
    val s by vm.sound.collectAsState()
    if (!s.available) return
    var open by remember { mutableStateOf(false) }
    val name = when {
        s.playing -> s.preset ?: stringResource(R.string.sound_custom_mix)
        s.tick -> stringResource(R.string.sound_tick)
        else -> stringResource(R.string.sound_title)
    }
    val icon = Modifier.size(12.dp)
    Row(
        Modifier.tid("focus.sound", name, if (s.playing) "playing" else "off").clip(CircleShape).border(1.dp, C.fg.copy(alpha = 0.1f), CircleShape)
            .clickable(onClickLabel = stringResource(R.string.sound_title)) { open = true }
            .padding(horizontal = 8.dp, vertical = 3.dp).alpha(if (s.hushed) 0.55f else 1f),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (s.playing) Icon(painterResource(R.drawable.ic_graphic_eq), null, icon, tint = C.accent)
        else if (!s.tick) Icon(painterResource(R.drawable.ic_volume_off), null, icon, tint = C.fg2)
        Text(name, style = t(size, color = if (s.playing || s.tick) C.fg else C.fg2), maxLines = 1)
        if (s.tick) Icon(painterResource(R.drawable.ic_timer), null, icon, tint = C.accent)
    }
    if (open) ModalBottomSheet({ open = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = C.raise) {
        SoundPanel(s, vm)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SoundPanel(s: SoundState, vm: PocketCore) {
    Column(
        Modifier.windowInsetsPadding(WindowInsets.navigationBars).verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(stringResource(R.string.sound_presets).uppercase(), style = t(11f, color = C.fg2))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            s.presets.forEach { p ->
                FilterChip(p == s.preset, { vm.sendSound("play", mapOf("preset" to p)) }, { Text(p, style = t(12f)) }, Modifier.tid("sound.preset", p))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(painterResource(R.drawable.ic_volume_up), null, Modifier.size(18.dp), tint = C.fg2)
            // Local while dragging; the host gets one command on release, not one per frame.
            var level by remember(s.master) { mutableFloatStateOf(s.master) }
            val label = stringResource(R.string.sound_master)
            Slider(level, { level = it }, Modifier.weight(1f).tid("sound.master", label), onValueChangeFinished = { vm.sendSound("setMaster", mapOf("level" to level.toDouble())) })
        }
        SwitchRow(stringResource(R.string.sound_tick), stringResource(R.string.sound_tick_detail), s.tick, "sound.tick") { vm.sendSound("setTick", mapOf("on" to it)) }
        SwitchRow(stringResource(R.string.sound_hush_on_break), null, s.hushOnBreak, "sound.hush") { vm.sendSound("setHush", mapOf("on" to it)) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton({ vm.sendSound("shuffle") }, Modifier.tid("sound.shuffle")) {
                Icon(painterResource(R.drawable.ic_shuffle), null, Modifier.size(16.dp), tint = C.fg2)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.sound_shuffle), style = t(13f, color = C.fg2))
            }
            Spacer(Modifier.weight(1f))
            if (s.playing) TextButton({ vm.sendSound("stop") }, Modifier.tid("sound.stop")) {
                Icon(painterResource(R.drawable.ic_stop), null, Modifier.size(16.dp), tint = C.accent)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.sound_stop), style = t(13f, color = C.accent))
            }
        }
    }
}

@Composable
private fun SwitchRow(title: String, detail: String?, on: Boolean, id: String, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().tid(id, title, if (on) "on" else "off"), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, style = t(14f))
            detail?.let { Text(it, style = t(11f, color = C.fg2)) }
        }
        Switch(on, set)
    }
}
