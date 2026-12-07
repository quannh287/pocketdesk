package dev.pocketdesk

import android.app.Application
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import org.json.JSONObject
import uniffi.pocketdesk_ffi.*
import java.io.File
import java.util.UUID

/**
 * Owns the Rust client for the whole process (see [PocketApp]); the UI only reads [focus]/[link] and calls [send].
 * Not a ViewModel: closing the Activity must not leave an orphaned engine holding the listener port.
 */
class PocketCore(private val app: Application) : ClientListener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val prefs = app.getSharedPreferences("pocketdesk", 0)
    private var client: PocketClient? = null
    private var everConnected = false

    private val _focus = MutableStateFlow(FocusState())
    val focus: StateFlow<FocusState> = _focus.asStateFlow()
    private val _link = MutableStateFlow(Link.Unpaired)
    val link: StateFlow<Link> = _link.asStateFlow()
    private val _host = MutableStateFlow<PairedHostRecord?>(null)
    val host: StateFlow<PairedHostRecord?> = _host.asStateFlow()
    private val _toast = MutableStateFlow<String?>(null)
    val toast: StateFlow<String?> = _toast.asStateFlow()

    init { scope.launch { start() } }

    // Interim: identity in the app-private file store; moves to the Android Keystore at the vault step.
    private fun identity(): IdentityBlob {
        val cert = File(app.filesDir, "id.cert")
        val key = File(app.filesDir, "id.key")
        if (cert.exists() && key.exists()) return IdentityBlob(cert.readBytes(), key.readBytes())
        return generateIdentity().also { cert.writeBytes(it.cert); key.writeBytes(it.key) }
    }

    private fun savedHost(): PairedHostRecord? {
        val id = prefs.getString("hostId", null) ?: return null
        val fp = prefs.getString("hostFp", null) ?: return null
        return PairedHostRecord(id, fp.chunked(2).map { it.toInt(16).toByte() }.toByteArray())
    }

    private fun saveHost(h: PairedHostRecord?) {
        prefs.edit().apply {
            if (h == null) { remove("hostId"); remove("hostFp") }
            else { putString("hostId", h.hostId); putString("hostFp", h.fp.joinToString("") { "%02x".format(it) }) }
        }.apply()
        _host.value = h
    }

    private suspend fun start() {
        val dm = app.resources.displayMetrics
        val id = prefs.getString("deviceId", null) ?: UUID.randomUUID().toString().also { prefs.edit().putString("deviceId", it).apply() }
        val host = savedHost()
        _host.value = host
        _link.value = if (host == null) Link.Unpaired else Link.Waiting
        try {
            client = startClient(
                ClientSettings(id, android.os.Build.MODEL, dm.widthPixels.toUInt(), dm.heightPixels.toUInt(), dm.density.toDouble(),
                    listOf("focus"), identity(), PORT.toUShort(), host, null),
                this,
            )
            Log.i("Pocketdesk", "listening on ${client?.port()}")
        } catch (e: Exception) {
            _toast.value = "Không khởi động được: ${e.message}"
        }
    }

    override fun onEvent(event: ClientEvent) {
        when (event) {
            is ClientEvent.Connection -> _link.update {
                when (event.state) {
                    ConnectionState.CONNECTED -> { everConnected = true; Link.Connected }
                    ConnectionState.UPDATE_REQUIRED -> Link.UpdateRequired
                    ConnectionState.WAITING -> if (_host.value == null && it == Link.Unpaired) it else if (everConnected) Link.Lost else Link.Waiting
                }
            }
            is ClientEvent.Snapshot -> if (event.module == "focus") client?.snapshot("focus")?.let { _focus.value = FocusState.parse(it.stateJson) }
            is ClientEvent.Ack -> if (!event.ok) _toast.value = when (event.error) { "denied" -> "Mac từ chối lệnh"; "conflict" -> "Task vừa đổi ở máy khác, xem lại rồi thử lại"; else -> "Lỗi: ${event.error}" }
            is ClientEvent.Paired -> saveHost(event.host)
            is ClientEvent.Error -> { Log.w("Pocketdesk", event.message); _toast.value = event.message }
        }
    }

    val canSend get() = _link.value == Link.Connected
    fun hostNow(): Long = client?.hostNowMs() ?: System.currentTimeMillis()

    fun send(action: String, args: Map<String, Any?> = emptyMap()) {
        client?.send("focus", action, JSONObject(args).toString())
    }

    fun pair(inviteJson: String): Boolean = try {
        client?.beginPairing(inviteJson); _link.value = Link.Waiting; true
    } catch (e: Exception) { _toast.value = "Lời mời không hợp lệ"; false }

    fun forgetHost() { client?.forgetHost(); saveHost(null); everConnected = false; _link.value = Link.Unpaired; _focus.value = FocusState() }
    fun toastShown() { _toast.value = null }

    companion object { const val PORT = 47870 }
}
