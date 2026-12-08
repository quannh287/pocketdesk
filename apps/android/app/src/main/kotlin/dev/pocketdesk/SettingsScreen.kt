package dev.pocketdesk

import android.content.ClipboardManager
import android.content.Context
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.common.api.ApiException
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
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
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** Data source, host, pairing and theme; opened from the gear or the source chip in the Tasks header. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(vm: PocketCore, close: (() -> Unit)?) {
    val host by vm.host.collectAsState()
    val link by vm.link.collectAsState()
    val source by vm.source.collectAsState()
    var page by remember { mutableStateOf("home") }
    var picking by remember { mutableStateOf(false) }
    val home = page == "home"
    val back: (() -> Unit)? = if (!home && close != null) ({ page = "home" }) else close
    BackHandler(back != null) { back?.invoke() }
    Scaffold(
        containerColor = C.graphite,
        topBar = {
            TopAppBar(
                title = { Text(when (page) { "home" -> "Cài đặt"; "host" -> "Host"; else -> "Ghép với Mac" }, style = t(20f, FontWeight.SemiBold)) },
                navigationIcon = {
                    if (back != null) IconButton(back, Modifier.tid(if (home) "settings.close" else "settings.back", if (home) "Đóng" else "Quay lại")) {
                        Icon(painterResource(if (home) R.drawable.ic_close else R.drawable.ic_arrow_back), null)
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = C.graphite, titleContentColor = C.fg, navigationIconContentColor = C.fg),
            )
        },
    ) { pad ->
        AnimatedContent(
            page,
            Modifier.padding(pad),
            transitionSpec = {
                val forward = targetState != "home"
                val dx: (Int) -> Int = { if (forward) it / 4 else -it / 4 }
                (slideInHorizontally(tween(Motion.MEDIUM, easing = Motion.enter), dx) + fadeIn(tween(Motion.MEDIUM, 60)))
                    .togetherWith(slideOutHorizontally(tween(Motion.SHORT, easing = Motion.exit)) { -dx(it) } + fadeOut(tween(Motion.SHORT)))
            },
            label = "settingsPage",
        ) { p ->
            if (p == "home") Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                Header("Nguồn dữ liệu")
                Item("settings.source.phone", R.drawable.ic_smartphone, "Điện thoại", "Danh sách trên máy này", source == Source.Phone) { vm.selectSource(Source.Phone) }
                // Mac needs a paired host; without one this row leads to pairing.
                Item("settings.source.mac", R.drawable.ic_computer, "Mac", if (host != null) "Danh sách trên Mac · ${link.name}" else "Chưa ghép · chạm để ghép", source == Source.Mac) {
                    if (!vm.selectSource(Source.Mac)) page = "pair"
                }
                Header("Mac")
                Item("settings.host", R.drawable.ic_computer, "Host đã ghép", if (host != null) "Mac · ${link.name}" else "Chưa ghép") { page = "host" }
                Item("settings.pair", R.drawable.ic_qr_code_scanner, "Ghép với Mac mới", "Dán lời mời từ Mac") { page = "pair" }
                Header("Giao diện")
                Item("settings.theme", R.drawable.ic_palette, "Chủ đề màu", C.theme.name) { picking = true }
            } else Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (p == "host") HostPage(vm) else PairPage(vm) { page = "home"; close?.invoke() }
            }
        }
    }
    if (picking) ThemeDialog { picking = false }
}

@Composable
private fun Header(text: String) =
    Text(text, style = t(13f, FontWeight.Medium, C.accent), modifier = Modifier.padding(start = 16.dp, top = 20.dp, bottom = 4.dp))

@Composable
private fun Item(id: String, icon: Int, title: String, sub: String, selected: Boolean? = null, go: () -> Unit) = ListItem(
    headlineContent = { Text(title, style = t(15f, FontWeight.Medium)) },
    supportingContent = { Text(sub, style = t(12.5f, color = C.fg2)) },
    leadingContent = { Icon(painterResource(icon), null, tint = C.fg2) },
    trailingContent = if (selected == true) ({ Icon(painterResource(R.drawable.ic_check), null, tint = C.accent) }) else null,
    modifier = Modifier.tid(id, title, selected?.let { if (it) "selected" else "not selected" }).clickable(onClick = go),
    colors = ListItemDefaults.colors(containerColor = C.graphite),
)

@Composable
private fun ThemeDialog(dismiss: () -> Unit) = AlertDialog(
    onDismissRequest = dismiss, containerColor = C.raise,
    title = { Text("Chủ đề màu", style = t(18f, FontWeight.SemiBold)) },
    text = {
        Column(Modifier.selectableGroup()) {
            Theme.entries.forEach { th ->
                Row(
                    Modifier.fillMaxWidth().height(52.dp).tid("settings.theme.${th.name}", th.name)
                        .selectable(th == C.theme, role = Role.RadioButton) { C.pick(th); dismiss() },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    RadioButton(th == C.theme, null)
                    Text(th.name, style = t(15f), modifier = Modifier.weight(1f))
                    Box(Modifier.size(18.dp).clip(CircleShape).background(Color(th.tokens[6])))
                }
            }
        }
    },
    confirmButton = { TextButton(dismiss, Modifier.tid("settings.theme.close", "Đóng")) { Text("Đóng", style = t(14f, FontWeight.SemiBold, C.accent)) } },
)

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
            val status = if (link == Link.Connected) C.positive else C.accent
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(status))
                Text(when (link) { Link.Connected -> "Đã kết nối"; Link.Lost -> "Mất kết nối"; else -> "Đang chờ Mac" }, style = t(12f, color = status))
            }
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
    var scanError by remember { mutableStateOf<String?>(null) }
    val valid = invite.contains("\"hostId\"") && invite.contains("\"token\"")
    Text("Chỉ làm một lần. Điện thoại và Mac cần cùng Wi-Fi hoặc nối cáp USB.", style = t(13f, color = C.fg2))
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Step(1, "Trên Mac, mở Pocketdesk → Thiết bị → Ghép điện thoại mới.")
        Step(2, "Bấm Quét mã QR rồi hướng camera vào mã trên Mac.")
    }
    Button(
        {
            scanError = null
            scanInvite(ctx, { scanError = it }) { raw ->
                invite = raw
                if (vm.pair(raw)) done() else scanError = "Lời mời không đọc được hoặc đã hết hạn."
            }
        },
        Modifier.tid("pair.scan", "Quét mã QR").fillMaxWidth().height(52.dp),
        colors = ButtonDefaults.buttonColors(containerColor = C.accent, contentColor = C.onAccent),
    ) { Text("Quét mã QR", style = t(15f, FontWeight.SemiBold, C.onAccent)) }
    scanError?.let { Text(it, style = t(12.5f, color = C.accent)) }
    Text("HOẶC DÁN LỜI MỜI", style = t(11f, color = C.fg3))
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

// Play Services owns the camera UI, so a cancel or a missing scanner module must leave the paste field usable.
private fun scanInvite(ctx: Context, onError: (String) -> Unit, onScan: (String) -> Unit) {
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
    GmsBarcodeScanning.getClient(ctx, options).startScan()
        .addOnSuccessListener { code -> code.rawValue?.let(onScan) ?: onError("Mã QR trống.") }
        .addOnCanceledListener { }
        .addOnFailureListener { e ->
            val code = (e as? ApiException)?.statusCode
            onError(
                if (code == CommonStatusCodes.NETWORK_ERROR) "Cần mạng để tải bộ quét lần đầu. Thử lại hoặc dán lời mời."
                else "Không mở được bộ quét trên máy này. Dán lời mời bên dưới."
            )
        }
}

@Composable
private fun Step(n: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(22.dp).clip(CircleShape).background(C.accent), contentAlignment = Alignment.Center) { Text("$n", style = t(12f, FontWeight.SemiBold, C.onAccent)) }
    Text(text, style = t(13f))
}
