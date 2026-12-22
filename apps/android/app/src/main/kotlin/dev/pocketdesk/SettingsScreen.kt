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
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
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
                title = { Text(stringResource(when (page) { "home" -> R.string.settings; "host" -> R.string.settings_host_title; else -> R.string.settings_pair_title }), style = t(20f, FontWeight.SemiBold)) },
                navigationIcon = {
                    if (back != null) IconButton(back, Modifier.tid(if (home) "settings.close" else "settings.back", stringResource(if (home) R.string.close else R.string.back))) {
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
                Header(stringResource(R.string.data_source))
                Item("settings.source.phone", R.drawable.ic_smartphone, stringResource(R.string.source_phone), stringResource(R.string.settings_source_phone_sub), source == Source.Phone) { vm.selectSource(Source.Phone) }
                // Mac needs a paired host; without one this row leads to pairing.
                Item("settings.source.mac", R.drawable.ic_computer, stringResource(R.string.source_mac),
                    if (host != null) stringResource(R.string.settings_source_mac_sub, linkText(link)) else stringResource(R.string.settings_source_mac_unpaired), source == Source.Mac) {
                    if (!vm.selectSource(Source.Mac)) page = "pair"
                }
                Header(stringResource(R.string.settings_section_mac))
                Item("settings.host", R.drawable.ic_computer, stringResource(R.string.settings_host),
                    if (host != null) stringResource(R.string.settings_host_sub, linkText(link)) else stringResource(R.string.settings_host_unpaired)) { page = "host" }
                Item("settings.pair", R.drawable.ic_qr_code_scanner, stringResource(R.string.settings_pair), stringResource(R.string.settings_pair_sub)) { page = "pair" }
                Header(stringResource(R.string.settings_section_appearance))
                Item("settings.theme", R.drawable.ic_palette, stringResource(R.string.settings_theme), C.theme.name) { picking = true }
                Header(stringResource(R.string.settings_icon))
                AppIconRow()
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
    title = { Text(stringResource(R.string.settings_theme), style = t(18f, FontWeight.SemiBold)) },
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
    confirmButton = { TextButton(dismiss, Modifier.tid("settings.theme.close", stringResource(R.string.close))) { Text(stringResource(R.string.close), style = t(14f, FontWeight.SemiBold, C.accent)) } },
)

@Composable
private fun AppIconRow() {
    val ctx = LocalContext.current
    var current by remember { mutableStateOf(AppIcon.current(ctx)) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp).selectableGroup()) {
        AppIcon.entries.forEach { icon ->
            val on = icon == current
            val title = stringResource(icon.title)
            Column(
                Modifier.weight(1f).tid("settings.icon.${icon.name.lowercase()}", title)
                    .selectable(on, role = Role.RadioButton) { icon.apply(ctx); current = icon }.padding(vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(Modifier.size(60.dp).border(2.dp, if (on) C.accent else Color.Transparent, RoundedCornerShape(18.dp)).padding(5.dp).clip(RoundedCornerShape(13.dp)).background(colorResource(icon.background))) {
                    // painterResource cannot load adaptive icons, so the layers are stacked here; 1.5 is 108 dp over the visible 72.
                    Image(painterResource(icon.foreground), null, Modifier.fillMaxSize().scale(1.5f))
                }
                Text(title, style = t(11f, if (on) FontWeight.SemiBold else FontWeight.Normal, if (on) C.fg else C.fg2), maxLines = 1)
            }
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
        if (h == null) Text(stringResource(R.string.host_none), style = t(13f, color = C.fg2))
        else {
            Text(stringResource(R.string.source_mac), style = t(16f, FontWeight.SemiBold))
            val status = if (link == Link.Connected) C.positive else C.accent
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(status))
                Text(linkText(link), style = t(12f, color = status))
            }
            Detail(stringResource(R.string.host_id), h.hostId)
            Detail(stringResource(R.string.host_fingerprint), h.fp.joinToString("") { "%02x".format(it) }.take(16) + "…")
            Detail(stringResource(R.string.host_port), PocketCore.PORT.toString())
        }
    }
    if (h != null) {
        FilledTonalButton(
            { confirm = true }, Modifier.tid("host.forget", stringResource(R.string.host_forget)).fillMaxWidth().height(48.dp),
            colors = ButtonDefaults.filledTonalButtonColors(containerColor = C.raise, contentColor = MaterialTheme.colorScheme.error),
        ) { Text(stringResource(R.string.host_forget), style = t(14f, FontWeight.Medium, MaterialTheme.colorScheme.error)) }
    }
    if (confirm) androidx.compose.material3.AlertDialog(onDismissRequest = { confirm = false }, containerColor = C.raise,
        title = { Text(stringResource(R.string.host_forget_title), style = t(15f, FontWeight.SemiBold)) },
        text = { Text(stringResource(R.string.host_forget_message), style = t(12.5f, color = C.fg2)) },
        confirmButton = { TextButton({ confirm = false; vm.forgetHost() }, Modifier.tid("host.forget.confirm", stringResource(R.string.host_forget_confirm))) { Text(stringResource(R.string.host_forget_confirm), style = t(14f, FontWeight.SemiBold, MaterialTheme.colorScheme.error)) } },
        dismissButton = { TextButton({ confirm = false }, Modifier.tid("host.forget.cancel", stringResource(R.string.cancel))) { Text(stringResource(R.string.cancel), style = t(14f, color = C.fg2)) } })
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
    Text(stringResource(R.string.pair_intro), style = t(13f, color = C.fg2))
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Step(1, stringResource(R.string.pair_step_1))
        Step(2, stringResource(R.string.pair_step_2))
    }
    Button(
        {
            scanError = null
            scanInvite(ctx, { scanError = it }) { raw ->
                invite = raw
                if (vm.pair(raw)) done() else scanError = ctx.getString(R.string.pair_invite_unreadable)
            }
        },
        Modifier.tid("pair.scan", stringResource(R.string.pair_scan)).fillMaxWidth().height(52.dp),
        colors = ButtonDefaults.buttonColors(containerColor = C.accent, contentColor = C.onAccent),
    ) { Text(stringResource(R.string.pair_scan), style = t(15f, FontWeight.SemiBold, C.onAccent)) }
    scanError?.let { Text(it, style = t(12.5f, color = C.accent)) }
    Text(stringResource(R.string.pair_or_paste), style = t(11f, color = C.fg3))
    OutlinedTextField(
        invite, { invite = it }, Modifier.tid("pair.invite", stringResource(R.string.pair_invite)).fillMaxWidth(), minLines = 5, maxLines = 5, textStyle = t(12f),
        placeholder = { Text("""{"hostId":"…","hostFp":"…","token":"…"}""", style = t(12f, color = C.fg3)) },
        shape = RoundedCornerShape(12.dp),
    )
    TextButton({
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.primaryClip?.getItemAt(0)?.text?.let { invite = it.toString() }
    }, Modifier.tid("pair.paste", stringResource(R.string.pair_paste))) { Text(stringResource(R.string.pair_paste), style = t(13f, FontWeight.Medium, C.accent)) }
    Button(
        { if (vm.pair(invite)) done() }, Modifier.tid("pair.submit", stringResource(R.string.pair_submit), if (valid) "enabled" else "disabled").fillMaxWidth().height(52.dp), enabled = valid,
        colors = ButtonDefaults.buttonColors(containerColor = C.fg, contentColor = C.graphite, disabledContainerColor = C.fg.copy(alpha = 0.2f), disabledContentColor = C.graphite),
    ) { Text(stringResource(R.string.pair_submit), style = t(15f, FontWeight.SemiBold, C.graphite)) }
}

// Play Services owns the camera UI, so a cancel or a missing scanner module must leave the paste field usable.
private fun scanInvite(ctx: Context, onError: (String) -> Unit, onScan: (String) -> Unit) {
    val options = GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
    GmsBarcodeScanning.getClient(ctx, options).startScan()
        .addOnSuccessListener { code -> code.rawValue?.let(onScan) ?: onError(ctx.getString(R.string.pair_scan_empty)) }
        .addOnCanceledListener { }
        .addOnFailureListener { e ->
            val code = (e as? ApiException)?.statusCode
            onError(
                ctx.getString(if (code == CommonStatusCodes.NETWORK_ERROR) R.string.pair_scan_needs_network else R.string.pair_scan_unavailable)
            )
        }
}

@Composable
private fun Step(n: Int, text: String) = Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(22.dp).clip(CircleShape).background(C.accent), contentAlignment = Alignment.Center) { Text("$n", style = t(12f, FontWeight.SemiBold, C.onAccent)) }
    Text(text, style = t(13f))
}
