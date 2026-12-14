package dev.shieldbridge

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * The show tracker (0.2.8): the person's Simkl library on the Shield, with
 * the next episode of each show, when new ones air, and episodes marked
 * watched by themselves when they finish playing on the Shield.
 *
 *  - Library: GET /sync/all-items/shows, fetched again only when
 *    /sync/activities says something changed (Simkl's own rule), checked
 *    every 30 minutes and after every change made here. When an episode airs,
 *    Simkl moves activities too, so a new episode shows up within the half hour.
 *  - Air dates: Simkl's public calendar file (yesterday plus 33 days), every 6 hours.
 *  - Auto-mark: what plays on the Shield (media sessions, as Now Playing) is
 *    followed; a show from the library that plays to the credits with a
 *    season and episode in its title is marked watched. When the app does
 *    not say which episode, or the show is not in the library, the touch
 *    page asks instead ("pending").
 *
 * All of it runs on one background thread started by BridgeService.
 */
object ShowTracker {

    private const val TAG = "ShowTracker"
    private const val SYNC_MS = 45 * 60_000L        // activities check; Simkl's free allowance is 500 calls a day
    private const val CALENDAR_MS = 6 * 3600_000L
    private const val WATCH_TICK_MS = 15_000L
    private const val GONE_MS = 90_000L
    private const val LIB_FILE = "shows-library.json"
    private const val CAL_FILE = "shows-calendar.json"
    private const val RECS_FILE = "shows-recs.json"
    private const val DETAILS_FILE = "shows-details.json"
    private const val RECS_MS = 24 * 3600_000L
    private const val DETAILS_MS = 7 * 24 * 3600_000L

    private val lock = Any()
    @Volatile private var started = false
    private lateinit var app: Context
    private lateinit var simkl: Simkl

    // library and calendar
    private var shows: List<ShowRules.Show> = emptyList()
    private var syncedMs = 0L
    private var snapshotAll = ""
    private var calendar: JSONObject? = null
    private var calendarMs = 0L
    private var lastError = ""
    @Volatile private var syncWanted = true
    /** Sync no earlier than this: edits in a row are let settle first (one activities call, not one per tap). */
    @Volatile private var syncNotBeforeMs = 0L
    /** Simkl's daily allowance for this user is spent until this time (0: fine). */
    @Volatile private var quotaUntilMs = 0L

    // the write queue (0.2.13): every change to Simkl goes out from here, one POST a second,
    // retried quietly on a rate limit, so a burst of taps on the page never fails
    private class Write(val label: String, val run: () -> Unit) { var attempts = 0; var notBeforeMs = 0L }
    private val writes = ArrayDeque<Write>()
    private var lastPostMs = 0L
    private const val POST_GAP_MS = 1_100L

    // recommendations (0.2.10): built from the library, kept as ready-to-serve JSON
    private var recsDoc: JSONObject? = null
    private var recsMs = 0L
    private var details = JSONObject()          // simkl id -> trimmed GET /tv/{id} record + fetchedMs
    @Volatile private var recsWanted = false
    private val recsLock = Any()

    // sign-in
    private var device: Simkl.DeviceCode? = null
    private var deviceNextPollMs = 0L
    private var deviceInterval = 5
    private var linkState = "idle"       // idle | pending | expired | error
    private var linkError = ""

    // auto-mark
    class Pending(val id: String, val showId: Long, val title: String, val poster: String, val episode: ShowRules.Episode?,
                  val ids: JSONObject, val year: Int, val app: String, val addFirst: Boolean, val atMs: Long, val kind: String = ShowRules.SHOW)
    class Mark(val showId: Long, val title: String, val episode: ShowRules.Episode, val atMs: Long, val auto: Boolean, val app: String)

    private val pending = ArrayList<Pending>()
    private val recent = ArrayList<Mark>()

    private class Watch(val key: String, val pkg: String, val app: String, val title: String?, val subtitle: String?,
                        val artist: String?, val album: String?) {
        var playedMs = 0L
        var maxPosMs = 0L
        var durationMs = 0L
        var lastSeenMs = 0L
        var lastTickMs = 0L
    }
    private var watch: Watch? = null

    // ------------------------------------------------------------------ start

    fun start(ctx: Context) {
        synchronized(lock) {
            if (started) return
            started = true
            app = ctx.applicationContext
            simkl = Simkl(app)
            load()
        }
        Thread({ loop() }, "show-tracker").apply { isDaemon = true }.start()
    }

    private fun loop() {
        var lastWatch = 0L
        while (true) {
            try {
                val now = System.currentTimeMillis()
                pollLink(now)
                if (simkl.linked()) {
                    runWrites(now)
                    val idle = synchronized(writes) { writes.isEmpty() } && now >= syncNotBeforeMs && now >= quotaUntilMs
                    val low = simkl.remaining in 0..24   // keep the last calls for what the person does
                    if (idle && (syncWanted || (!low && now - syncedMs > SYNC_MS))) sync(false)
                    if (now - calendarMs > CALENDAR_MS) fetchCalendar()
                    if (now - lastWatch >= WATCH_TICK_MS) { lastWatch = now; watchTick(now) }
                    if (idle && (recsWanted || (now - recsMs > RECS_MS && shows.isNotEmpty()))) buildRecs()
                }
            } catch (t: Throwable) {
                Log.w(TAG, "loop", t)
            }
            try { Thread.sleep(2_500L) } catch (e: InterruptedException) { return }
        }
    }

    // ------------------------------------------------------------------ settings

    fun configure(clientId: String?, autoMark: String?) {
        if (clientId != null) {
            val before = simkl.clientId()
            simkl.setClientId(clientId)
            if (before != simkl.clientId()) synchronized(lock) { device = null; linkState = "idle"; shows = emptyList(); snapshotAll = ""; save() }
        }
        if (autoMark != null && autoMark in setOf("auto", "ask", "off")) prefs().edit().putString("autoMark", autoMark).apply()
    }

    private fun prefs() = app.getSharedPreferences("shows", Context.MODE_PRIVATE)
    private fun autoMark(): String = prefs().getString("autoMark", "auto") ?: "auto"

    // ------------------------------------------------------------------ sign-in

    fun startLink(): JSONObject {
        if (simkl.clientId().isEmpty()) throw Simkl.Failure(0, "Set the Simkl Client ID first (Shield Stream driver property, or POST /api/shows/config)")
        val d = simkl.startDevice()
        synchronized(lock) {
            device = d
            deviceInterval = d.intervalS
            deviceNextPollMs = System.currentTimeMillis() + d.intervalS * 1000L
            linkState = "pending"
            linkError = ""
        }
        return linkJson()
    }

    fun cancelLink() = synchronized(lock) { device = null; linkState = "idle" }

    private fun pollLink(now: Long) {
        val d = synchronized(lock) { if (linkState != "pending") null else device } ?: return
        if (now < deviceNextPollMs) return
        // give up a minute before Simkl does: a "no" on the approval page never reaches us
        if (now > d.expiresAtMs - 60_000L) {
            synchronized(lock) { linkState = "expired"; device = null }
            return
        }
        val r = try { simkl.pollDevice(d.deviceCode) } catch (e: Exception) {
            synchronized(lock) { linkState = "error"; linkError = e.message ?: "sign-in failed"; device = null }
            return
        }
        synchronized(lock) {
            when (r) {
                "ok" -> { linkState = "idle"; device = null; syncWanted = true; snapshotAll = "" }
                "slow_down" -> deviceInterval += 5
                "expired" -> { linkState = "expired"; device = null }
            }
            deviceNextPollMs = System.currentTimeMillis() + deviceInterval * 1000L
        }
        if (r == "ok") {
            try { simkl.setUserName(ShowRules.str(simkl.userSettings().optJSONObject("user"), "name")) } catch (e: Exception) { }
        }
    }

    fun unlink() {
        synchronized(writes) { writes.clear() }
        simkl.revoke()
        synchronized(lock) { shows = emptyList(); snapshotAll = ""; syncedMs = 0L; pending.clear(); recent.clear(); recsDoc = null; recsMs = 0L; save() }
        try { simkl.file(RECS_FILE).delete(); simkl.file(DETAILS_FILE).delete() } catch (e: Exception) { }
    }

    private fun linkJson(): JSONObject = synchronized(lock) {
        val d = device
        JSONObject().put("state", linkState).put("error", linkError)
            .put("userCode", d?.userCode ?: "").put("url", d?.url ?: "https://simkl.com/pin")
            .put("urlComplete", d?.urlComplete ?: "")
            .put("secondsLeft", if (d == null) 0 else ((d.expiresAtMs - System.currentTimeMillis()) / 1000L).coerceAtLeast(0))
    }

    // ------------------------------------------------------------------ sync

    /** Asks for a sync once the edits settle (6 s after the last one). */
    fun requestSync() { syncWanted = true; syncNotBeforeMs = System.currentTimeMillis() + 20_000L }

    // ------------------------------------------------------------------ the write queue

    private fun enqueue(label: String, run: () -> Unit) {
        synchronized(writes) { writes.addLast(Write(label, run)) }
    }

    fun writesPending(): Int = synchronized(writes) { writes.size }

    /** Sends the next queued change when a second has passed since the last one. */
    private fun runWrites(now: Long) {
        if (now < quotaUntilMs) return
        val w = synchronized(writes) { writes.firstOrNull() } ?: return
        if (now < w.notBeforeMs || now - lastPostMs < POST_GAP_MS) return
        try {
            w.run()
            lastPostMs = System.currentTimeMillis()
            synchronized(writes) { writes.remove(w) }
            synchronized(lock) { if (lastError.startsWith("Saving")) lastError = "" }
            requestSync()
        } catch (e: Exception) {
            lastPostMs = System.currentTimeMillis()
            w.attempts++
            val f = e as? Simkl.Failure
            val text = f?.message ?: ""
            when {
                f != null && f.code == 429 && text.contains("limit_exceeded") -> {
                    // the daily allowance (free accounts: 500 calls) is spent; Simkl says for how long
                    val secs = Regex("retry_after\\D*(\\d+)").find(text)?.groupValues?.get(1)?.toLongOrNull() ?: simkl.lastRetryAfter.takeIf { it > 0 } ?: 3600L
                    quotaUntilMs = System.currentTimeMillis() + secs * 1000L
                    synchronized(lock) { lastError = "Simkl's daily limit for your account is used up; changes resume in about ${(secs / 60).coerceAtLeast(1)} min" }
                    w.notBeforeMs = quotaUntilMs
                }
                f != null && (f.code == 429 || (f.code == 400 && text.contains("RATE_LIMIT", ignoreCase = true)) || f.code == 412) && w.attempts <= 8 -> {
                    // too fast, or Simkl's 20-second lock on history writes: wait and try again, nobody is told
                    w.notBeforeMs = System.currentTimeMillis() + minOf(2_000L * w.attempts, 25_000L)
                    synchronized(lock) { lastError = "Saving to Simkl… (${w.label})" }
                }
                e is java.io.IOException && w.attempts <= 5 -> {
                    w.notBeforeMs = System.currentTimeMillis() + 5_000L * w.attempts
                    synchronized(lock) { lastError = "Saving to Simkl… (no connection)" }
                }
                else -> {
                    Log.w(TAG, "write failed: ${w.label}", e)
                    synchronized(writes) { writes.remove(w) }
                    synchronized(lock) { lastError = "Simkl refused ${w.label}: " + simklText(text.ifEmpty { e.message ?: "failed" }).take(160) }
                    requestSync()   // put the local copy right again
                }
            }
        }
    }

    private fun simklText(m: String): String = try {
        JSONObject(m).let { o -> o.optString("error_description").ifEmpty { o.optString("message").ifEmpty { o.optString("error") } } }.ifEmpty { m }
    } catch (x: Exception) { m }

    /** Library sync, gated by /sync/activities; only the types whose activity moved are fetched. force skips the gate. */
    fun sync(force: Boolean) {
        syncWanted = false
        try {
            val act = simkl.activities()
            val all = ShowRules.str(act, "all")
            val perType = mapOf("shows" to "tv_shows", "anime" to "anime", "movies" to "movies").mapValues { (_, k) -> act.optJSONObject(k)?.toString() ?: "" }
            val key = "$all|" + perType.values.joinToString("|")
            val oldKey = synchronized(lock) { snapshotAll }
            if (!force && key == oldKey && shows.isNotEmpty()) {
                synchronized(lock) { syncedMs = System.currentTimeMillis(); lastError = "" }
                return
            }
            val oldParts = oldKey.split("|").drop(1)
            val haveLib = synchronized(lock) { lastLib }
            val lib: JSONObject = if (force || haveLib == null || oldParts.size != 3) simkl.library() else {
                // fetch only what moved
                val out = JSONObject()
                perType.keys.forEachIndexed { i, type ->
                    out.put(type, if (perType[type] != oldParts[i] || !haveLib.has(type)) simkl.library(type).optJSONArray(type) ?: JSONArray() else haveLib.optJSONArray(type) ?: JSONArray())
                }
                out
            }
            val list = ShowRules.parseLibrary(lib)
            val changed = synchronized(lock) {
                val before = shows.map { Triple(it.id, it.status, it.rating) }.toSet()
                shows = list
                snapshotAll = key
                syncedMs = System.currentTimeMillis()
                lastError = ""
                save(lib)
                before != list.map { Triple(it.id, it.status, it.rating) }.toSet()
            }
            if (changed) recsWanted = true
            if (simkl.userName().isEmpty()) {
                try { simkl.setUserName(ShowRules.str(simkl.userSettings().optJSONObject("user"), "name")) } catch (e: Exception) { }
            }
        } catch (e: Exception) {
            val f = e as? Simkl.Failure
            if (f != null && f.code == 429 && (f.message ?: "").contains("limit_exceeded")) {
                val secs = simkl.lastRetryAfter.takeIf { it > 0 } ?: 3600L
                quotaUntilMs = System.currentTimeMillis() + secs * 1000L
                synchronized(lock) { lastError = "Simkl's daily limit for your account is used up; back in about ${(secs / 60).coerceAtLeast(1)} min (resets at midnight US Eastern)"; syncedMs = System.currentTimeMillis() }
            } else {
                synchronized(lock) { lastError = "Simkl: " + simklText(e.message ?: e.javaClass.simpleName).take(200); syncedMs = System.currentTimeMillis() - SYNC_MS + 5 * 60_000L }
            }
            Log.w(TAG, "sync failed", e)
        }
    }

    private fun fetchCalendar() {
        try {
            // TV, anime and movies are three files; one merged "calendar" array is kept
            val tv = JSONObject(simkl.calendarText())
            val merged = tv.optJSONArray("calendar") ?: JSONArray()
            for (kind in listOf(ShowRules.ANIME, ShowRules.MOVIE)) {
                try {
                    val more = JSONObject(simkl.calendarText(kind)).optJSONArray("calendar") ?: JSONArray()
                    for (i in 0 until more.length()) merged.put(more.get(i))
                } catch (e: Exception) { Log.w(TAG, "$kind calendar", e) }
            }
            val o = JSONObject().put("calendar", merged)
            val text = o.toString()
            synchronized(lock) { calendar = o; calendarMs = System.currentTimeMillis() }
            try { simkl.file(CAL_FILE).writeText(text) } catch (e: Exception) { }
            prefs().edit().putLong("calendarMs", calendarMs).apply()
        } catch (e: Exception) {
            synchronized(lock) { calendarMs = System.currentTimeMillis() - CALENDAR_MS + 30 * 60_000L }
            Log.w(TAG, "calendar failed", e)
        }
    }

    private fun load() {
        try {
            val f = simkl.file(LIB_FILE)
            if (f.exists()) {
                val o = JSONObject(f.readText())
                shows = ShowRules.parseLibrary(o.optJSONObject("library"))
                snapshotAll = o.optString("snapshot", "")
                syncedMs = 0L     // check activities soon after a restart
            }
        } catch (e: Exception) { Log.w(TAG, "load library", e) }
        try {
            val f = simkl.file(CAL_FILE)
            if (f.exists()) {
                calendar = JSONObject(f.readText())
                calendarMs = prefs().getLong("calendarMs", 0L)
            }
        } catch (e: Exception) { Log.w(TAG, "load calendar", e) }
        try {
            val f = simkl.file(RECS_FILE)
            if (f.exists()) { recsDoc = JSONObject(f.readText()); recsMs = recsDoc?.optLong("builtMs", 0L) ?: 0L }
            val g = simkl.file(DETAILS_FILE)
            if (g.exists()) details = JSONObject(g.readText())
        } catch (e: Exception) { Log.w(TAG, "load recs", e) }
    }

    // ------------------------------------------------------------------ recommendations

    /**
     * Rebuilds the two lists: "because you watched" from the seeds' Simkl
     * records (one GET /tv/{id} per seed, cached a week), and this week's
     * trending shows from Simkl's public file. Runs on the tracker thread,
     * or on a request thread for an on-demand refresh; never both at once.
     */
    // ids the person said "not interested" to: never suggested again (kept in prefs, survives rebuilds)
    private fun hidden(): MutableSet<Long> {
        val out = LinkedHashSet<Long>()
        try { val a = JSONArray(prefs().getString("hiddenRecs", "[]") ?: "[]"); for (i in 0 until a.length()) out.add(a.getLong(i)) } catch (e: Exception) { }
        return out
    }
    private fun saveHidden(set: Set<Long>) = prefs().edit().putString("hiddenRecs", JSONArray(set.toList()).toString()).apply()

    /** Hides one recommendation for good (or, with hide=false, shows it again). The lists are filtered at once. */
    fun hideRec(id: Long, hide: Boolean = true) {
        val h = hidden()
        if (hide) h.add(id) else h.remove(id)
        saveHidden(h)
        synchronized(lock) {
            val d = recsDoc ?: return
            for (k in listOf("recs", "trending")) {
                val src = d.optJSONArray(k) ?: continue
                val keep = JSONArray()
                for (i in 0 until src.length()) { val o = src.optJSONObject(i) ?: continue; if (o.optLong("id") !in h) keep.put(o) }
                d.put(k, keep)
            }
            d.put("hiddenCount", h.size)
        }
        if (!hide) recsWanted = true
    }

    fun unhideAll() { saveHidden(emptySet()); recsWanted = true }

    fun buildRecs(force: Boolean = false) {
        if (!simkl.linked()) return
        synchronized(recsLock) {
            recsWanted = false
            val now = System.currentTimeMillis()
            val lib = synchronized(lock) { shows }
            val hidden = hidden()
            val seeds = Recs.seeds(lib, now)
            val have = HashMap<Long, JSONObject>()
            var error = ""
            for (seed in seeds) {
                val cached = details.optJSONObject(seed.id.toString())
                if (!force && cached != null && now - cached.optLong("fetchedMs", 0L) < DETAILS_MS) { have[seed.id] = cached; continue }
                try {
                    val d = Recs.trimDetails(simkl.showDetails(seed.id, seed.kind)).put("fetchedMs", now)
                    details.put(seed.id.toString(), d)
                    have[seed.id] = d
                } catch (e: Exception) {
                    Log.w(TAG, "details ${seed.id}", e)
                    error = "Simkl: " + (e.message ?: "failed").take(160)
                    if (cached != null) have[seed.id] = cached
                    if (e is Simkl.Failure && e.code == 429) break
                }
            }
            // drop cached records of shows that are no longer seeds, so the file stays small
            val keep = seeds.map { it.id.toString() }.toSet()
            for (k in details.keys().asSequence().toList()) if (k !in keep) details.remove(k)
            val exclude = lib.map { it.id }.toSet() + hidden
            val recs = Recs.build(seeds, have, exclude)
            // one trending list: TV and movies taking turns, anime too for someone who tracks anime
            val kinds = listOf(ShowRules.SHOW, ShowRules.MOVIE) + (if (lib.any { it.kind == ShowRules.ANIME }) listOf(ShowRules.ANIME) else emptyList())
            var trendingFailed = false
            val lists = kinds.map { kind ->
                try { Recs.trending(simkl.trending(kind), exclude, kind = kind) } catch (e: Exception) {
                    Log.w(TAG, "trending $kind", e)
                    if (error.isEmpty()) error = "Simkl trending: " + (e.message ?: "failed").take(160)
                    trendingFailed = true
                    emptyList()
                }
            }
            val trending = if (trendingFailed && lists.all { it.isEmpty() }) synchronized(lock) { recsDoc?.optJSONArray("trending") } ?: JSONArray()   // keep last week's list
                else ShowRules.jsonArray(Recs.interleave(lists).map { Recs.toJson(it) })
            val doc = JSONObject().put("builtMs", now).put("error", error)
                .put("seeds", JSONArray(seeds.filter { it.weight > 0 }.map { it.title }))
                .put("recs", ShowRules.jsonArray(recs.map { Recs.toJson(it) }))
                .put("trending", trending)
                .put("hiddenCount", hidden.size)
            synchronized(lock) { recsDoc = doc; recsMs = now }
            try { simkl.file(RECS_FILE).writeText(doc.toString()); simkl.file(DETAILS_FILE).writeText(details.toString()) } catch (e: Exception) { Log.w(TAG, "save recs", e) }
        }
    }

    fun requestRecs() { recsWanted = true }

    /** The recommendation lists as last built (empty lists with building=true until the first build is done). */
    fun recs(): JSONObject {
        val d = synchronized(lock) { recsDoc }
        val out = JSONObject().put("linked", simkl.linked()).put("building", d == null && simkl.linked())
        if (d == null) return out.put("builtMs", 0L).put("seeds", JSONArray()).put("recs", JSONArray()).put("trending", JSONArray()).put("hiddenCount", hidden().size).put("error", "")
        for (k in d.keys()) out.put(k, d.get(k))
        return out
    }

    private fun recsCount(): Int = synchronized(lock) { recsDoc?.optJSONArray("recs")?.length() ?: 0 }

    /** Rates a show 1-10 on Simkl; 0 clears the rating. */
    fun rate(showId: Long, rating: Int) {
        if (rating !in 0..10) throw Simkl.Failure(400, "rating is 1 to 10, or 0 to clear")
        val s = find(showId)
        enqueue("rating of " + (s?.title ?: showId)) { simkl.rate(idsOf(showId), rating, s?.kind ?: ShowRules.SHOW) }
        synchronized(lock) { shows = shows.map { if (it.id == showId) it.copy(rating = rating, ratedMs = System.currentTimeMillis()) else it } }
        recsWanted = true
        requestSync()
    }

    private var lastLib: JSONObject? = null
    private fun save(lib: JSONObject? = null) {
        if (lib != null) lastLib = lib
        try {
            val f = simkl.file(LIB_FILE)
            if (shows.isEmpty() && lib == null) { f.delete(); return }
            val o = JSONObject().put("library", lastLib ?: JSONObject()).put("snapshot", snapshotAll)
            f.writeText(o.toString())
        } catch (e: Exception) { Log.w(TAG, "save", e) }
    }

    // ------------------------------------------------------------------ reading

    private fun rows(now: Long): List<ShowRules.Show> = synchronized(lock) {
        val ids = shows.map { it.id }.toSet()
        val up = ShowRules.upcoming(calendar, ids, now)
        ShowRules.sorted(shows.map { s -> up[s.id]?.let { s.copy(upcoming = it) } ?: s }, now)
    }

    fun state(): JSONObject {
        val now = System.currentTimeMillis()
        val list = rows(now)
        val arr = JSONArray()
        list.forEach { arr.put(ShowRules.toJson(it, now)) }
        return synchronized(lock) {
            JSONObject()
                .put("configured", simkl.clientId().isNotEmpty())
                .put("linked", simkl.linked())
                .put("canWrite", simkl.scope().contains("media:write") || simkl.scope().isEmpty())
                .put("user", simkl.userName())
                .put("link", linkJsonUnlocked())
                .put("shows", arr)
                .put("newCount", list.count { it.isNew(now) })
                .put("syncedMs", syncedMs)
                .put("calendarMs", calendarMs)
                .put("error", lastError)
                .put("autoMark", autoMark())
                .put("pending", pendingJson())
                .put("recent", recentJson())
                .put("recsCount", recsCount())
                .put("recsMs", recsMs)
                .put("saving", writesPending())
                .put("quotaLeft", simkl.remaining)
                .put("quotaUntilMs", quotaUntilMs)
        }
    }

    private fun linkJsonUnlocked(): JSONObject {
        val d = device
        return JSONObject().put("state", linkState).put("error", linkError)
            .put("userCode", d?.userCode ?: "").put("url", d?.url ?: "https://simkl.com/pin")
            .put("urlComplete", d?.urlComplete ?: "")
            .put("secondsLeft", if (d == null) 0 else ((d.expiresAtMs - System.currentTimeMillis()) / 1000L).coerceAtLeast(0))
    }

    /** Small answer for the driver's programming variables. */
    fun summary(): JSONObject {
        val now = System.currentTimeMillis()
        val list = rows(now).filter { it.isNew(now) }
        val arr = JSONArray()
        list.forEach { s -> arr.put(JSONObject().put("id", s.id).put("title", s.title).put("label", s.next?.let { s.epLabel(it) } ?: "").put("airedMs", s.nextAiredMs)) }
        return synchronized(lock) {
            JSONObject().put("linked", simkl.linked()).put("newCount", list.size).put("new", arr)
                .put("pendingCount", pending.size).put("syncedMs", syncedMs).put("error", lastError)
                .put("recsCount", recsCount()).put("quotaLeft", simkl.remaining).put("saving", writesPending())
        }
    }

    private fun pendingJson(): JSONArray {
        val a = JSONArray()
        pending.forEach { p ->
            a.put(JSONObject().put("id", p.id).put("showId", p.showId).put("title", p.title).put("poster", p.poster)
                .put("label", p.episode?.label(p.kind) ?: "").put("app", p.app).put("add", p.addFirst).put("atMs", p.atMs).put("kind", p.kind))
        }
        return a
    }

    private fun recentJson(): JSONArray {
        val a = JSONArray()
        recent.forEach { m ->
            a.put(JSONObject().put("showId", m.showId).put("title", m.title).put("label", m.episode.label(find(m.showId)?.kind ?: ShowRules.SHOW))
                .put("season", m.episode.season).put("episode", m.episode.number)
                .put("atMs", m.atMs).put("auto", m.auto).put("app", m.app))
        }
        return a
    }

    /** One Simkl search over TV, anime and movies (anime movies left out), results flagged with kind. */
    fun search(q: String): JSONArray {
        if (System.currentTimeMillis() < quotaUntilMs) throw Simkl.Failure(429, "{\"error\":\"user_limit_exceeded\"}")
        val inLib = synchronized(lock) { shows.associateBy { it.id } }
        val out = JSONArray()
        val seen = HashSet<Long>()
        val src = simkl.search(q, "all")
        for (i in 0 until src.length()) {
            val o = src.optJSONObject(i) ?: continue
            val ids = o.optJSONObject("ids") ?: continue
            val id = ids.optLong("simkl_id", ids.optLong("simkl", 0L))
            if (id <= 0 || !seen.add(id)) continue
            val kind = when (ShowRules.str(o, "endpoint_type")) { "anime" -> ShowRules.ANIME; "movies", "movie" -> ShowRules.MOVIE; else -> ShowRules.SHOW }
            if (kind == ShowRules.ANIME && ShowRules.str(o, "type") == "movie") continue
            out.put(JSONObject().put("id", id).put("title", ShowRules.str(o, "title")).put("year", o.optInt("year", 0))
                .put("poster", ShowRules.posterUrl(ShowRules.str(o, "poster"))).put("kind", kind)
                .put("status", inLib[id]?.status ?: ""))
        }
        return out
    }

    // ------------------------------------------------------------------ changes

    private fun idsOf(showId: Long): JSONObject = JSONObject().put("simkl", showId)

    fun find(showId: Long): ShowRules.Show? = synchronized(lock) { shows.firstOrNull { it.id == showId } }

    /** Marks one episode watched (or, with remove, unwatched). Episode null = the show's next one. */
    fun markWatched(showId: Long, ep: ShowRules.Episode?, remove: Boolean = false, auto: Boolean = false, appName: String = ""): ShowRules.Episode {
        val show = find(showId)
        if (show?.kind == ShowRules.MOVIE) {
            // a movie: watched or not, no episodes
            val e = ShowRules.Episode(0, 0)
            val at = System.currentTimeMillis()
            enqueue((if (remove) "unmark " else "mark ") + show.title) { simkl.markMovie(idsOf(showId), at, remove) }
            synchronized(lock) {
                if (!remove) {
                    recent.add(0, Mark(showId, show.title, e, System.currentTimeMillis(), auto, appName))
                    while (recent.size > 10) recent.removeAt(recent.size - 1)
                } else recent.removeAll { it.showId == showId }
                pending.removeAll { it.showId == showId }
                shows = shows.map { if (it.id == showId) it.copy(status = if (remove) "plantowatch" else "completed", watched = if (remove) 0 else 1, lastWatchedMs = if (remove) 0L else System.currentTimeMillis()) else it }
            }
            recsWanted = true
            requestSync()
            return e
        }
        val e = ep ?: show?.next ?: throw Simkl.Failure(400, "no next episode to mark")
        val kind = show?.kind ?: ShowRules.SHOW
        val at = System.currentTimeMillis()
        enqueue((if (remove) "unmark " else "mark ") + (show?.title ?: "") + " " + e.label(kind)) { simkl.markEpisodes(idsOf(showId), listOf(e), at, remove, kind) }
        synchronized(lock) {
            if (!remove) {
                recent.add(0, Mark(showId, show?.title ?: "", e, System.currentTimeMillis(), auto, appName))
                while (recent.size > 10) recent.removeAt(recent.size - 1)
            } else {
                recent.removeAll { it.showId == showId && it.episode == e }
            }
            pending.removeAll { it.showId == showId && (it.episode == null || it.episode == e) }
            // show the change before the next sync comes back
            if (show != null && !remove && show.next == e) {
                shows = shows.map { if (it.id == showId) it.copy(last = e, next = null, nextAiredMs = 0L, nextTitle = "", watched = it.watched + 1, lastWatchedMs = System.currentTimeMillis()) else it }
            }
        }
        requestSync()
        return e
    }

    fun setStatus(showId: Long, to: String) {
        if (to !in setOf("watching", "plantowatch", "hold", "dropped", "completed")) throw Simkl.Failure(400, "unknown status $to")
        val s = find(showId)
        enqueue("status of " + (s?.title ?: showId)) { simkl.moveTo(idsOf(showId), to, kind = s?.kind ?: ShowRules.SHOW) }
        synchronized(lock) { shows = shows.map { if (it.id == showId) it.copy(status = to) else it } }
        recsWanted = true
        requestSync()
    }

    fun remove(showId: Long) {
        val s = find(showId)
        enqueue("remove " + (s?.title ?: showId)) { simkl.removeShow(idsOf(showId), s?.kind ?: ShowRules.SHOW) }
        synchronized(lock) { shows = shows.filter { it.id != showId } }
        recsWanted = true
        requestSync()
    }

    /** Adds a show by any id Simkl knows (simkl, imdb, tmdb, tvdb), with title and year as a fallback. */
    fun add(ids: JSONObject, title: String, year: Int, to: String, kind: String = ShowRules.SHOW): String {
        if (ids.length() == 0 && title.isEmpty()) throw Simkl.Failure(400, "give an id or a title")
        val dest = if (to in setOf("watching", "plantowatch", "hold", "completed")) to else "watching"
        enqueue("add " + title.ifEmpty { ids.toString() }) { simkl.moveTo(ids, dest, title, year, kind) }
        requestSync()
        return "queued"
    }

    fun resolvePending(id: String, confirm: Boolean): Boolean {
        val p = synchronized(lock) { pending.firstOrNull { it.id == id } } ?: return false
        if (confirm) {
            val ep = p.episode ?: find(p.showId)?.next ?: (if (p.kind == ShowRules.MOVIE) ShowRules.Episode(0, 0) else null) ?: throw Simkl.Failure(400, "no episode to mark")
            if (p.addFirst) enqueue("add " + p.title) { simkl.moveTo(p.ids, if (p.kind == ShowRules.MOVIE) "completed" else "watching", p.title, p.year, p.kind) }
            enqueue("mark " + p.title + " " + ep.label(p.kind)) { simkl.markEpisodes(p.ids, listOf(ep), p.atMs, false, p.kind) }
            synchronized(lock) {
                recent.add(0, Mark(p.showId, p.title, ep, System.currentTimeMillis(), false, p.app))
                while (recent.size > 10) recent.removeAt(recent.size - 1)
            }
            requestSync()
        }
        synchronized(lock) { pending.removeAll { it.id == id } }
        return true
    }

    // ------------------------------------------------------------------ auto-mark

    private fun watchTick(now: Long) {
        if (autoMark() == "off") { watch = null; return }
        val info = try { NowPlaying.read(app) } catch (e: Exception) { null }
        val live = info != null && !info.title.isNullOrBlank() && info.state in setOf("playing", "paused", "buffering", "seeking")
        val cur = watch
        if (!live) {
            if (cur != null && now - cur.lastSeenMs > GONE_MS) { watch = null; finish(cur) }
            return
        }
        info!!
        val key = "${info.pkg}|${info.title}|${info.subtitle}"
        var w = cur
        if (w == null || w.key != key) {
            if (w != null) finish(w)
            // a film started from the Internet Archive: VLC reports the file name, the hint names the film
            val h = Archive.hintFor(info.pkg, now)
            w = (if (h != null) Watch(key, info.pkg, info.app, h.title, null, null, null)
                 else Watch(key, info.pkg, info.app, info.title, info.subtitle, info.artist, info.album)).also { it.lastTickMs = now }
            if (h != null && h.lengthMs > 0) w.durationMs = h.lengthMs
            watch = w
        }
        if (info.state == "playing") w.playedMs += (now - w.lastTickMs).coerceIn(0L, 30_000L)
        w.lastTickMs = now
        w.lastSeenMs = now
        if (info.durationMs > 0) w.durationMs = maxOf(w.durationMs, info.durationMs)
        w.maxPosMs = maxOf(w.maxPosMs, info.positionMs)
    }

    /** A play ended (another title started, or nothing has played for a while). */
    private fun finish(w: Watch) {
        val done = ShowRules.finished(w.maxPosMs, w.durationMs) && w.playedMs >= 3 * 60_000L
        if (!done) return
        val lib = synchronized(lock) { shows }
        val show = ShowRules.matchShow(lib, w.title, w.subtitle, w.album, w.artist)
        val ep = ShowRules.findEpisode(w.subtitle, w.title, w.album)
        try {
            when {
                show != null && ep != null -> {
                    // an episode before the next one is a rewatch: leave the history alone
                    val nx = show.next
                    if (nx != null && (ep.season < nx.season || (ep.season == nx.season && ep.number < nx.number))) return
                    if (nx == null && show.watched > 0 && show.notAired == 0 && show.status == "completed") return
                    if (autoMark() == "auto") markWatched(show.id, ep, auto = true, appName = w.app)
                    else addPending(show.id, show.title, show.poster, ep, idsOf(show.id), show.year, w.app, false, show.kind)
                }
                show != null && show.kind == ShowRules.MOVIE -> {
                    if (show.status == "completed") return
                    if (autoMark() == "auto") markWatched(show.id, null, auto = true, appName = w.app)
                    else addPending(show.id, show.title, show.poster, null, idsOf(show.id), show.year, w.app, false, show.kind)
                }
                show != null && show.next != null ->
                    addPending(show.id, show.title, show.poster, null, idsOf(show.id), show.year, w.app, false, show.kind)
                show == null && ep != null -> {
                    // a show that is not in the library: offer to add it, if Simkl knows the title
                    val name = listOf(w.title, w.subtitle, w.album).firstOrNull { !it.isNullOrBlank() && ShowRules.findEpisode(it) == null } ?: return
                    loop@ for (kind in listOf(ShowRules.SHOW, ShowRules.ANIME)) {   // an episode number means a series
                        val hits = simkl.search(name, kind)
                        for (i in 0 until minOf(hits.length(), 5)) {
                            val h = hits.optJSONObject(i) ?: continue
                            if (!ShowRules.sameTitle(name, ShowRules.str(h, "title"))) continue
                            val id = h.optJSONObject("ids")?.let { it.optLong("simkl_id", it.optLong("simkl", 0L)) } ?: 0L
                            if (id <= 0) continue
                            addPending(id, ShowRules.str(h, "title"), ShowRules.str(h, "poster"), ep, idsOf(id), h.optInt("year", 0), w.app, true, kind)
                            break@loop
                        }
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "auto-mark failed", e)
            synchronized(lock) { lastError = "Auto-mark: " + (e.message ?: "failed").take(160) }
        }
    }

    private fun addPending(showId: Long, title: String, poster: String, ep: ShowRules.Episode?, ids: JSONObject, year: Int, appName: String, addFirst: Boolean, kind: String = ShowRules.SHOW) {
        synchronized(lock) {
            if (pending.any { it.showId == showId && it.episode == ep }) return
            pending.add(0, Pending(Playlists.newId(), showId, title, ShowRules.posterUrl(poster), ep, ids, year, appName, addFirst, System.currentTimeMillis(), kind))
            while (pending.size > 8) pending.removeAt(pending.size - 1)
        }
    }
}
