package dev.shieldbridge

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.PowerManager
import fi.iki.elonen.NanoHTTPD
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.FileInputStream
import java.util.Collections
import java.util.LinkedHashMap

/**
 * The LAN HTTP API. All responses are JSON unless the path serves an image.
 *
 *   GET  /api/status                 health, permissions, addresses
 *   GET  /api/continue               Watch Next rows plus app-channel rows (query: limit, types, package, all, channels=0)
 *   GET  /api/channels               diagnostic: every home-screen app channel and its programs (query: package)
 *   GET  /api/apps                   installed TV apps
 *   GET  /api/icon/{package}         PNG banner or icon for an app
 *   GET  /api/art/{id}               cached poster for a Watch Next row
 *   GET|POST /api/launch             id | intentUri | url | package
 *   GET  /api/nowplaying             what is playing now (media sessions)
 *   GET  /api/nowplaying/art         its artwork
 *   GET|POST /api/wake               best-effort screen wake
 *   GET|POST /api/text               type into the TV's focused text box: op (get|set|append|backspace|clear|enter), text, count
 *   GET  /api/installed              which of packages=a,b,c are installed
 *   GET|POST /api/store/open         package: open its Play Store page on the TV
 *   GET|POST /api/store/search       q: open the Play Store's search results on the TV
 *   GET|POST /api/settings/app       package: open its Android settings page on the TV
 *
 * Playlists (stored on the Shield, see Playlists.kt and PlaylistPlayer.kt):
 *   GET    /api/playlists                       all playlists, summaries
 *   POST   /api/playlists                       name: create one
 *   GET    /api/playlists/export                every playlist as one JSON backup
 *   POST   /api/playlists/import                data (the export), replace=true|false
 *   POST   /api/playlists/skip                  same as /api/player/next
 *   GET    /api/playlists/{id}                  one playlist with its items
 *   DELETE /api/playlists/{id}                  (or POST /api/playlists/{id}/delete)
 *   POST   /api/playlists/{id}/rename           name
 *   POST   /api/playlists/{id}/items            title, subtitle, app, package, art, uri|intentUri|url, durationMs,
 *                                               position; or fromId = a /api/continue item id to copy
 *   DELETE /api/playlists/{id}/items/{itemId}   (or POST .../items/{itemId}/delete)
 *   POST   /api/playlists/{id}/move             itemId, to | delta
 *   POST   /api/playlists/{id}/play             from (itemId or index), shuffle, repeat, advance=credits|end|manual
 *   GET    /api/playlists/{id}/art/{itemId}     an item's poster, when it is not a web URL
 *   GET    /api/player                          playlist player state
 *   POST   /api/player/next|previous|resume|stop
 *
 * Show tracker (0.2.8, Simkl; see ShowTracker.kt):
 *   GET  /api/shows                    library rows, sign-in state, new-episode count, pending confirmations
 *                                      (query refresh=1: check Simkl now)
 *   GET  /api/shows/summary            linked, newCount, new [{id,title,label}], pendingCount
 *   POST /api/shows/config             clientId, autoMark=auto|ask|off
 *   POST /api/shows/link               start sign-in: returns userCode and url (simkl.com/pin)
 *   POST /api/shows/link/cancel        stop waiting for the code
 *   POST /api/shows/unlink             sign out of Simkl on this Shield
 *   POST /api/shows/sync               fetch the library again
 *   GET  /api/shows/search?q=          Simkl TV search
 *   POST /api/shows/add                simkl | imdb | tmdb | tvdb, title, year, to=watching|plantowatch|hold|completed
 *   POST /api/shows/{id}/watched       season, episode (default: the next episode)
 *   POST /api/shows/{id}/unwatched     season, episode
 *   POST /api/shows/{id}/status        to=watching|plantowatch|hold|dropped|completed
 *   POST /api/shows/{id}/remove        take it out of the Simkl library
 *   POST /api/shows/pending/{pid}/confirm | /dismiss
 *   GET  /api/shows/recs               (0.2.10) recommendations: recs [{id,title,year,poster,because[]}], trending [...]
 *   POST /api/shows/recs/refresh       build them again now
 *   POST /api/shows/{id}/rate          rating=1..10 (0 clears); shows carry "rating"
 *   POST /api/shows/recs/{id}/hide     (0.2.12) never suggest this one again (/unhide brings it back; /recs/unhide all)
 *   Rows and results carry kind "show", "anime" or "movie" (0.2.12); POST /add takes kind; a movie's
 *   /watched and /unwatched need no season/episode
 *   0.2.13: writes are queued on the Shield (one a second, retried on rate limits) and answered at once;
 *   GET /api/shows reports "saving" (queued writes) and "error" when one was refused
 *
 * If an API key is configured it must arrive as X-Api-Key header or ?key=.
 */
class BridgeServer(private val ctx: Context, port: Int) : NanoHTTPD(port) {

    private val art = ArtCache(ctx)
    private val iconCache = Collections.synchronizedMap(object : LinkedHashMap<String, ByteArray>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, ByteArray>?): Boolean = size > 60
    })
    private val startedAt = System.currentTimeMillis()

    companion object {
        const val VERSION = "0.2.14"
        private const val JSON = "application/json; charset=utf-8"
    }

    override fun serve(session: IHTTPSession): Response {
        return try {
            route(session)
        } catch (t: Throwable) {
            json(Response.Status.INTERNAL_ERROR, JSONObject().put("ok", false).put("error", "${t.javaClass.simpleName}: ${t.message}"))
        }
    }

    private fun route(session: IHTTPSession): Response {
        // Read a POST or PUT body before anything else, whatever the path.
        // NanoHTTPD leaves an unread body on a keep-alive connection and then
        // parses it as the start of the next request, which fails with
        // "HTTP verb {}POST unhandled".
        val body = body(session)
        val uri = session.uri.trimEnd('/').ifEmpty { "/" }
        if (uri == "/") return text("Shield Bridge $VERSION. See /api/status")

        if (!authorized(session)) {
            return json(Response.Status.UNAUTHORIZED, JSONObject().put("ok", false).put("error", "missing or wrong api key"))
        }

        return when {
            uri == "/api/status" -> status(session)
            uri == "/api/continue" -> continueList(session)
            uri == "/api/channels" -> channels(session)
            uri == "/api/apps" -> apps(session)
            uri.startsWith("/api/icon/") -> icon(uri.removePrefix("/api/icon/"))
            uri.startsWith("/api/art/") -> artFor(uri.removePrefix("/api/art/"))
            uri == "/api/launch" -> launch(session, body)
            uri == "/api/nowplaying" -> nowPlaying(session)
            uri == "/api/nowplaying/art" -> nowPlayingArt()
            uri == "/api/wake" -> wake()
            uri == "/api/text" -> textEntry(session, body)
            uri == "/api/installed" -> installed(session)
            uri == "/api/store/open" -> needPackage(session, body) { Launcher.openStorePage(ctx, it) }
            uri == "/api/store/search" -> {
                val q = arg(session, body, "q")?.trim().orEmpty()
                if (q.isEmpty()) json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "give q"))
                else launched(Launcher.openStoreSearch(ctx, q.take(100)))
            }
            uri == "/api/settings/app" -> needPackage(session, body) { Launcher.openAppSettings(ctx, it) }
            uri == "/api/playlists" || uri.startsWith("/api/playlists/") -> playlistRoute(session, body, uri)
            uri == "/api/player" || uri.startsWith("/api/player/") -> playerRoute(session, uri)
            uri == "/api/shows" || uri.startsWith("/api/shows/") -> showsRoute(session, body, uri)
            uri.startsWith("/api/archive/") -> archiveRoute(session, body, uri)
            else -> json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "unknown path $uri"))
        }
    }

    // ---------------------------------------------------------------- helpers

    private fun authorized(session: IHTTPSession): Boolean {
        val key = Prefs.apiKey(ctx)
        if (key.isEmpty()) return true
        val header = session.headers["x-api-key"]
        val query = param(session, "key")
        return header == key || query == key
    }

    private fun param(session: IHTTPSession, name: String): String? =
        session.parameters[name]?.firstOrNull()?.takeIf { it.isNotEmpty() }

    /** Body of a POST as a JSONObject; GET or malformed body gives an empty object. */
    private fun body(session: IHTTPSession): JSONObject {
        if (session.method != Method.POST && session.method != Method.PUT) return JSONObject()
        val files = HashMap<String, String>()
        return try {
            session.parseBody(files)
            val raw = files["postData"] ?: ""
            if (raw.trim().startsWith("{")) JSONObject(raw) else JSONObject()
        } catch (e: Exception) {
            JSONObject()
        }
    }

    /** Value from JSON body first, then query string. */
    private fun arg(session: IHTTPSession, body: JSONObject, name: String): String? {
        if (body.has(name) && !body.isNull(name)) {
            val v = body.get(name).toString()
            if (v.isNotEmpty()) return v
        }
        return param(session, name)
    }

    /** http://host:port as the client addressed us, for building image URLs. */
    private fun baseUrl(session: IHTTPSession): String {
        val host = session.headers["host"] ?: "${NetUtil.localAddresses().firstOrNull() ?: "127.0.0.1"}:$listeningPort"
        return "http://$host"
    }

    private fun json(status: Response.Status, obj: JSONObject): Response =
        newFixedLengthResponse(status, JSON, obj.toString()).also { noCache(it) }

    private fun ok(obj: JSONObject): Response = json(Response.Status.OK, obj.put("ok", true))

    private fun text(s: String): Response = newFixedLengthResponse(Response.Status.OK, "text/plain", s)

    private fun noCache(r: Response) {
        r.addHeader("Cache-Control", "no-store")
        r.addHeader("Access-Control-Allow-Origin", "*")
    }

    // --------------------------------------------------------------- handlers

    private fun status(session: IHTTPSession): Response {
        val items = if (WatchNextRepository.hasPermission(ctx)) safeQuery() else emptyList()
        val perms = JSONObject()
            .put("readTvListings", WatchNextRepository.hasPermission(ctx))
            .put("displayOverOtherApps", Launcher.canLaunchFromBackground(ctx))
            .put("notificationAccess", NowPlaying.hasAccess(ctx))
        return ok(
            JSONObject()
                .put("app", "shield-bridge")
                .put("version", VERSION)
                .put("device", "${Build.MANUFACTURER} ${Build.MODEL}")
                .put("android", Build.VERSION.SDK_INT)
                .put("port", listeningPort)
                .put("addresses", JSONArray(NetUtil.localAddresses()))
                .put("apiKeyRequired", Prefs.apiKey(ctx).isNotEmpty())
                .put("permissions", perms)
                .put("watchNextCount", items.size)
                .put("watchNextError", WatchNextRepository.lastError ?: "")
                .put("uptimeMs", System.currentTimeMillis() - startedAt)
        )
    }

    private fun safeQuery(): List<WatchNextItem> = try {
        WatchNextRepository.query(ctx)
    } catch (e: SecurityException) {
        WatchNextRepository.lastError = "permission denied: ${e.message}"
        emptyList()
    } catch (e: Exception) {
        WatchNextRepository.lastError = "${e.javaClass.simpleName}: ${e.message}"
        emptyList()
    }

    private fun continueList(session: IHTTPSession): Response {
        if (!WatchNextRepository.hasPermission(ctx)) {
            return json(
                Response.Status.FORBIDDEN,
                JSONObject().put("ok", false).put("error", "READ_TV_LISTINGS not granted; open the Shield Bridge app on the TV")
            )
        }
        val limit = param(session, "limit")?.toIntOrNull()?.coerceIn(1, 500) ?: 50
        val includeHidden = param(session, "all") == "1"
        val pkgFilter = param(session, "package")
        val typeFilter: Set<Int>? = param(session, "types")
            ?.split(',')
            ?.mapNotNull { TvConstants.watchNextTypeFromName(it) }
            ?.toSet()
            ?.takeIf { it.isNotEmpty() }

        val base = baseUrl(session)
        val watchNext = safeQuery()
        // Apps like Netflix publish no Watch Next rows, only their own home-screen
        // row. Add those (see PreviewChannels.continueRows) unless channels=0.
        val channelRows = if (param(session, "channels") == "0") emptyList() else try {
            PreviewChannels.continueRows(ctx, watchNext.map { it.packageName }.toSet(), pkgFilter)
        } catch (e: Exception) {
            emptyList()
        }
        val all = (watchNext + channelRows).sortedByDescending { it.lastEngagementMs }
        val arr = JSONArray()
        var count = 0
        for (item in all) {
            if (!includeHidden && !item.browsable) continue
            if (pkgFilter != null && item.packageName != pkgFilter) continue
            if (typeFilter != null && item.watchNextType !in typeFilter) continue
            arr.put(item.toJson(base))
            count++
            if (count >= limit) break
        }
        return ok(
            JSONObject()
                .put("generatedAt", System.currentTimeMillis())
                .put("total", all.size)
                .put("channelRows", channelRows.size)
                .put("items", arr)
        )
    }

    /** Diagnostic: what this app can see of the home screen's app rows. */
    private fun channels(session: IHTTPSession): Response {
        if (!WatchNextRepository.hasPermission(ctx)) {
            return json(
                Response.Status.FORBIDDEN,
                JSONObject().put("ok", false).put("error", "READ_TV_LISTINGS not granted; open the Shield Bridge app on the TV")
            )
        }
        val pkgFilter = param(session, "package")
        val snap = PreviewChannels.snapshot(ctx)
        val base = baseUrl(session)
        val byChannel = snap.programs.groupBy { it.channelId }
        val arr = JSONArray()
        val packages = sortedSetOf<String>()
        for (ch in snap.channels) {
            packages.add(ch.packageName)
            if (pkgFilter != null && ch.packageName != pkgFilter) continue
            arr.put(PreviewChannels.channelJson(ch, byChannel[ch.id] ?: emptyList(), base))
        }
        // Programs whose channel row we cannot see (it may be unsearchable).
        val known = snap.channels.map { it.id }.toSet()
        val orphans = snap.programs.filter { it.channelId !in known && (pkgFilter == null || it.packageName == pkgFilter) }
        for ((chId, progs) in orphans.groupBy { it.channelId }) {
            val pkg = progs.first().packageName
            packages.add(pkg)
            arr.put(PreviewChannels.channelJson(PreviewChannels.Channel(chId, pkg, "(channel not visible)", "", true, null), progs, base))
        }
        return ok(
            JSONObject()
                .put("generatedAt", System.currentTimeMillis())
                .put("channelCount", snap.channels.size)
                .put("programCount", snap.programs.size)
                .put("packages", JSONArray(packages.toList()))
                .put("netflixVisible", packages.contains("com.netflix.ninja"))
                .put("error", snap.error ?: "")
                .put("channels", arr)
        )
    }

    private fun apps(session: IHTTPSession): Response {
        val pm = ctx.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER)
        val base = baseUrl(session)
        val list = pm.queryIntentActivities(intent, 0)
            .map { ri ->
                val pkg = ri.activityInfo.packageName
                Pair(ri.loadLabel(pm).toString(), pkg)
            }
            .distinctBy { it.second }
            .sortedBy { it.first.lowercase() }
        val arr = JSONArray()
        for ((label, pkg) in list) {
            if (pkg == ctx.packageName) continue
            arr.put(JSONObject().put("package", pkg).put("label", label).put("icon", "$base/api/icon/$pkg"))
        }
        return ok(JSONObject().put("apps", arr))
    }

    private fun icon(pkg: String): Response {
        if (pkg.isEmpty()) return json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "no package"))
        val bytes = iconCache[pkg] ?: renderIcon(pkg)?.also { iconCache[pkg] = it }
            ?: return json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "no icon for $pkg"))
        val r = newFixedLengthResponse(Response.Status.OK, "image/png", ByteArrayInputStream(bytes), bytes.size.toLong())
        r.addHeader("Cache-Control", "max-age=86400")
        return r
    }

    private fun renderIcon(pkg: String): ByteArray? {
        val pm = ctx.packageManager
        val drawable: Drawable = try {
            pm.getApplicationBanner(pkg) ?: pm.getApplicationIcon(pkg)
        } catch (e: PackageManager.NameNotFoundException) {
            return null
        }
        val bmp: Bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            drawable.bitmap
        } else {
            val w = if (drawable.intrinsicWidth > 0) drawable.intrinsicWidth else 320
            val h = if (drawable.intrinsicHeight > 0) drawable.intrinsicHeight else 180
            val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(b)
            drawable.setBounds(0, 0, w, h)
            drawable.draw(canvas)
            b
        }
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        return out.toByteArray()
    }

    private fun artFor(idText: String): Response {
        val id = idText.substringBefore('?').toLongOrNull()
            ?: return json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "bad id"))
        val uri = (if (id < 0) PreviewChannels.find(ctx, -id)?.let { it.posterUri ?: it.thumbnailUri ?: "" }
            else WatchNextRepository.find(ctx, id)?.let { it.artUri ?: "" })
            ?.ifEmpty { null }
            ?: return json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "no row $id, or it has no art"))
        val entry = art.get(uri)
            ?: return json(Response.Status.SERVICE_UNAVAILABLE, JSONObject().put("ok", false).put("error", "could not fetch art"))
        val r = newFixedLengthResponse(Response.Status.OK, entry.mime, FileInputStream(entry.file), entry.file.length())
        r.addHeader("Cache-Control", "max-age=3600")
        return r
    }

    private fun launch(session: IHTTPSession, body: JSONObject): Response {
        val id = arg(session, body, "id")?.toLongOrNull()
        val intentUri = arg(session, body, "intentUri")
        val url = arg(session, body, "url")
        val pkg = arg(session, body, "package")

        val result: Launcher.Result = when {
            id != null && id < 0 -> {
                val p = PreviewChannels.find(ctx, -id)
                when {
                    p == null -> Launcher.Result(false, "no channel row $id (list may have changed; refresh)")
                    !p.intentUri.isNullOrEmpty() -> Launcher.launchIntentUri(ctx, p.intentUri)
                    else -> Launcher.launchPackage(ctx, p.packageName)
                }
            }
            id != null -> {
                val item = WatchNextRepository.find(ctx, id)
                when {
                    item == null -> Launcher.Result(false, "no watch next row $id (list may have changed; refresh)")
                    !item.intentUri.isNullOrEmpty() -> Launcher.launchIntentUri(ctx, item.intentUri)
                    else -> Launcher.launchPackage(ctx, item.packageName)
                }
            }
            !intentUri.isNullOrEmpty() -> Launcher.launchIntentUri(ctx, intentUri)
            !url.isNullOrEmpty() -> Launcher.launchUrl(ctx, url)
            !pkg.isNullOrEmpty() -> Launcher.launchPackage(ctx, pkg)
            else -> Launcher.Result(false, "give one of: id, intentUri, url, package")
        }
        val obj = JSONObject().put("message", result.message).put("launched", result.launched)
        return if (result.ok) ok(obj) else json(Response.Status.BAD_REQUEST, obj.put("ok", false))
    }

    private fun nowPlaying(session: IHTTPSession): Response {
        if (!NowPlaying.hasAccess(ctx)) {
            return json(
                Response.Status.FORBIDDEN,
                JSONObject().put("ok", false)
                    .put("error", "notification access not granted; open the Shield Bridge app on the TV")
            )
        }
        val info = try {
            NowPlaying.read(ctx)
        } catch (e: SecurityException) {
            return json(
                Response.Status.FORBIDDEN,
                JSONObject().put("ok", false).put("error", "media sessions not readable: ${e.message}")
            )
        }
        val obj = JSONObject().put("active", info != null)
        obj.put("upNext", PlaylistPlayer.upNext() ?: JSONObject.NULL)
        obj.put("playlist", PlaylistPlayer.state())
        if (info != null && info.state == "playing") PreviewChannels.lastPlayed[info.pkg] = System.currentTimeMillis()
        if (info != null) {
            obj.put("package", info.pkg)
                .put("app", info.app)
                .put("state", info.state)
                .put("title", info.title ?: "")
                .put("subtitle", info.subtitle ?: "")
                .put("artist", info.artist ?: "")
                .put("album", info.album ?: "")
                .put("durationMs", info.durationMs)
                .put("positionMs", info.positionMs)
                .put("artKey", info.artKey)
                .put("art", if (info.hasArt) "${baseUrl(session)}/api/nowplaying/art?v=${info.artKey}" else "")
                .put("source", "session")
            if (info.title.isNullOrBlank() && info.subtitle.isNullOrBlank()) fillFromWatchNext(obj, info, session)
        }
        return ok(obj)
    }

    /**
     * Some apps (Netflix) publish a playing session with no title, artwork or
     * length. Their Watch Next row does carry the show, so the newest row of the
     * same app stands in, marked "source":"watchnext" as a best guess. The app
     * may only update that row when playback pauses or stops.
     */
    private fun fillFromWatchNext(obj: JSONObject, info: NowPlaying.Info, session: IHTTPSession) {
        val guess = try {
            if (!WatchNextRepository.hasPermission(ctx)) return
            WatchNextRepository.query(ctx)
                .filter { it.packageName == info.pkg && !it.title.isNullOrBlank() }
                .maxByOrNull { it.lastEngagementMs }
        } catch (e: Exception) {
            null
        } ?: return
        val episode = listOfNotNull(
            guess.season?.takeIf { it.isNotBlank() }?.let { "S$it" },
            guess.episode?.takeIf { it.isNotBlank() }?.let { "E$it" },
        ).joinToString(" ")
        val subtitle = listOf(episode, guess.episodeTitle ?: "").filter { it.isNotBlank() }.joinToString(" \u00b7 ")
        obj.put("title", guess.title)
            .put("subtitle", subtitle)
            .put("source", "watchnext")
            .put("watchNextId", guess.id)
            .put("watchNextEngagementMs", guess.lastEngagementMs)
        if (!info.hasArt && guess.artUri != null) obj.put("art", "${baseUrl(session)}/api/art/${guess.id}")
        if (info.durationMs <= 0 && guess.durationMs > 0) obj.put("durationMs", guess.durationMs)
    }

    private fun nowPlayingArt(): Response {
        val none = { json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "nothing playing has artwork")) }
        if (!NowPlaying.hasAccess(ctx)) return none()
        val found: Pair<ByteArray?, String?> = try {
            NowPlaying.art(ctx)
        } catch (e: Exception) {
            Pair(null, null)
        }
        val bytes = found.first
        if (bytes != null) {
            val r = newFixedLengthResponse(Response.Status.OK, "image/jpeg", ByteArrayInputStream(bytes), bytes.size.toLong())
            r.addHeader("Cache-Control", "max-age=300")
            return r
        }
        val entry = found.second?.let { art.get(it) } ?: return none()
        val r = newFixedLengthResponse(Response.Status.OK, entry.mime, FileInputStream(entry.file), entry.file.length())
        r.addHeader("Cache-Control", "max-age=300")
        return r
    }

    private val PACKAGE_RE = Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+$")

    private fun needPackage(session: IHTTPSession, body: JSONObject, action: (String) -> Launcher.Result): Response {
        val pkg = arg(session, body, "package")?.trim().orEmpty()
        if (!PACKAGE_RE.matches(pkg)) {
            return json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "give a package name like com.example.app"))
        }
        return launched(action(pkg))
    }

    private fun launched(result: Launcher.Result): Response {
        val obj = JSONObject().put("message", result.message).put("launched", result.launched)
        return if (result.ok) ok(obj) else json(Response.Status.BAD_REQUEST, obj.put("ok", false))
    }

    private fun installed(session: IHTTPSession): Response {
        val obj = JSONObject()
        for (pkg in (param(session, "packages") ?: "").split(',').map { it.trim() }.filter { it.isNotEmpty() }.take(200)) {
            obj.put(pkg, Launcher.isInstalled(ctx, pkg))
        }
        return ok(JSONObject().put("installed", obj))
    }

    private fun textEntry(session: IHTTPSession, body: JSONObject): Response {
        val op = (arg(session, body, "op") ?: "get").lowercase()
        // set may legitimately be empty, so read text without arg()'s empty-skip.
        val value = if (body.has("text") && !body.isNull("text")) body.get("text").toString() else session.parameters["text"]?.firstOrNull() ?: ""
        val count = arg(session, body, "count")?.toIntOrNull() ?: 1
        if (value.length > 500) return json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "text longer than 500 characters"))
        val r = TextEntry.perform(ctx, op, value, count.coerceIn(1, 500))
        val obj = JSONObject()
            .put("ok", r.ok)
            .put("message", r.message)
            .put("text", r.text)
            .put("hint", r.hint)
            .put("package", r.pkg)
            .put("password", r.password)
            .put("enabled", TextEntry.enabled(ctx))
        if (!r.ok) obj.put("error", r.message)
        // 200 even on failure: "no text box has focus" is an everyday answer, not an error.
        return json(Response.Status.OK, obj)
    }

    private fun wake(): Response {
        var detail = ""
        try {
            val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
            // Already awake: leave the screen alone. The wake activity would
            // land on top of whatever is playing, and can pause it.
            if (pm.isInteractive) return ok(JSONObject().put("message", "already awake"))
            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(
                PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP or PowerManager.ON_AFTER_RELEASE,
                "shieldbridge:wake"
            )
            wl.acquire(5000)
            detail += "wakelock "
        } catch (e: Exception) {
            detail += "wakelock-failed(${e.message}) "
        }
        try {
            val intent = Intent(ctx, WakeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(intent)
            detail += "activity"
        } catch (e: Exception) {
            detail += "activity-failed(${e.message})"
        }
        return ok(JSONObject().put("message", detail.trim()))
    }

    // ---------------------------------------------------------------- playlists

    private fun bad(msg: String, status: Response.Status = Response.Status.BAD_REQUEST): Response =
        json(status, JSONObject().put("ok", false).put("error", msg))

    private fun flag(session: IHTTPSession, body: JSONObject, name: String): Boolean? {
        if (body.has(name) && !body.isNull(name)) {
            val v = body.get(name)
            if (v is Boolean) return v
            return v.toString().lowercase() in setOf("1", "true", "yes", "on")
        }
        val q = param(session, name) ?: return null
        return q.lowercase() in setOf("1", "true", "yes", "on")
    }

    private fun isWeb(u: String) = u.startsWith("http://") || u.startsWith("https://")

    /** A stored poster that Control4 can't fetch itself (content://, file://) is served through us. */
    private fun artUrl(session: IHTTPSession, playlistId: String, item: Playlists.Item): String = when {
        item.art.isEmpty() -> ""
        isWeb(item.art) -> item.art
        else -> "${baseUrl(session)}/api/playlists/$playlistId/art/${item.id}"
    }

    private fun itemJson(session: IHTTPSession, playlistId: String, item: Playlists.Item): JSONObject =
        item.toJson().put("art", artUrl(session, playlistId, item))

    private fun summaryJson(session: IHTTPSession, p: Playlists.Playlist): JSONObject {
        val arts = JSONArray()
        p.items.filter { it.art.isNotEmpty() }.distinctBy { it.art }.take(4).forEach { arts.put(artUrl(session, p.id, it)) }
        return p.summary().put("art", arts)
    }

    private fun playlistJson(session: IHTTPSession, p: Playlists.Playlist): JSONObject {
        val arr = JSONArray()
        p.items.forEach { arr.put(itemJson(session, p.id, it)) }
        return summaryJson(session, p).put("items", arr).put("createdMs", p.createdMs)
    }

    /** A Continue Watching or app-row item (negative id) copied with its own deep link and poster. */
    private fun itemFromRow(id: Long): Playlists.Item? {
        val now = System.currentTimeMillis()
        if (id < 0) {
            val p = PreviewChannels.find(ctx, -id) ?: return null
            return Playlists.Item(Playlists.newId(), p.title ?: "", episodeLine(p.season, p.episode, p.episodeTitle),
                appName(p.packageName), p.packageName, p.intentUri ?: "", "", p.posterUri ?: p.thumbnailUri ?: "",
                p.durationMs.coerceAtLeast(0), now)
        }
        val w = WatchNextRepository.find(ctx, id) ?: return null
        return Playlists.Item(Playlists.newId(), w.title ?: "", episodeLine(w.season, w.episode, w.episodeTitle),
            w.appLabel, w.packageName, w.intentUri ?: "", "", w.artUri ?: "", w.durationMs.coerceAtLeast(0), now)
    }

    private fun episodeLine(season: String?, episode: String?, episodeTitle: String?): String {
        val se = listOfNotNull(
            season?.takeIf { it.isNotBlank() }?.let { "S$it" },
            episode?.takeIf { it.isNotBlank() }?.let { "E$it" },
        ).joinToString(" ")
        return listOf(se, episodeTitle ?: "").filter { it.isNotBlank() }.joinToString(" \u00b7 ")
    }

    private fun appName(pkg: String): String = try {
        val pm = ctx.packageManager
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (e: Exception) {
        pkg
    }

    private fun playlistRoute(session: IHTTPSession, body: JSONObject, uri: String): Response {
        val parts = uri.removePrefix("/api/playlists").trim('/').split('/').filter { it.isNotEmpty() }
        val method = session.method
        val post = method == Method.POST || method == Method.PUT
        return try {
            when {
                parts.isEmpty() && post -> {
                    val p = Playlists.create(ctx, arg(session, body, "name") ?: "")
                    ok(JSONObject().put("id", p.id).put("playlist", playlistJson(session, p)))
                }
                parts.isEmpty() -> {
                    val arr = JSONArray()
                    Playlists.all(ctx).forEach { arr.put(summaryJson(session, it)) }
                    ok(JSONObject().put("playlists", arr).put("player", PlaylistPlayer.state()))
                }
                parts == listOf("export") -> ok(Playlists.export(ctx))
                parts == listOf("import") && post -> {
                    val data = body.optJSONObject("data") ?: body.takeIf { it.has("playlists") }
                        ?: return bad("give data: the JSON from /api/playlists/export")
                    val n = Playlists.import(ctx, data, flag(session, body, "replace") ?: false)
                    ok(JSONObject().put("imported", n))
                }
                parts == listOf("skip") && post -> ok(PlaylistPlayer.next(ctx))
                else -> onePlaylist(session, body, parts, method, post)
            }
        } catch (e: Playlists.Failure) {
            bad(e.message ?: "failed", if ((e.message ?: "").startsWith("no playlist")) Response.Status.NOT_FOUND else Response.Status.BAD_REQUEST)
        } catch (e: PlaylistPlayer.Failure) {
            bad(e.message ?: "failed")
        }
    }

    private fun onePlaylist(session: IHTTPSession, body: JSONObject, parts: List<String>, method: Method, post: Boolean): Response {
        val id = parts[0]
        val rest = parts.drop(1)
        val del = method == Method.DELETE
        return when {
            rest.isEmpty() && del || rest == listOf("delete") && post -> {
                Playlists.delete(ctx, id)
                ok(JSONObject().put("deleted", id))
            }
            rest.isEmpty() -> {
                val p = Playlists.get(ctx, id) ?: return bad("no playlist $id", Response.Status.NOT_FOUND)
                ok(JSONObject().put("playlist", playlistJson(session, p)))
            }
            rest == listOf("rename") && post -> {
                val p = Playlists.rename(ctx, id, arg(session, body, "name") ?: "")
                ok(JSONObject().put("playlist", playlistJson(session, p)))
            }
            rest == listOf("items") && post -> {
                val fromId = arg(session, body, "fromId")?.toLongOrNull()
                val item = fromId?.let { itemFromRow(it) }
                    ?: Playlists.Item.fromJson(body, keepId = false)
                    ?: return bad(if (fromId != null) "no Continue Watching row $fromId (refresh) and no link given"
                        else "give uri, intentUri, url or package (or fromId)")
                val position = arg(session, body, "position")?.toIntOrNull() ?: -1
                val (p, added) = Playlists.add(ctx, id, item, position)
                ok(JSONObject().put("item", itemJson(session, p.id, added)).put("playlist", playlistJson(session, p)))
            }
            rest.size == 2 && rest[0] == "items" && del || rest.size == 3 && rest[0] == "items" && rest[2] == "delete" && post -> {
                val p = Playlists.remove(ctx, id, rest[1])
                ok(JSONObject().put("playlist", playlistJson(session, p)))
            }
            rest == listOf("move") && post -> {
                val itemId = arg(session, body, "itemId") ?: return bad("give itemId")
                val p = Playlists.move(ctx, id, itemId, arg(session, body, "to")?.toIntOrNull(), arg(session, body, "delta")?.toIntOrNull())
                ok(JSONObject().put("playlist", playlistJson(session, p)))
            }
            rest == listOf("play") && post -> {
                val from = arg(session, body, "from")
                val fromIndex = from?.toIntOrNull() ?: arg(session, body, "index")?.toIntOrNull()
                val fromItem = if (from != null && from.toIntOrNull() == null) from else arg(session, body, "itemId")
                ok(PlaylistPlayer.play(ctx, id, fromItem, if (fromItem == null) fromIndex else null,
                    flag(session, body, "shuffle"), flag(session, body, "repeat") ?: false,
                    PlaylistRules.Mode.parse(arg(session, body, "advance"))))
            }
            rest.size == 2 && rest[0] == "art" -> playlistArt(id, rest[1])
            else -> bad("unknown playlist path", Response.Status.NOT_FOUND)
        }
    }

    private fun playlistArt(playlistId: String, itemId: String): Response {
        val item = Playlists.get(ctx, playlistId)?.items?.firstOrNull { it.id == itemId }
            ?: return bad("no such item", Response.Status.NOT_FOUND)
        if (item.art.isEmpty()) return bad("that item has no art", Response.Status.NOT_FOUND)
        val entry = art.get(item.art) ?: return bad("could not fetch art", Response.Status.SERVICE_UNAVAILABLE)
        val r = newFixedLengthResponse(Response.Status.OK, entry.mime, FileInputStream(entry.file), entry.file.length())
        r.addHeader("Cache-Control", "max-age=86400")
        return r
    }

    private fun playerRoute(session: IHTTPSession, uri: String): Response {
        val post = session.method == Method.POST || session.method == Method.PUT
        return try {
            when {
                uri == "/api/player" -> ok(PlaylistPlayer.state())
                uri == "/api/player/next" && post -> ok(PlaylistPlayer.next(ctx))
                uri == "/api/player/previous" && post -> ok(PlaylistPlayer.previous(ctx))
                uri == "/api/player/resume" && post -> ok(PlaylistPlayer.resume(ctx))
                uri == "/api/player/stop" && post -> ok(PlaylistPlayer.stop())
                else -> bad("unknown player path (POST next, previous, resume, stop)", Response.Status.NOT_FOUND)
            }
        } catch (e: PlaylistPlayer.Failure) {
            bad(e.message ?: "failed")
        } catch (e: Playlists.Failure) {
            bad(e.message ?: "failed")
        }
    }

    // ------------------------------------------------------------- show tracker

    /** Internet Archive films (0.2.14): search, what would play, play. */
    private fun archiveRoute(session: IHTTPSession, body: JSONObject, uri: String): Response {
        val post = session.method == Method.POST
        val rest = uri.removePrefix("/api/archive/").trim('/')
        return try {
            when {
                rest == "search" -> {
                    val q = arg(session, body, "q")?.trim().orEmpty()
                    if (q.isEmpty()) return json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "give q"))
                    val rows = arg(session, body, "rows")?.toIntOrNull() ?: 12
                    ok(JSONObject().put("results", Archive.search(q.take(120), rows)))
                }
                rest == "play" && post -> {
                    val id = arg(session, body, "id")?.trim().orEmpty()
                    if (id.isEmpty()) return json(Response.Status.BAD_REQUEST, JSONObject().put("ok", false).put("error", "give id"))
                    launched(Archive.play(ctx, id))
                }
                rest.isNotEmpty() && !post -> ok(Archive.chosenJson(Archive.choose(rest)).put("vlc", Launcher.isInstalled(ctx, Archive.VLC)))
                else -> json(Response.Status.NOT_FOUND, JSONObject().put("ok", false).put("error", "unknown path $uri"))
            }
        } catch (e: Archive.Failure) {
            json(if (e.code == 404) Response.Status.NOT_FOUND else Response.Status.INTERNAL_ERROR, JSONObject().put("ok", false).put("error", e.message ?: "archive.org error"))
        } catch (e: Exception) {
            json(Response.Status.INTERNAL_ERROR, JSONObject().put("ok", false).put("error", "archive.org not reachable: " + (e.message ?: e.javaClass.simpleName)))
        }
    }

    private fun showsRoute(session: IHTTPSession, body: JSONObject, uri: String): Response {
        val parts = uri.removePrefix("/api/shows").trim('/').split('/').filter { it.isNotEmpty() }
        val post = session.method == Method.POST || session.method == Method.PUT
        fun episode(): ShowRules.Episode? {
            val s = arg(session, body, "season")?.toIntOrNull()
            val e = arg(session, body, "episode")?.toIntOrNull()
            return if (s != null && e != null) ShowRules.Episode(s, e) else null
        }
        return try {
            when {
                parts.isEmpty() -> {
                    if (param(session, "refresh") == "1") ShowTracker.requestSync()
                    ok(ShowTracker.state())
                }
                parts == listOf("summary") -> ok(ShowTracker.summary())
                parts == listOf("recs") -> ok(ShowTracker.recs())
                parts == listOf("recs", "refresh") && post -> { ShowTracker.buildRecs(force = true); ok(ShowTracker.recs()) }
                parts == listOf("recs", "unhide") && post -> { ShowTracker.unhideAll(); ok(ShowTracker.recs()) }
                parts.size == 3 && parts[0] == "recs" && post && parts[2] in setOf("hide", "unhide") -> {
                    val id = parts[1].toLongOrNull() ?: return bad("show id is a number", Response.Status.NOT_FOUND)
                    ShowTracker.hideRec(id, parts[2] == "hide"); ok(ShowTracker.recs())
                }
                parts == listOf("config") && post -> {
                    ShowTracker.configure(arg(session, body, "clientId"), arg(session, body, "autoMark"))
                    ok(ShowTracker.state())
                }
                parts == listOf("link") && post -> ok(JSONObject().put("link", ShowTracker.startLink()))
                parts == listOf("link", "cancel") && post -> { ShowTracker.cancelLink(); ok(ShowTracker.state()) }
                parts == listOf("unlink") && post -> { ShowTracker.unlink(); ok(ShowTracker.state()) }
                parts == listOf("sync") && post -> { ShowTracker.sync(true); ok(ShowTracker.state()) }
                parts == listOf("search") -> {
                    val q = arg(session, body, "q")?.trim().orEmpty()
                    if (q.isEmpty()) bad("give q") else ok(JSONObject().put("results", ShowTracker.search(q.take(100))))
                }
                parts == listOf("add") && post -> {
                    val ids = JSONObject()
                    for (k in listOf("simkl", "imdb", "tmdb", "tvdb")) {
                        val v = arg(session, body, k)?.trim().orEmpty()
                        if (v.isEmpty()) continue
                        if (k == "simkl" || k == "tvdb") v.toLongOrNull()?.let { ids.put(k, it) } else ids.put(k, v)
                    }
                    ShowTracker.add(ids, arg(session, body, "title")?.trim().orEmpty(), arg(session, body, "year")?.toIntOrNull() ?: 0,
                        arg(session, body, "to") ?: "watching", arg(session, body, "kind")?.takeIf { it in ShowRules.KINDS } ?: ShowRules.SHOW)
                    ok(JSONObject().put("added", true))
                }
                parts.size == 3 && parts[0] == "pending" && post && parts[2] in setOf("confirm", "dismiss") -> {
                    if (!ShowTracker.resolvePending(parts[1], parts[2] == "confirm")) bad("that question has gone", Response.Status.NOT_FOUND)
                    else ok(ShowTracker.state())
                }
                parts.size == 2 && post -> {
                    val id = parts[0].toLongOrNull() ?: return bad("show id is a number", Response.Status.NOT_FOUND)
                    when (parts[1]) {
                        "watched" -> { val e = ShowTracker.markWatched(id, episode()); ok(JSONObject().put("marked", ShowTracker.find(id)?.epLabel(e) ?: e.label())) }
                        "unwatched" -> {
                            val e = episode() ?: (if (ShowTracker.find(id)?.kind == ShowRules.MOVIE) ShowRules.Episode(0, 0) else null) ?: return bad("give season and episode")
                            ShowTracker.markWatched(id, e, remove = true); ok(JSONObject().put("unmarked", ShowTracker.find(id)?.epLabel(e) ?: e.label()))
                        }
                        "status" -> { ShowTracker.setStatus(id, arg(session, body, "to") ?: ""); ok(JSONObject().put("status", arg(session, body, "to"))) }
                        "remove" -> { ShowTracker.remove(id); ok(JSONObject().put("removed", id)) }
                        "rate" -> {
                            val r = arg(session, body, "rating")?.toIntOrNull() ?: return bad("give rating 1-10, or 0 to clear")
                            ShowTracker.rate(id, r); ok(JSONObject().put("rating", r))
                        }
                        else -> bad("unknown shows path", Response.Status.NOT_FOUND)
                    }
                }
                else -> bad("unknown shows path", Response.Status.NOT_FOUND)
            }
        } catch (e: Simkl.Failure) {
            bad(simklMessage(e))
        } catch (e: java.io.IOException) {
            bad("Simkl unreachable: ${e.message}", Response.Status.SERVICE_UNAVAILABLE)
        }
    }

    private fun simklMessage(e: Simkl.Failure): String {
        val m = e.message ?: "failed"
        val text = try { JSONObject(m).let { o -> o.optString("error_description").ifEmpty { o.optString("message").ifEmpty { o.optString("error") } } } } catch (x: Exception) { m }
        return when (e.code) {
            401 -> "Simkl sign-in needed: $text"
            429 -> if (m.contains("limit_exceeded")) "Simkl's daily limit for your account is used up; it resets at midnight US Eastern" else "Simkl is busy, try again in a few seconds"
            else -> text.ifEmpty { m }
        }
    }
}
