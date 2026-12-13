package dev.shieldbridge

import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/**
 * The show tracker's logic with no Android in it, so it runs in plain JVM
 * tests: reading Simkl's library and calendar into show rows, deciding which
 * shows have a new episode, and recognising an episode in what an app reports
 * as playing.
 */
object ShowRules {

    const val NEW_DAYS = 7
    private const val DAY = 24 * 3600_000L

    data class Episode(val season: Int, val number: Int) {
        /** "S2 E5"; anime counts episodes straight through, so "E5". */
        fun label(kind: String = "show"): String = if (kind == ANIME && season <= 1) "E${number}" else "S${season} E${number}"
    }

    const val SHOW = "show"
    const val ANIME = "anime"
    const val MOVIE = "movie"
    val KINDS = listOf(SHOW, ANIME, MOVIE)
    /** The key of this kind in Simkl's library and write bodies. */
    fun listKey(kind: String): String = when (kind) { ANIME -> "anime"; MOVIE -> "movies"; else -> "shows" }
    /** The path segment of this kind on simkl.com and in the API. */
    fun pathOf(kind: String): String = when (kind) { ANIME -> "anime"; MOVIE -> "movies"; else -> "tv" }

    data class Airing(val season: Int, val number: Int, val title: String, val atMs: Long)

    data class Show(
        val id: Long,
        val title: String,
        val year: Int,
        val slug: String,
        val poster: String,
        val status: String,
        val imdb: String,
        val tmdb: String,
        val tvdb: String,
        val watched: Int,
        val total: Int,
        val notAired: Int,
        val lastWatchedMs: Long,
        /** Last episode marked watched ("S08E02" from Simkl), null when none. */
        val last: Episode?,
        /** Next episode to watch ("S08E03" from Simkl), null when caught up. */
        val next: Episode?,
        val nextTitle: String,
        /** When that next episode aired (from next_to_watch_info), 0 if unknown. */
        val nextAiredMs: Long,
        /** The next airing still to come, from the calendar. */
        val upcoming: Airing? = null,
        /** The person's own 1-10 rating on Simkl, 0 when unrated. */
        val rating: Int = 0,
        val ratedMs: Long = 0L,
        /** "show" (Simkl's TV type), "anime" or "movie": Simkl keeps them apart in every call. */
        val kind: String = SHOW,
    ) {
        fun url(): String = "https://simkl.com/${pathOf(kind)}/$id/$slug"
        fun epLabel(e: Episode): String = if (kind == MOVIE) "Movie" else e.label(kind)

        /** An unwatched episode that came out in the last [NEW_DAYS] days. */
        fun isNew(now: Long): Boolean =
            status == "watching" && next != null && nextAiredMs > 0 && nextAiredMs <= now && now - nextAiredMs <= NEW_DAYS * DAY
    }

    // ------------------------------------------------------------------ Simkl library

    /** Rows of GET /sync/all-items: the "shows", "anime" and "movies" arrays. */
    fun parseLibrary(o: JSONObject?): List<Show> {
        if (o == null) return emptyList()
        val out = ArrayList<Show>()
        for (kind in KINDS) {
            val arr = o.optJSONArray(listKey(kind)) ?: continue
            for (i in 0 until arr.length()) {
                val it = arr.optJSONObject(i) ?: continue
                parseItem(it, kind)?.let { out.add(it) }
            }
        }
        return out
    }

    fun parseItem(it: JSONObject, kind: String = SHOW): Show? {
        val show = it.optJSONObject("show") ?: it.optJSONObject("movie") ?: return null
        val ids = show.optJSONObject("ids") ?: JSONObject()
        val id = ids.optLong("simkl", ids.optLong("simkl_id", 0L))
        if (id <= 0) return null
        val info = it.optJSONObject("next_to_watch_info")
        return Show(
            id = id,
            title = str(show, "title"),
            year = show.optInt("year", 0),
            slug = str(ids, "slug"),
            poster = str(show, "poster"),
            status = str(it, "status").ifEmpty { "watching" },
            imdb = str(ids, "imdb"),
            tmdb = str(ids, "tmdb"),
            tvdb = str(ids, "tvdb"),
            // a movie is one "episode": watched once completed
            watched = if (kind == MOVIE) (if (str(it, "status") == "completed") 1 else 0) else it.optInt("watched_episodes_count", 0),
            total = if (kind == MOVIE) 1 else it.optInt("total_episodes_count", 0),
            notAired = it.optInt("not_aired_episodes_count", 0),
            lastWatchedMs = isoMs(str(it, "last_watched_at")),
            last = parseSxE(str(it, "last_watched")),
            next = parseSxE(str(it, "next_to_watch")),
            nextTitle = info?.let { str(it, "title") } ?: "",
            nextAiredMs = info?.let { isoMs(str(it, "date")) } ?: 0L,
            rating = it.optInt("user_rating", 0).coerceIn(0, 10),
            ratedMs = isoMs(str(it, "user_rated_at")),
            kind = kind,
        )
    }

    /** "S08E03" -> Episode(8, 3); anime's "E13" -> Episode(1, 13). */
    fun parseSxE(s: String?): Episode? {
        val t = (s ?: "").trim()
        Regex("^S(\\d+)E(\\d+)$", RegexOption.IGNORE_CASE).find(t)?.let { return Episode(it.groupValues[1].toInt(), it.groupValues[2].toInt()) }
        Regex("^E(\\d+)$", RegexOption.IGNORE_CASE).find(t)?.let { return Episode(1, it.groupValues[1].toInt()) }
        return null
    }

    // ------------------------------------------------------------------ calendar

    /**
     * From Simkl's calendar file (calendar/v2/tv.json: yesterday plus the next
     * 33 days), the next airing after [now] of each show in [wanted].
     */
    fun upcoming(cal: JSONObject?, wanted: Set<Long>, now: Long): Map<Long, Airing> {
        val list = cal?.optJSONArray("calendar") ?: return emptyMap()
        val out = HashMap<Long, Airing>()
        for (i in 0 until list.length()) {
            val e = list.optJSONObject(i) ?: continue
            val id = e.optLong("simkl_id", 0L)
            if (id !in wanted) continue
            val at = isoMs(str(e, "date"))
            if (at <= now) continue
            val ep = e.optJSONObject("episode")
            // the anime calendar has no season (episodes count straight through), specials say season 0;
            // a movie entry has no episode at all: its release
            val a = if (ep == null) Airing(0, 0, "", at)
                else Airing(if (ep.has("season")) ep.optInt("season", 0) else 1, ep.optInt("episode", 0), str(ep, "title"), at)
            val cur = out[id]
            if (cur == null || a.atMs < cur.atMs) out[id] = a
        }
        return out
    }

    /** Airings in the calendar of shows in [wanted], between [from] and [to], oldest first. */
    fun airedBetween(cal: JSONObject?, wanted: Set<Long>, from: Long, to: Long): List<Pair<Long, Airing>> {
        val list = cal?.optJSONArray("calendar") ?: return emptyList()
        val out = ArrayList<Pair<Long, Airing>>()
        for (i in 0 until list.length()) {
            val e = list.optJSONObject(i) ?: continue
            val id = e.optLong("simkl_id", 0L)
            if (id !in wanted) continue
            val at = isoMs(str(e, "date"))
            if (at < from || at > to) continue
            val ep = e.optJSONObject("episode") ?: continue
            out.add(Pair(id, Airing(ep.optInt("season", 0), ep.optInt("episode", 0), str(ep, "title"), at)))
        }
        return out.sortedBy { it.second.atMs }
    }

    // ------------------------------------------------------------------ order

    /**
     * Order of the Shows screen: new episodes first (newest first), then shows
     * with something left to watch (most recently watched first), then shows
     * waiting for their next airing (soonest first), then everything else.
     */
    fun sorted(shows: List<Show>, now: Long): List<Show> {
        fun group(s: Show): Int = when {
            s.isNew(now) -> 0
            s.status == "watching" && s.next != null -> 1
            s.upcoming != null && s.status in setOf("watching", "plantowatch", "hold") -> 2
            s.status == "watching" -> 3
            s.status == "plantowatch" -> 4
            s.status == "hold" -> 5
            s.status == "completed" -> 6
            else -> 7
        }
        return shows.sortedWith(compareBy<Show> { group(it) }.thenBy {
            when (group(it)) {
                0 -> -it.nextAiredMs
                1, 3 -> -it.lastWatchedMs
                2 -> it.upcoming?.atMs ?: Long.MAX_VALUE
                else -> 0L
            }
        }.thenBy { it.title.lowercase() })
    }

    // ------------------------------------------------------------------ JSON out

    /** Simkl serves posters as paths; wsrv.nl (which Simkl asks apps to use) turns them into JPEG of a set width. */
    fun posterUrl(path: String, width: Int = 340): String {
        if (path.isEmpty()) return ""
        return "https://wsrv.nl/?url=https://simkl.in/posters/${path}_m.webp&w=$width&output=jpg&q=85"
    }

    fun toJson(s: Show, now: Long): JSONObject {
        val o = JSONObject()
            .put("id", s.id).put("title", s.title).put("year", s.year).put("status", s.status).put("kind", s.kind)
            .put("poster", posterUrl(s.poster)).put("url", s.url())
            .put("imdb", s.imdb).put("tmdb", s.tmdb).put("tvdb", s.tvdb)
            .put("watched", s.watched).put("total", s.total).put("notAired", s.notAired)
            .put("aired", (s.total - s.notAired).coerceAtLeast(0))
            .put("lastWatchedMs", s.lastWatchedMs)
            .put("rating", s.rating)
            .put("isNew", s.isNew(now))
        s.last?.let {
            o.put("last", JSONObject().put("season", it.season).put("episode", it.number).put("label", s.epLabel(it)))
        }
        s.next?.let {
            o.put("next", JSONObject().put("season", it.season).put("episode", it.number).put("label", s.epLabel(it))
                .put("title", s.nextTitle).put("airedMs", s.nextAiredMs))
        }
        s.upcoming?.let {
            o.put("upcoming", JSONObject().put("season", it.season).put("episode", it.number)
                .put("label", if (s.kind == MOVIE) "Release" else s.epLabel(Episode(it.season, it.number))).put("title", it.title).put("atMs", it.atMs))
        }
        return o
    }

    // ------------------------------------------------------------------ what is playing

    private val PATTERNS = listOf(
        // S2:E5, S2 E5, S02E05, S2 · E5, S2-E5, S2.E5
        Regex("\\bS(?:eason)?\\s*(\\d{1,3})\\s*[:·.,\\-]?\\s*E(?:p(?:isode)?)?\\.?\\s*(\\d{1,4})\\b", RegexOption.IGNORE_CASE),
        // Season 2 Episode 5, Season 2, Ep. 5
        Regex("\\bSeason\\s*(\\d{1,3})\\s*[,:·\\-]?\\s*Ep(?:isode)?\\.?\\s*(\\d{1,4})\\b", RegexOption.IGNORE_CASE),
        // 2x05
        Regex("\\b(\\d{1,2})x(\\d{2,3})\\b", RegexOption.IGNORE_CASE),
    )

    /** The first "season and episode" written in any of [texts]. */
    fun findEpisode(vararg texts: String?): Episode? {
        for (t in texts) {
            if (t.isNullOrBlank()) continue
            for (p in PATTERNS) {
                val m = p.find(t) ?: continue
                val s = m.groupValues[1].toIntOrNull() ?: continue
                val e = m.groupValues[2].toIntOrNull() ?: continue
                if (s in 0..300 && e in 1..5000) return Episode(s, e)
            }
        }
        return null
    }

    /** Lower case, letters and digits only, "the" and "&" dropped: "The Office (US)" -> "office us". */
    fun norm(s: String?): String = (s ?: "").lowercase(Locale.ROOT)
        .replace("&", " and ")
        .replace(Regex("[^a-z0-9]+"), " ")
        .trim()
        .removePrefix("the ")
        .trim()

    /** Same show: equal once normalised, or the reported text starts with the title (long enough not to match by accident). */
    fun sameTitle(reported: String?, title: String): Boolean {
        val a = norm(reported)
        val b = norm(title)
        if (a.isEmpty() || b.isEmpty()) return false
        if (a == b) return true
        // "Severance: Hello, Ms. Cobel" or "Severance S2 E1"
        if (b.length >= 4 && (a.startsWith("$b ") || a.startsWith(b + " s"))) return true
        // a year in the library title: "Doctor Who 2005"
        val bNoYear = b.replace(Regex(" (19|20)\\d\\d$"), "")
        return bNoYear != b && bNoYear.length >= 4 && (a == bNoYear || a.startsWith("$bNoYear "))
    }

    /** The library show that [texts] name, preferring an exact match and then the longest title. */
    fun matchShow(shows: List<Show>, vararg texts: String?): Show? {
        val wanted = texts.filter { !it.isNullOrBlank() }
        if (wanted.isEmpty()) return null
        val exact = shows.filter { s -> wanted.any { norm(it) == norm(s.title) } }
        if (exact.isNotEmpty()) return exact.maxByOrNull { it.lastWatchedMs }
        return shows.filter { s -> wanted.any { sameTitle(it, s.title) } }.maxByOrNull { norm(it.title).length }
    }

    /** When a play counts as watched: the person got to the credits (at least [pct] of a known length). */
    fun finished(maxPositionMs: Long, durationMs: Long, pct: Int = 85): Boolean =
        durationMs >= 5 * 60_000L && maxPositionMs >= durationMs * pct / 100

    // ------------------------------------------------------------------ small parsing

    fun str(o: JSONObject?, k: String): String {
        if (o == null || !o.has(k) || o.isNull(k)) return ""
        return o.opt(k)?.toString()?.trim().orEmpty()
    }

    private val ISO = listOf("yyyy-MM-dd'T'HH:mm:ssXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXX", "yyyy-MM-dd'T'HH:mm:ss'Z'", "yyyy-MM-dd")

    /** ISO 8601 time in milliseconds, 0 when empty or unreadable. */
    fun isoMs(s: String?): Long {
        val t = (s ?: "").trim()
        if (t.isEmpty()) return 0L
        for (f in ISO) {
            try {
                val df = SimpleDateFormat(f, Locale.US)
                df.timeZone = TimeZone.getTimeZone("UTC")
                df.isLenient = false
                val d = df.parse(t) ?: continue
                return d.time
            } catch (e: Exception) {
                // next format
            }
        }
        return 0L
    }

    fun isoUtc(ms: Long): String {
        val df = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        df.timeZone = TimeZone.getTimeZone("UTC")
        return df.format(java.util.Date(ms))
    }

    fun jsonArray(list: List<JSONObject>): JSONArray = JSONArray().also { a -> list.forEach { a.put(it) } }
}
