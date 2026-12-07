package dev.pocketdesk

import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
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
            if (close != null) Text(if (page == "home") "Xong" else "‹ Quay lại", style = t(14f, FontWeight.SemiBold, C.amber),
                modifier = Modifier.tid(if (page == "home") "settings.close" else "settings.back", if (page == "home") "Xong" else "Quay lại").clickable { if (page == "home") close() else page = "home" }.padding(8.dp))
        }
        when (page) {
            "home" -> {
                Row(id = "settings.host", icon = "▭", title = "Host đã ghép", sub = if (host != null) "Mac · ${link.name}" else "Chưa ghép") { page = "host" }
                Row(id = "settings.pair", icon = "▦", title = "Ghép với Mac mới", sub = "Dán lời mời từ Mac") { page = "pair" }
            }
            "host" -> HostPage(vm)
            else -> PairPage(vm) { page = "home"; close?.invoke() }
        }
    }
}

@Composable
private fun Row(id: String, icon: String, title: String, sub: String, go: () -> Unit) {
    Row(Modifier.tid(id, title).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(C.raise).clickable(onClick = go).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Text(icon, style = t(20f), modifier = Modifier.width(28.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = t(14f, FontWeight.Medium)); Text(sub, style = t(11.5f, color = C.fg2))
        }
        Text("›", style = t(16f, color = C.fg3))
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
            Text(when (link) { Link.Connected -> "● Đã kết nối"; Link.Lost -> "● Mất kết nối"; else -> "● Đang chờ Mac" }, style = t(12f, color = if (link == Link.Connected) C.sage else C.amber))
            Detail("Host id", h.hostId)
            Detail("Vân tay", h.fp.joinToString("") { "%02x".format(it) }.take(16) + "…")
            Detail("Cổng", PocketCore.PORT.toString())
        }
    }
    if (h != null) {
        Box(Modifier.tid("host.forget", "Quên host này").fillMaxWidth().clip(CircleShape).background(C.raise).clickable { confirm = true }.padding(14.dp), contentAlignment = Alignment.Center) {
            Text("Quên host này", style = t(14f, FontWeight.Medium, Color(0xFFFF6B6B)))
        }
    }
    if (confirm) androidx.compose.material3.AlertDialog(onDismissRequest = { confirm = false }, containerColor = C.raise,
        title = { Text("Quên Mac này?", style = t(15f, FontWeight.SemiBold)) },
        text = { Text("Điện thoại sẽ ngừng nhận kết nối từ Mac này. Muốn dùng lại phải ghép cặp lại.", style = t(12.5f, color = C.fg2)) },
        confirmButton = { Text("Quên host", style = t(14f, FontWeight.SemiBold, Color(0xFFFF6B6B)), modifier = Modifier.tid("host.forget.confirm", "Quên host").clickable { confirm = false; vm.forgetHost() }.padding(8.dp)) },
        dismissButton = { Text("Huỷ", style = t(14f, color = C.fg2), modifier = Modifier.tid("host.forget.cancel", "Huỷ").clickable { confirm = false }.padding(8.dp)) })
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
    BasicTextField(invite, { invite = it }, Modifier.tid("pair.invite", "Lời mời").fillMaxWidth().height(120.dp).clip(RoundedCornerShape(12.dp)).background(C.raise).padding(12.dp),
        textStyle = t(12f), cursorBrush = SolidColor(C.amber),
        decorationBox = { inner -> if (invite.isEmpty()) Text("""{"hostId":"…","hostFp":"…","token":"…"}""", style = t(12f, color = C.fg3)); inner() })
    Text("Dán từ clipboard", style = t(13f, FontWeight.Medium, C.amber), modifier = Modifier.tid("pair.paste", "Dán từ clipboard").clickable {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.primaryClip?.getItemAt(0)?.text?.let { invite = it.toString() }
    })
    Box(Modifier.tid("pair.submit", "Ghép", if (valid) "enabled" else "disabled").fillMaxWidth().clip(CircleShape).background(if (valid) Color.White else Color(0x33FFFFFF))
        .clickable(enabled = valid) { if (vm.pair(invite)) done() }.padding(16.dp), contentAlignment = Alignment.Center) {
        Text("Ghép", style = t(15f, FontWeight.SemiBold, C.ink))
    }
}

@Composable
private fun Step(n: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(22.dp).clip(CircleShape).background(C.amber), contentAlignment = Alignment.Center) { Text("$n", style = t(12f, FontWeight.SemiBold, C.ink)) }
    Text(text, style = t(13f))
}
