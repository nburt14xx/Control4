package dev.shieldbridge

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * A small client for the Simkl API (https://api.simkl.org), used by the show
 * tracker. Signing in uses Simkl's device flow: the TV shows a code, the
 * person approves it on simkl.com/pin with their phone, and the app polls
 * until the tokens arrive. No client secret is involved; the client id is
 * public by Simkl's own rules, and is set from Control4 (or baked in below).
 *
 * Every request carries client_id, app-name and app-version and a User-Agent,
 * as Simkl requires. Simkl allows 10 GET and 1 POST a second per app and
 * user; this client only ever sends one request at a time.
 */
class Simkl(private val ctx: Context) {

    companion object {
        const val API = "https://api.simkl.com"
        const val CALENDAR = "https://data.simkl.in/calendar/v2/tv.json"
        const val CALENDAR_ANIME = "https://data.simkl.in/calendar/v2/anime.json"
        const val CALENDAR_MOVIES = "https://data.simkl.in/calendar/v2/movies.json"
        const val TRENDING_ANIME = "https://data.simkl.in/discover/trending/anime/week_100.json"
        const val TRENDING_MOVIES = "https://data.simkl.in/discover/trending/movies/week_100.json"
        /** This week's most watched shows on Simkl, a public file refreshed daily. */
        const val TRENDING = "https://data.simkl.in/discover/trending/tv/week_100.json"
        const val APP_NAME = "shield-bridge"
        /** Fill in to ship a client id with the app; the one set from Control4 wins. */
        const val DEFAULT_CLIENT_ID = ""
        private const val PREFS = "simkl"
    }

    class Failure(val code: Int, message: String) : Exception(message)

    private val sp: SharedPreferences get() = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // ------------------------------------------------------------- settings and tokens

    fun clientId(): String = (sp.getString("clientId", "") ?: "").ifEmpty { DEFAULT_CLIENT_ID }
    fun setClientId(id: String) {
        val clean = id.trim()
        if (clean != clientId()) {
            // tokens belong to the old app registration
            sp.edit().putString("clientId", clean).remove("access").remove("refresh").remove("accessExp").apply()
        }
    }

    fun linked(): Boolean = (sp.getString("refresh", "") ?: "").isNotEmpty()
    fun userName(): String = sp.getString("user", "") ?: ""
    fun setUserName(n: String) = sp.edit().putString("user", n).apply()

    private fun saveTokens(o: JSONObject) {
        val access = ShowRules.str(o, "access_token")
        val refresh = ShowRules.str(o, "refresh_token").ifEmpty { sp.getString("refresh", "") ?: "" }
        val expiresIn = o.optLong("expires_in", 7 * 24 * 3600L)
        sp.edit().putString("access", access).putString("refresh", refresh)
            .putLong("accessExp", System.currentTimeMillis() + expiresIn * 1000L)
            .putString("scope", ShowRules.str(o, "scope"))
            .apply()
    }

    fun scope(): String = sp.getString("scope", "") ?: ""

    fun forget() {
        sp.edit().remove("access").remove("refresh").remove("accessExp").remove("user").remove("scope").apply()
    }

    // ------------------------------------------------------------- device flow

    class DeviceCode(val deviceCode: String, val userCode: String, val url: String, val urlComplete: String,
                     val expiresAtMs: Long, val intervalS: Int)

    fun startDevice(): DeviceCode {
        val r = form("/oauth2/device", mapOf("client_id" to clientId(), "scope" to "media:read media:write"))
        val o = JSONObject(r)
        return DeviceCode(
            ShowRules.str(o, "device_code"), ShowRules.str(o, "user_code"),
            ShowRules.str(o, "verification_uri").ifEmpty { "https://simkl.com/pin" },
            ShowRules.str(o, "verification_uri_complete"),
            System.currentTimeMillis() + o.optLong("expires_in", 900L) * 1000L,
            o.optInt("interval", 5).coerceIn(5, 60),
        )
    }

    /** One poll. Returns "ok" (tokens saved), "pending", "slow_down", "expired" or throws. */
    fun pollDevice(deviceCode: String): String {
        return try {
            val r = form("/oauth2/token", mapOf(
                "grant_type" to "urn:ietf:params:oauth:grant-type:device_code",
                "client_id" to clientId(), "device_code" to deviceCode))
            saveTokens(JSONObject(r))
            "ok"
        } catch (e: Failure) {
            val err = errorCode(e.message)
            when {
                err == "authorization_pending" -> "pending"
                err == "slow_down" -> "slow_down"
                err == "expired_token" -> "expired"
                else -> throw e
            }
        }
    }

    private fun refresh(): Boolean {
        val rt = sp.getString("refresh", "") ?: ""
        if (rt.isEmpty()) return false
        return try {
            val r = form("/oauth2/token", mapOf("grant_type" to "refresh_token", "client_id" to clientId(), "refresh_token" to rt))
            saveTokens(JSONObject(r))
            true
        } catch (e: Failure) {
            if (e.code == 400 || e.code == 401) forget()   // revoked from simkl.com or expired: sign in again
            false
        }
    }

    fun revoke() {
        val rt = sp.getString("refresh", "") ?: ""
        if (rt.isNotEmpty()) try { form("/oauth2/revoke", mapOf("client_id" to clientId(), "token" to rt)) } catch (e: Exception) { }
        forget()
    }

    // ------------------------------------------------------------- calls

    fun get(path: String, auth: Boolean = true): String = call("GET", path, null, auth)
    fun postJson(path: String, body: JSONObject): String = call("POST", path, body.toString(), true)

    /** An authorized call; refreshes the access token when it is near expiry or refused once. */
    private fun call(method: String, path: String, body: String?, auth: Boolean): String {
        if (clientId().isEmpty()) throw Failure(0, "no Simkl client id set")
        if (auth) {
            if (!linked()) throw Failure(401, "not signed in to Simkl")
            if (System.currentTimeMillis() > sp.getLong("accessExp", 0L) - 24 * 3600_000L) refresh()
        }
        return try {
            raw(method, path, body, if (auth) sp.getString("access", "") else null)
        } catch (e: Failure) {
            if (auth && e.code == 401 && refresh()) raw(method, path, body, sp.getString("access", ""))
            else throw e
        }
    }

    private fun withParams(path: String): String {
        val sep = if (path.contains('?')) '&' else '?'
        return path + sep + "client_id=" + enc(clientId()) + "&app-name=" + APP_NAME + "&app-version=" + BridgeServer.VERSION
    }

    /** Calls left in the user's daily allowance, from Simkl's X-RateLimit-Remaining header (-1: unknown). */
    @Volatile var remaining: Int = -1
    /** Seconds Simkl asked us to wait on the last daily-limit 429 (0: none). */
    @Volatile var lastRetryAfter: Long = 0L

    private fun raw(method: String, path: String, body: String?, token: String?): String {
        val url = if (path.startsWith("http")) withParams(path) else withParams(API + path)
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.requestMethod = method
            c.connectTimeout = 10_000
            c.readTimeout = 20_000
            c.setRequestProperty("User-Agent", "$APP_NAME/${BridgeServer.VERSION}")
            c.setRequestProperty("Accept", "application/json")
            if (!token.isNullOrEmpty()) c.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            }
            return read(c)
        } finally {
            c.disconnect()
        }
    }

    private fun form(path: String, fields: Map<String, String>): String {
        if (clientId().isEmpty()) throw Failure(0, "no Simkl client id set")
        val c = URL(API + path).openConnection() as HttpURLConnection
        try {
            c.requestMethod = "POST"
            c.connectTimeout = 10_000
            c.readTimeout = 20_000
            c.doOutput = true
            c.setRequestProperty("User-Agent", "$APP_NAME/${BridgeServer.VERSION}")
            c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
            val data = fields.entries.joinToString("&") { enc(it.key) + "=" + enc(it.value) }
            c.outputStream.use { it.write(data.toByteArray(Charsets.UTF_8)) }
            return read(c)
        } finally {
            c.disconnect()
        }
    }

    private fun read(c: HttpURLConnection): String {
        val code = c.responseCode
        c.getHeaderField("X-RateLimit-Remaining")?.trim()?.toIntOrNull()?.let { remaining = it }
        if (code == 429) lastRetryAfter = c.getHeaderField("Retry-After")?.trim()?.toLongOrNull() ?: 0L
        val stream = if (code in 200..299) c.inputStream else c.errorStream
        val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
        if (code !in 200..299) throw Failure(code, text.ifEmpty { "HTTP $code" }.take(400))
        return text
    }

    private fun errorCode(text: String?): String = try {
        val o = JSONObject(text ?: "")
        ShowRules.str(o, "error")
    } catch (e: Exception) {
        ""
    }

    private fun enc(s: String) = URLEncoder.encode(s, "UTF-8")

    // ------------------------------------------------------------- what the tracker uses

    fun activities(): JSONObject = JSONObject(get("/sync/activities"))

    /** One type of the library ("shows", "anime" or "movies"), as {type:[...]}. */
    fun library(type: String): JSONObject {
        val t = get("/sync/all-items/$type?next_watch_info=yes").trim()
        // an empty list comes back as null or []
        val o = if (t.startsWith("{")) JSONObject(t) else JSONObject()
        return JSONObject().put(type, o.optJSONArray(type) ?: JSONArray())
    }

    /** The TV shows, anime and movies of the library, as one object {shows:[...], anime:[...], movies:[...]}. */
    fun library(): JSONObject {
        val out = JSONObject()
        for (key in listOf("shows", "anime", "movies")) out.put(key, library(key).optJSONArray(key))
        return out
    }

    fun userSettings(): JSONObject = JSONObject(get("/users/settings"))

    /** Calendar file: public, no token; cached by the caller for hours. */
    fun calendarText(kind: String = ShowRules.SHOW): String =
        call("GET", when (kind) { ShowRules.ANIME -> CALENDAR_ANIME; ShowRules.MOVIE -> CALENDAR_MOVIES; else -> CALENDAR }, null, false)

    /** Search is public on Simkl, but a client id can be set to demand a user token on every
     *  request, so the token goes along whenever the user is signed in. */
    fun search(q: String, kind: String = ShowRules.SHOW): JSONArray {
        val t = get("/search/" + (when (kind) { ShowRules.ANIME -> "anime"; ShowRules.MOVIE -> "movie"; "all" -> "all"; else -> "tv" }) + "?q=" + enc(q) + "&limit=20", auth = linked()).trim()
        return if (t.startsWith("[")) JSONArray(t) else JSONArray()
    }

    /** Full record of one show (GET /tv/{id}): overview, genres, ratings, and the lists
     *  "users_recommendations" (people who liked this also liked) and "similar". */
    fun showDetails(simklId: Long, kind: String = ShowRules.SHOW): JSONObject =
        JSONObject(get("/" + ShowRules.pathOf(kind) + "/" + simklId, auth = linked()).trim().ifEmpty { "{}" })

    fun trending(kind: String = ShowRules.SHOW): JSONArray {
        val t = call("GET", when (kind) { ShowRules.ANIME -> TRENDING_ANIME; ShowRules.MOVIE -> TRENDING_MOVIES; else -> TRENDING }, null, false).trim()
        return if (t.startsWith("[")) JSONArray(t) else JSONArray()
    }

    private fun showRef(ids: JSONObject): JSONObject = JSONObject().put("ids", ids)

    /** The person's own 1-10 rating of a show; 0 or less removes it. */
    fun rate(ids: JSONObject, rating: Int, kind: String = ShowRules.SHOW): String {
        val ref = showRef(ids)
        val key = ShowRules.listKey(kind)
        if (rating in 1..10) return postJson("/sync/ratings", JSONObject().put(key, JSONArray().put(ref.put("rating", rating))))
        return postJson("/sync/ratings/remove", JSONObject().put(key, JSONArray().put(ref)))
    }

    /** A movie watched (or, with remove, not): one history write without episodes. */
    fun markMovie(ids: JSONObject, watchedAtMs: Long, remove: Boolean): String {
        val ref = showRef(ids)
        if (!remove) ref.put("watched_at", ShowRules.isoUtc(watchedAtMs))
        return postJson(if (remove) "/sync/history/remove" else "/sync/history", JSONObject().put("movies", JSONArray().put(ref)))
    }

    fun markEpisodes(ids: JSONObject, eps: List<ShowRules.Episode>, watchedAtMs: Long, remove: Boolean, kind: String = ShowRules.SHOW): String {
        if (kind == ShowRules.MOVIE) return markMovie(ids, watchedAtMs, remove)
        val path = if (remove) "/sync/history/remove" else "/sync/history"
        if (kind == ShowRules.ANIME && eps.all { it.season <= 1 }) {
            // anime counts episodes straight through: the top-level episodes shorthand
            val e = JSONArray()
            eps.forEach { ep ->
                val o = JSONObject().put("number", ep.number)
                if (!remove) o.put("watched_at", ShowRules.isoUtc(watchedAtMs))
                e.put(o)
            }
            return postJson(path, JSONObject().put("anime", JSONArray().put(showRef(ids).put("episodes", e))))
        }
        val seasons = JSONArray()
        eps.groupBy { it.season }.forEach { (season, list) ->
            val e = JSONArray()
            list.forEach { ep ->
                val o = JSONObject().put("number", ep.number)
                if (!remove) o.put("watched_at", ShowRules.isoUtc(watchedAtMs))
                e.put(o)
            }
            seasons.put(JSONObject().put("number", season).put("episodes", e))
        }
        val ref = showRef(ids).put("seasons", seasons)
        // an anime with TVDB-style seasons (S2 E5): tell Simkl which numbering this is
        if (kind == ShowRules.ANIME) ref.put("use_tvdb_anime_seasons", true)
        return postJson(path, JSONObject().put(ShowRules.listKey(kind), JSONArray().put(ref)))
    }

    fun moveTo(ids: JSONObject, to: String, title: String = "", year: Int = 0, kind: String = ShowRules.SHOW): String {
        val ref = showRef(ids)
        if (title.isNotEmpty()) ref.put("title", title)
        if (year > 0) ref.put("year", year)
        // "to" goes on each item: Simkl answers 400 'Missed "to" parameter' to a top-level one
        return postJson("/sync/add-to-list", JSONObject().put(ShowRules.listKey(kind), JSONArray().put(ref.put("to", to))))
    }

    fun removeShow(ids: JSONObject, kind: String = ShowRules.SHOW): String =
        postJson("/sync/history/remove", JSONObject().put(ShowRules.listKey(kind), JSONArray().put(showRef(ids))))

    // ------------------------------------------------------------- files

    fun file(name: String) = File(ctx.filesDir, name)
}
