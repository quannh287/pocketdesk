package dev.pocketdesk

import org.json.JSONObject

data class PTask(
    val id: Int, val title: String, val type: String, val state: String, val priority: Int, val parentId: Int?, val rev: Long = 0,
    val notes: String = "", val estimate: Double? = null, val completedWork: Double = 0.0, val iteration: String = "",
) {
    val isDone get() = state in DONE_STATES
}

private val DONE_STATES = setOf("Done", "Closed", "Removed")

/** Hours as "25m" or "1h05"; the host keeps hours like ADO (ADR 0010). */
fun duration(hours: Double): String {
    val m = Math.round(hours * 60).toInt()
    return if (m < 60) "${m}m" else "%dh%02d".format(m / 60, m % 60)
}

const val POMODORO_HOURS = 25.0 / 60
const val FOCUS_MS = 25 * 60_000L

/** Substring match, case and diacritics ignored: "dang nhap" finds "Sửa đăng nhập". */
fun searchMatch(text: String, query: String) = searchFold(text).contains(searchFold(query))

/** `đ` is one letter, not d + a mark, so NFD leaves it behind. */
private fun searchFold(s: String) =
    java.text.Normalizer.normalize(s.lowercase(), java.text.Normalizer.Form.NFD).replace("\\p{Mn}+".toRegex(), "").replace('đ', 'd')

fun PTask.matches(query: String) = searchMatch("$title #$id", query)

/** Progress of the sprint the session works in; `fraction` weighs each task by its estimate. */
data class Sprint(val name: String, val done: Int, val total: Int, val hoursLeft: Double, val fraction: Double) {
    val isComplete get() = done == total
}

/** "13,5": Vietnamese decimal comma, no trailing ",0". */
fun hoursText(h: Double) = "%.1f".format(java.util.Locale.ROOT, h).removeSuffix(".0").replace('.', ',')

/** The `focus` module snapshot (docs/protocol.md). */
data class FocusState(
    val tasks: List<PTask> = emptyList(),
    val selected: Set<Int> = emptySet(),
    val currentId: Int? = null,
    val done: Set<Int> = emptySet(),
    val mode: String = "pomodoro",
    val phase: String = "focus",
    val isFocusing: Boolean = false,
    val isRunning: Boolean = false,
    val endsAt: Long? = null,
    val startedAt: Long? = null,
    val remainingMs: Long = 0,
    val elapsedMs: Long = 0,
    val totalMs: Long = 0,
    val round: Int = 1,
    val overtime: Boolean = false,
    val pomodoros: Map<Int, Int> = emptyMap(),
    val sprintName: String = "",
) {
    val isPomodoro get() = mode == "pomodoro"
    // by lazy, not get(): these are read once per row per recomposition, and recomputing them made long lists drop frames.
    val openTasks by lazy { tasks.filter { !it.isDone } }
    val doneTasks by lazy { tasks.filter { it.isDone } }
    private val byParent by lazy { openTasks.filter { it.parentId != null }.groupBy { it.parentId!! } }
    val roots: List<PTask> by lazy {
        val ids = openTasks.mapTo(HashSet()) { it.id }
        openTasks.filter { it.parentId == null || it.parentId !in ids }
    }
    fun children(id: Int) = byParent[id].orEmpty()

    /** A root stays while it or a child matches, so a hit on a child keeps its parent for context. */
    fun matches(root: PTask, query: String) = root.matches(query) || children(root.id).any { it.matches(query) }
    val groups: List<Group> by lazy { roots.mapNotNull { root ->
        val kids = children(root.id)
        val items = (kids.ifEmpty { listOf(root) }).filter { it.id in selected }
        if (items.isEmpty()) null else Group(root.id, if (kids.isEmpty()) null else root, items)
    } }
    val focusTasks by lazy { groups.flatMap { it.items } }
    val current get() = tasks.firstOrNull { it.id == currentId }

    /** The current task's iteration, else the most common one. Without any iteration (local todos) the whole list is the sprint, named ""; null only when there are no tasks. */
    val sprint: Sprint? by lazy {
        val path = current?.iteration?.takeIf { it.isNotEmpty() }
            ?: tasks.map { it.iteration }.filter { it.isNotEmpty() }.groupingBy { it }.eachCount().maxByOrNull { it.value }?.key
            ?: ""
        val inSprint = if (path.isEmpty()) tasks else tasks.filter { it.iteration == path }
        if (inSprint.isEmpty()) return@lazy null
        val (finished, open) = inSprint.partition { it.isDone || it.id in done }
        val planned = inSprint.sumOf { it.estimate ?: 0.0 }
        val doneHours = finished.sumOf { it.estimate ?: 0.0 }
        Sprint(
            if (path.isEmpty()) sprintName else path.substringAfterLast('\\').substringAfterLast('/'), finished.size, inSprint.size,
            open.sumOf { maxOf(0.0, (it.estimate ?: 0.0) - it.completedWork) },
            if (planned > 0) doneHours / planned else finished.size.toDouble() / inSprint.size,
        )
    }

    /** Milliseconds past the round, once 25:00 is gone. */
    fun overtime(hostNow: Long) = maxOf(0, elapsed(hostNow) - FOCUS_MS)

    fun remaining(hostNow: Long) = if (isRunning && isPomodoro && endsAt != null) maxOf(0, endsAt - hostNow) else remainingMs
    fun elapsed(hostNow: Long) = if (isRunning && startedAt != null) maxOf(0, hostNow - startedAt) else elapsedMs

    data class Group(val id: Int, val parent: PTask?, val items: List<PTask>)

    companion object {
        fun parse(json: String): FocusState {
            val o = JSONObject(json)
            fun ints(k: String) = o.optJSONArray(k)?.let { a -> (0 until a.length()).map { a.getInt(it) } }.orEmpty()
            fun long(k: String) = if (o.isNull(k)) null else o.optLong(k)
            val ts = o.optJSONArray("tasks")?.let { a ->
                (0 until a.length()).map {
                    val t = a.getJSONObject(it)
                    PTask(t.getInt("id"), t.getString("title"), t.optString("type"), t.optString("state"), t.optInt("priority", 2),
                        if (t.isNull("parentId")) null else t.optInt("parentId"), t.optLong("rev"),
                        t.optString("notes"), if (t.isNull("estimate")) null else t.optDouble("estimate"), t.optDouble("completedWork", 0.0), t.optString("iteration"))
                }
            }.orEmpty()
            val pom = o.optJSONObject("pomodoros")?.let { p -> p.keys().asSequence().associate { it.toInt() to p.getInt(it) } }.orEmpty()
            return FocusState(
                ts, ints("selected").toSet(), if (o.isNull("currentId")) null else o.optInt("currentId"), ints("done").toSet(),
                o.optString("mode", "pomodoro"), o.optString("phase", "focus"), o.optBoolean("isFocusing"), o.optBoolean("isRunning"),
                long("endsAt"), long("startedAt"), o.optLong("remainingMs"), o.optLong("elapsedMs"), o.optLong("totalMs"),
                o.optInt("round", 1), o.optBoolean("overtime"), pom, o.optString("sprintName"),
            )
        }
    }
}

/** Where the shown list lives (ADR 0009): the phone's own list, or the paired Mac's. */
enum class Source { Phone, Mac }

enum class Link { Unpaired, Waiting, Connected, Lost, UpdateRequired }

fun clock(ms: Long, countingDown: Boolean): String {
    val s = if (countingDown) Math.ceil(ms / 1000.0).toLong() else ms / 1000
    return "%02d:%02d".format(s / 60, s % 60)
}

/** The `sound` module snapshot: a mirror of the host's player (ADR 0029). */
data class SoundState(
    val available: Boolean = false,
    val playing: Boolean = false,
    val preset: String? = null,
    val presets: List<String> = emptyList(),
    val master: Float = 0.7f,
    val hushed: Boolean = false,
    val tick: Boolean = false,
    val hushOnBreak: Boolean = true,
) {
    companion object {
        fun parse(json: String): SoundState {
            val o = JSONObject(json)
            val names = o.optJSONArray("presets")
            return SoundState(
                available = o.optBoolean("available"),
                playing = o.optBoolean("playing"),
                preset = if (o.isNull("preset")) null else o.optString("preset"),
                presets = List(names?.length() ?: 0) { names!!.getString(it) },
                master = o.optDouble("master", 0.7).toFloat(),
                hushed = o.optBoolean("hushed"),
                tick = o.optBoolean("tick"),
                hushOnBreak = o.optBoolean("hushOnBreak", true),
            )
        }
    }
}
