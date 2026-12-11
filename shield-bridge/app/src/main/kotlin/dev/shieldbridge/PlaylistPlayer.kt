package dev.shieldbridge

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import org.json.JSONObject

/**
 * Plays a playlist: opens item N's deep link, watches that app's media
 * session every two seconds, and opens the next item when PlaylistRules says
 * the current one is done. It runs on the Shield, so it keeps going whether
 * or not a Control4 screen is open.
 *
 * The order is copied when play starts (shuffled if asked), so editing the
 * playlist while it plays changes the next play, not this one.
 */
object PlaylistPlayer {

    private const val TAG = "ShieldBridge"
    private const val TICK_MS = 2_000L
    private const val MAX_FAILURES = 3

    /** idle | launching | playing | paused | stopped | finished | interrupted | error */
    private var phase = "idle"
    private var message = ""
    private var playlistId = ""
    private var playlistName = ""
    private var order: List<Playlists.Item> = emptyList()
    private var index = 0
    private var shuffle = false
    private var repeat = false
    private var mode = PlaylistRules.Mode.CREDITS
    private var track: PlaylistRules.Track? = null
    private var watchPkg = ""
    private var failures = 0
    private var lastObs: PlaylistRules.Obs? = null

    private val lock = Any()
    private lateinit var appCtx: Context
    private val handler: Handler by lazy {
        val t = HandlerThread("playlist-player")
        t.start()
        Handler(t.looper)
    }
    private val tick = object : Runnable {
        override fun run() {
            step()
        }
    }

    class Failure(message: String) : Exception(message)

    // ---------------------------------------------------------------- control

    fun play(ctx: Context, id: String, fromItemId: String?, fromIndex: Int?, shuffle: Boolean?,
             repeat: Boolean, mode: PlaylistRules.Mode): JSONObject = synchronized(lock) {
        appCtx = ctx.applicationContext
        val p = Playlists.get(ctx, id) ?: throw Failure("no playlist $id")
        if (p.items.isEmpty()) throw Failure("that playlist is empty")
        val shuf = shuffle ?: p.shuffle
        if (shuffle != null && shuffle != p.shuffle) Playlists.setShuffle(ctx, id, shuffle)
        var items = p.items
        var start = when {
            !fromItemId.isNullOrEmpty() -> items.indexOfFirst { it.id == fromItemId }.also {
                if (it < 0) throw Failure("no item $fromItemId in that playlist")
            }
            fromIndex != null -> fromIndex.coerceIn(0, items.size - 1)
            else -> 0
        }
        if (shuf) {
            // The chosen item plays first (when one was chosen); the rest in random order.
            val first = if (fromItemId.isNullOrEmpty() && fromIndex == null) null else items[start]
            items = (listOfNotNull(first) + items.filter { it !== first }.shuffled())
            start = 0
        }
        playlistId = p.id
        playlistName = p.name
        order = items
        this.shuffle = shuf
        this.repeat = repeat
        this.mode = mode
        failures = 0
        launch(start)
        state()
    }

    fun next(ctx: Context): JSONObject = synchronized(lock) {
        appCtx = ctx.applicationContext
        if (order.isEmpty()) throw Failure("no playlist is playing")
        advance("skipped")
        state()
    }

    fun previous(ctx: Context): JSONObject = synchronized(lock) {
        appCtx = ctx.applicationContext
        if (order.isEmpty()) throw Failure("no playlist is playing")
        launch((index - 1).coerceAtLeast(0))
        state()
    }

    /** Opens the current item again (after the person left the playlist, say). */
    fun resume(ctx: Context): JSONObject = synchronized(lock) {
        appCtx = ctx.applicationContext
        if (order.isEmpty()) throw Failure("no playlist to resume")
        failures = 0
        launch(index.coerceIn(0, order.size - 1))
        state()
    }

    /** Stops following; leaves whatever plays on the TV alone. */
    fun stop(): JSONObject = synchronized(lock) {
        if (order.isNotEmpty()) finish("stopped", "stopped from Control4")
        state()
    }

    // ---------------------------------------------------------------- state

    fun active(): Boolean = synchronized(lock) { phase == "launching" || phase == "playing" || phase == "paused" }

    fun state(): JSONObject = synchronized(lock) {
        val o = JSONObject()
            .put("active", phase == "launching" || phase == "playing" || phase == "paused")
            .put("phase", phase)
            .put("message", message)
            .put("playlistId", playlistId)
            .put("playlistName", playlistName)
            .put("index", index)
            .put("count", order.size)
            .put("shuffle", shuffle)
            .put("repeat", repeat)
            .put("advance", mode.name.lowercase())
        order.getOrNull(index)?.let { o.put("current", it.toJson()) }
        nextItem()?.let { o.put("next", it.toJson()) }
        track?.let { t ->
            o.put("positionMs", t.lastPos).put("durationMs", t.lastDur).put("watchedMs", t.playedMs)
        }
        o
    }

    /** For /api/nowplaying: what plays after the current item, or null. */
    fun upNext(): JSONObject? = synchronized(lock) {
        if (!(phase == "launching" || phase == "playing" || phase == "paused")) return null
        val n = nextItem() ?: return null
        JSONObject().put("playlistId", playlistId).put("playlistName", playlistName)
            .put("index", (index + 1) % order.size).put("count", order.size)
            .put("title", n.title).put("subtitle", n.subtitle).put("app", n.app).put("art", n.art)
    }

    private fun nextItem(): Playlists.Item? = when {
        index + 1 < order.size -> order[index + 1]
        repeat && order.isNotEmpty() -> order[0]
        else -> null
    }

    // ---------------------------------------------------------------- internals

    private fun launch(i: Int) {
        index = i
        val item = order[i]
        val r = when {
            item.intentUri.isNotEmpty() -> Launcher.launchIntentUri(appCtx, item.intentUri)
            item.url.isNotEmpty() -> Launcher.launchUrl(appCtx, item.url)
            else -> Launcher.launchPackage(appCtx, item.packageName)
        }
        var opened = r.ok
        message = if (r.ok) "opened ${item.title}" else "could not open ${item.title}: ${r.message}"
        if (!r.ok && item.packageName.isNotEmpty() && (item.intentUri.isNotEmpty() || item.url.isNotEmpty())) {
            // The app would not take the link: open the app so the person can pick it.
            val fallback = Launcher.launchPackage(appCtx, item.packageName)
            if (fallback.ok) {
                opened = true
                message = "${item.app.ifEmpty { item.packageName }} would not open ${item.title}; opened the app instead"
            }
        }
        Log.i(TAG, "playlist $playlistName #$i: $message")
        if (!opened) {
            failures++
            if (failures >= MAX_FAILURES || order.size == 1) {
                finish("error", message)
                return
            }
            advance("could not open")
            return
        }
        failures = 0
        phase = "launching"
        track = PlaylistRules.Track(System.currentTimeMillis(), item.durationMs)
        watchPkg = item.packageName
        lastObs = null
        schedule()
    }

    private fun advance(why: String) {
        val n = index + 1
        when {
            n < order.size -> launch(n)
            repeat && order.isNotEmpty() -> launch(0)
            else -> finish("finished", "end of $playlistName ($why)")
        }
    }

    private fun finish(newPhase: String, msg: String) {
        phase = newPhase
        message = msg
        track = null
        handler.removeCallbacks(tick)
        Log.i(TAG, "playlist $playlistName: $msg")
    }

    private fun schedule() {
        handler.removeCallbacks(tick)
        handler.postDelayed(tick, TICK_MS)
    }

    private fun step() {
        synchronized(lock) {
            val t = track ?: return
            if (!(phase == "launching" || phase == "playing" || phase == "paused")) return
            val (pkg, obs) = try {
                NowPlaying.observe(appCtx, watchPkg)
            } catch (e: Exception) {
                // No notification access: nothing to follow. Keep the playlist, stop watching.
                finish("interrupted", "can't see what's playing (notification access): ${e.message}")
                return
            }
            if (watchPkg.isEmpty() && obs.present && obs.state == "playing") watchPkg = pkg
            lastObs = obs
            val action = PlaylistRules.decide(t, obs, System.currentTimeMillis(), mode, okAllowed = TextEntry.running())
            if (t.sawPlayingAt > 0) phase = if (obs.present && obs.state == "paused") "paused" else "playing"
            when (action) {
                PlaylistRules.Action.WAIT -> schedule()
                PlaylistRules.Action.PRESS_OK -> {
                    // Some links land on the title's page instead of playing; its Play button has focus.
                    val pressed = TextEntry.pressOk()
                    Log.i(TAG, "playlist: not playing after launch, pressed OK: $pressed")
                    schedule()
                }
                PlaylistRules.Action.ADVANCE -> advance("finished item")
                PlaylistRules.Action.INTERRUPTED -> finish("interrupted",
                    if (obs.otherPlaying.isNotEmpty()) "another app started playing; playlist paused"
                    else "playback stopped before the end; playlist paused")
                PlaylistRules.Action.GAVE_UP -> finish("interrupted", "${order[index].title} never started playing")
            }
        }
    }
}
