package dev.pocketdesk

import android.content.ClipboardManager
import android.content.Context
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** Host info and pairing, opened from the gear in the Tasks header; with no host it is the first-run screen. */
@Composable
fun SettingsScreen(vm: PocketCore, close: (() -> Unit)?) {
    val host by vm.host.collectAsState()
    val link by vm.link.collectAsState()
    var page by remember { mutableStateOf(if (host == null) "pair" else "home") }
    Column(Modifier.fillMaxSize().background(C.graphite).statusBarsPadding().navigationBarsPadding().padding(20.dp).verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(if (page == "home") "Cài đặt" else if (page == "host") "Host" else "Ghép với Mac", style = t(26f, FontWeight.SemiBold), modifier = Modifier.weight(1f))
            if (close != null) Text(if (page == "home") "Xong" else "‹ Quay lại", style = t(14f, FontWeight.SemiBold, C.accent),
                modifier = Modifier.tid(if (page == "home") "settings.close" else "settings.back", if (page == "home") "Xong" else "Quay lại").clickable { if (page == "home") close() else page = "home" }.padding(8.dp))
        }
        AnimatedContent(
            page,
            transitionSpec = {
                val forward = targetState != "home"
                val dx: (Int) -> Int = { if (forward) it / 4 else -it / 4 }
                (slideInHorizontally(tween(Motion.MEDIUM, easing = Motion.enter), dx) + fadeIn(tween(Motion.MEDIUM, 60)))
                    .togetherWith(slideOutHorizontally(tween(Motion.SHORT, easing = Motion.exit)) { -dx(it) } + fadeOut(tween(Motion.SHORT)))
            },
            label = "settingsPage",
        ) { p -> Column(verticalArrangement = Arrangement.spacedBy(16.dp)) { when (p) {
            "home" -> {
                Row(id = "settings.host", icon = "▭", title = "Host đã ghép", sub = if (host != null) "Mac · ${link.name}" else "Chưa ghép") { page = "host" }
                Row(id = "settings.pair", icon = "▦", title = "Ghép với Mac mới", sub = "Dán lời mời từ Mac") { page = "pair" }
                Text("GIAO DIỆN", style = t(11f, color = C.fg3))
                ModeTabs(C.theme.name, { n -> C.pick(Theme.valueOf(n)) }, Theme.entries.map { it.name to it.name }, "settings.theme")
            }
            "host" -> HostPage(vm)
            else -> PairPage(vm) { page = "home"; close?.invoke() }
        } } }
    }
}

@Composable
private fun Row(id: String, icon: String, title: String, sub: String, go: () -> Unit) {
    Surface(go, Modifier.tid(id, title).fillMaxWidth(), shape = RoundedCornerShape(14.dp), color = C.raise) {
        Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(icon, style = t(20f), modifier = Modifier.width(28.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(title, style = t(14f, FontWeight.Medium)); Text(sub, style = t(11.5f, color = C.fg2))
            }
            Text("›", style = t(16f, color = C.fg3))
        }
    }
}

@Composable
private fun HostPage(vm: PocketCore) {
    val host by vm.host.collectAsState()
    val link by vm.link.collectAsState()
    var confirm by remember { mutableStateOf(false) }
    val h = host
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(C.raise).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (h == null) Text("Chưa ghép với Mac nào.", style = t(13f, color = C.fg2))
        else {
            Text("Mac", style = t(16f, FontWeight.SemiBold))
            Text(when (link) { Link.Connected -> "● Đã kết nối"; Link.Lost -> "● Mất kết nối"; else -> "● Đang chờ Mac" }, style = t(12f, color = if (link == Link.Connected) C.positive else C.accent))
            Detail("Host id", h.hostId)
            Detail("Vân tay", h.fp.joinToString("") { "%02x".format(it) }.take(16) + "…")
            Detail("Cổng", PocketCore.PORT.toString())
        }
    }
    if (h != null) {
        FilledTonalButton(
            { confirm = true }, Modifier.tid("host.forget", "Quên host này").fillMaxWidth().height(48.dp),
            colors = ButtonDefaults.filledTonalButtonColors(containerColor = C.raise, contentColor = MaterialTheme.colorScheme.error),
        ) { Text("Quên host này", style = t(14f, FontWeight.Medium, MaterialTheme.colorScheme.error)) }
    }
    if (confirm) androidx.compose.material3.AlertDialog(onDismissRequest = { confirm = false }, containerColor = C.raise,
        title = { Text("Quên Mac này?", style = t(15f, FontWeight.SemiBold)) },
        text = { Text("Điện thoại sẽ ngừng nhận kết nối từ Mac này. Muốn dùng lại phải ghép cặp lại.", style = t(12.5f, color = C.fg2)) },
        confirmButton = { TextButton({ confirm = false; vm.forgetHost() }, Modifier.tid("host.forget.confirm", "Quên host")) { Text("Quên host", style = t(14f, FontWeight.SemiBold, MaterialTheme.colorScheme.error)) } },
        dismissButton = { TextButton({ confirm = false }, Modifier.tid("host.forget.cancel", "Huỷ")) { Text("Huỷ", style = t(14f, color = C.fg2)) } })
}

@Composable
private fun Detail(k: String, v: String) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
    Text(k, style = t(12.5f, color = C.fg2), modifier = Modifier.weight(1f)); Text(v, style = t(12.5f))
}

@Composable
private fun PairPage(vm: PocketCore, done: () -> Unit) {
    val ctx = LocalContext.current
    var invite by remember { mutableStateOf("") }
    val valid = invite.contains("\"hostId\"") && invite.contains("\"token\"")
    Text("Chỉ làm một lần. Điện thoại và Mac cần cùng Wi-Fi hoặc nối cáp USB.", style = t(13f, color = C.fg2))
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Step(1, "Trên Mac, mở Pocketdesk → Thiết bị → Ghép điện thoại mới.")
        Step(2, "Sao chép lời mời (JSON) hiện ra.")
        Step(3, "Dán vào ô bên dưới rồi bấm Ghép.")
    }
    Text("LỜI MỜI", style = t(11f, color = C.fg3))
    OutlinedTextField(
        invite, { invite = it }, Modifier.tid("pair.invite", "Lời mời").fillMaxWidth(), minLines = 5, maxLines = 5, textStyle = t(12f),
        placeholder = { Text("""{"hostId":"…","hostFp":"…","token":"…"}""", style = t(12f, color = C.fg3)) },
        shape = RoundedCornerShape(12.dp),
    )
    TextButton({
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.primaryClip?.getItemAt(0)?.text?.let { invite = it.toString() }
    }, Modifier.tid("pair.paste", "Dán từ clipboard")) { Text("Dán từ clipboard", style = t(13f, FontWeight.Medium, C.accent)) }
    Button(
        { if (vm.pair(invite)) done() }, Modifier.tid("pair.submit", "Ghép", if (valid) "enabled" else "disabled").fillMaxWidth().height(52.dp), enabled = valid,
        colors = ButtonDefaults.buttonColors(containerColor = C.fg, contentColor = C.graphite, disabledContainerColor = C.fg.copy(alpha = 0.2f), disabledContentColor = C.graphite),
    ) { Text("Ghép", style = t(15f, FontWeight.SemiBold, C.graphite)) }
}

@Composable
private fun Step(n: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(22.dp).clip(CircleShape).background(C.accent), contentAlignment = Alignment.Center) { Text("$n", style = t(12f, FontWeight.SemiBold, C.onAccent)) }
    Text(text, style = t(13f))
}
