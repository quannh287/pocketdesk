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
import org.json.JSONArray
import org.json.JSONObject
import dev.pocketdesk.ffi.*
import java.io.File
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Owns the Rust client for the whole process (see [PocketApp]); the UI only reads [focus]/[link] and calls [send].
 * Not a ViewModel: closing the Activity must not leave an orphaned engine holding the listener port.
 */
class PocketCore(private val app: Application) : ClientListener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val prefs = app.getSharedPreferences("pocketdesk", 0)
    private var client: PocketClient? = null
    private var local: LocalEngine? = null
    private var everConnected = false
    private var exportCmd: String? = null
    private var exportTo = 0L
    private var stateJson: String? = null
    /** A hand-picked place filter and the local minute it stops counting; null follows the office hours. */
    private var pick: Pair<String, String?>? = null
    /** Task id to the `rev` a swipe was sent for: the swipe box may confirm one gesture twice. */
    private val claimed = ConcurrentHashMap<Int, Long>()

    private val _focus = MutableStateFlow(FocusState())
    val focus: StateFlow<FocusState> = _focus.asStateFlow()
    private val _link = MutableStateFlow(Link.Unpaired)
    val link: StateFlow<Link> = _link.asStateFlow()
    private val _host = MutableStateFlow<PairedHostRecord?>(null)
    val host: StateFlow<PairedHostRecord?> = _host.asStateFlow()
    private val _source = MutableStateFlow(Source.Phone)
    val source: StateFlow<Source> = _source.asStateFlow()
    private val _sound = MutableStateFlow(SoundState())
    val sound: StateFlow<SoundState> = _sound.asStateFlow()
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
        _source.value = if (host != null && prefs.getString("source", null) == Source.Mac.name) Source.Mac else Source.Phone
        try {
            local = startLocal(File(app.filesDir, "local").path, LocalListener())
            if (_source.value == Source.Phone) reload()
        } catch (e: Exception) {
            _toast.value = app.getString(R.string.error_local_list, detail(e))
        }
        try {
            client = startClient(
                ClientSettings(id, android.os.Build.MODEL, dm.widthPixels.toUInt(), dm.heightPixels.toUInt(), dm.density.toDouble(),
                    listOf("focus", "sound"), identity(), PORT.toUShort(), host, null),
                this,
            )
            Log.i("Pocketdesk", "listening on ${client?.port()}")
        } catch (e: Exception) {
            _toast.value = app.getString(R.string.error_start, detail(e))
        }
    }

    override fun onEvent(event: ClientEvent) {
        when (event) {
            is ClientEvent.Connection -> {
                // Outside `update`: that lambda may re-run on contention and would send the batch twice.
                if (event.state == ConnectionState.CONNECTED) pushHistory()
                _link.update {
                    when (event.state) {
                        ConnectionState.CONNECTED -> { everConnected = true; Link.Connected }
                        ConnectionState.UPDATE_REQUIRED -> Link.UpdateRequired
                        ConnectionState.WAITING -> if (_host.value == null && it == Link.Unpaired) it else if (everConnected) Link.Lost else Link.Waiting
                    }
                }
            }
            is ClientEvent.Snapshot -> when (event.module) {
                "focus" -> if (_source.value == Source.Mac) reload()
                "sound" -> _sound.value = client?.snapshot("sound")?.let { SoundState.parse(it.stateJson) } ?: SoundState()
            }
            is ClientEvent.Ack -> when {
                // Off this thread: it belongs to the client's tokio runtime, and `send` blocks on its
                // own runtime there, which panics and kills the stream of events to the UI.
                event.cmdId == exportCmd -> { if (event.ok) scope.launch { local?.send("focus", "markExported", JSONObject().put("to", exportTo).toString()) }; exportCmd = null }
                !event.ok -> { claimed.clear(); _toast.value = ackText(event.error) }
            }
            is ClientEvent.Paired -> { saveHost(event.host); selectSource(Source.Mac) }
            is ClientEvent.Error -> showError(event.kind, event.detail)
        }
    }

    /** The phone's own list; only its snapshots matter here, and only while it is shown. */
    private inner class LocalListener : ClientListener {
        override fun onEvent(event: ClientEvent) {
            when (event) {
                is ClientEvent.Snapshot -> if (event.module == "focus" && _source.value == Source.Phone) reload()
                is ClientEvent.Error -> showError(event.kind, event.detail)
                else -> {}
            }
        }
    }

    /** Focus done in standalone mode lives only on the phone; the Mac Stats page needs it too. */
    private fun pushHistory() {
        try {
            val runs = JSONArray(local?.unsentHistory()?.takeIf { it.isNotBlank() } ?: return)
            if (runs.length() == 0) return
            exportTo = 0
            for (i in 0 until runs.length()) exportTo = maxOf(exportTo, runs.getJSONObject(i).getLong("to"))
            exportCmd = client?.send("focus", "importHistory", JSONObject().put("runs", runs).toString())
        } catch (e: Exception) {
            Log.w("Pocketdesk", "không gửi được lịch sử focus", e)
        }
    }

    @Synchronized private fun reload() {
        stateJson = (if (_source.value == Source.Phone) local?.snapshot("focus") else client?.snapshot("focus"))?.stateJson
        _focus.value = stateJson?.let { withView(it, FocusState.parse(it)) } ?: FocusState()
        TimerAlarm.sync(app, _focus.value, hostNow())
    }

    /** Days and office hours move on without a snapshot; the list screen calls this every minute it is visible. */
    @Synchronized fun refreshView() { stateJson?.let { _focus.value = withView(it, _focus.value) } }

    private fun withView(json: String, f: FocusState): FocusState {
        val now = LocalDateTime.now().format(MINUTE)
        if (pick?.second?.let { now >= it } == true) pick = null
        return try {
            f.copy(view = TodayView.parse(todayView(json, now, if (f.areas.isEmpty()) "all" else pick?.first ?: "auto")))
        } catch (e: Exception) {
            Log.e("Pocketdesk", "today view failed at $now", e)
            f.copy(view = _focus.value.view)
        }
    }

    @Synchronized fun pickPlace(filter: String) {
        pick = filter to _focus.value.view.nextSwitch
        refreshView()
    }

    /** Puts the clock on a whole project; while one of its tasks has it, this takes it back (ADR 0034). */
    fun startArea(id: Int) = send("startArea", mapOf("areaId" to id, "day" to _focus.value.view.today))

    private fun ackText(error: AckCode?) = app.getString(when (error) {
        AckCode.DENIED -> R.string.ack_denied
        AckCode.EXPIRED -> R.string.ack_expired
        AckCode.UNKNOWN -> R.string.ack_unknown
        AckCode.BAD_ARGS -> R.string.ack_bad_args
        AckCode.CONFLICT -> R.string.ack_conflict
        AckCode.FAILED, null -> R.string.ack_failed
    })

    /** The core sends codes, never sentences (ADR 0025); the retry chatter goes to the log only. */
    private fun showError(kind: ClientErrorKind, detail: String) {
        Log.w("Pocketdesk", "$kind: $detail")
        _toast.value = app.getString(when (kind) {
            ClientErrorKind.INVITE_EXPIRED -> R.string.error_invite_expired
            ClientErrorKind.PAIR_FAILED -> R.string.error_pair_failed
            ClientErrorKind.LAN_FAILED -> R.string.error_lan_failed
            ClientErrorKind.SAVE_FAILED -> R.string.error_save_failed
            ClientErrorKind.ACCEPT_FAILED, ClientErrorKind.SESSION_ENDED -> return
        })
    }

    private fun detail(e: Exception) = when (e) {
        is FfiError.Io -> e.detail
        is FfiError.BadInput -> e.detail
        else -> e.message
    }

    val canSend get() = _source.value == Source.Phone || _link.value == Link.Connected
    fun hostNow(): Long = if (_source.value == Source.Phone) System.currentTimeMillis() else client?.hostNowMs() ?: System.currentTimeMillis()

    fun send(action: String, args: Map<String, Any?> = emptyMap()) {
        // Every write routes through here; without this the Mac source drops them silently.
        if (!canSend) { _toast.value = app.getString(R.string.link_cannot_send); return }
        val json = JSONObject(args).toString()
        if (_source.value == Source.Phone) local?.send("focus", action, json)?.let { claimed.clear(); _toast.value = ackText(it) }
        else client?.send("focus", action, json)
    }

    private fun claim(task: PTask): Boolean {
        if (!canSend) { _toast.value = app.getString(R.string.link_cannot_send); return false }
        return claimed.put(task.id, task.rev) != task.rev
    }

    fun complete(task: PTask): Undo? {
        if (!claim(task)) return null
        val on = task.id in _focus.value.selected
        send("completeTask", mapOf("taskId" to task.id, "on" to true, "rev" to task.rev))
        return Undo(task.id, mapOf("state" to task.state), on)
    }

    /** Puts tasks on a later day and takes them out of the session (ADR 0032). */
    fun defer(days: Map<Int, String>): List<Undo> {
        val f = _focus.value
        val tasks = days.keys.mapNotNull { f.byId[it] }.filter { claim(it) }
        val ops = tasks.map { JSONObject().put("action", "editTask").put("args", JSONObject().put("taskId", it.id).put("rev", it.rev).put("plannedOn", days[it.id])) }
        ops.chunked(BATCH_MAX).forEach { send("batch", mapOf("ops" to JSONArray(it))) }
        return tasks.map { t ->
            val on = t.id in f.selected
            if (on) send("toggleSelected", mapOf("taskId" to t.id))
            Undo(t.id, mapOf("plannedOn" to (t.plannedOn ?: JSONObject.NULL)), on)
        }
    }

    fun undo(changes: List<Undo>) {
        val f = _focus.value
        for (u in changes) {
            val t = f.byId[u.taskId] ?: continue
            claimed.remove(t.id)
            send("editTask", mapOf("taskId" to t.id, "rev" to t.rev) + u.fields)
            if (u.reselect && t.id !in f.selected) send("toggleSelected", mapOf("taskId" to t.id))
        }
    }

    /** Off the week, even when the task's parent holds a day (ADR 0030). */
    fun clearDay(taskId: Int) {
        val ops = try { JSONArray(planDay(stateJson ?: return, taskId.toULong(), null)) } catch (e: Exception) {
            Log.e("Pocketdesk", "plan day failed for task $taskId", e)
            _toast.value = app.getString(R.string.ack_failed)
            return
        }
        val all = List(ops.length()) { ops.getJSONObject(it) }
        all.chunked(BATCH_MAX).forEach { send("batch", mapOf("ops" to JSONArray(it))) }
    }

    /** The host's player only; the phone has none of its own (ADR 0029). */
    fun sendSound(action: String, args: Map<String, Any?> = emptyMap()) {
        if (_link.value != Link.Connected) { _toast.value = app.getString(R.string.link_cannot_send); return }
        client?.send("sound", action, JSONObject(args).toString())
    }

    /** Mac needs a paired host; otherwise the caller sends the person to pairing. */
    fun selectSource(s: Source): Boolean {
        if (s == Source.Mac && _host.value == null) return false
        _source.value = s
        prefs.edit().putString("source", s.name).apply()
        reload()
        return true
    }

    fun pair(inviteJson: String): Boolean = try {
        client?.beginPairing(inviteJson); _link.value = Link.Waiting; true
    } catch (e: Exception) { _toast.value = app.getString(R.string.pair_invite_invalid); false }

    fun forgetHost() { client?.forgetHost(); saveHost(null); everConnected = false; _link.value = Link.Unpaired; selectSource(Source.Phone) }
    fun toastShown() { _toast.value = null }

    companion object {
        const val PORT = 47870
        /** The core's cap on one `batch`. */
        private const val BATCH_MAX = 50
        private val MINUTE = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm")
    }
}
