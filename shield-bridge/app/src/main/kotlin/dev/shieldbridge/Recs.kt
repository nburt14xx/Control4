package dev.shieldbridge

import org.json.JSONArray
import org.json.JSONObject

/**
 * Recommendations, with no Android in it (plain JVM tests).
 *
 * Simkl has no "recommendations for this user" call, but every show record
 * (GET /tv/{id}) carries two lists: users_recommendations (what people who
 * liked this show also liked, in order) and similar. So: pick the shows that
 * say most about the person's taste (seeds: rated highly, completed, or
 * being watched now, recent ones first), pull those lists for each seed, and
 * add the scores up. A show rated 4 or lower pushes its lists down instead.
 * Anything already in the library is left out. "Trending on Simkl this week"
 * is a second, taste-free list from Simkl's public file, for when the library
 * is still small.
 */
object Recs {

    private const val DAY = 24 * 3600_000L
    const val MAX_SEEDS = 12

    data class Seed(val id: Long, val title: String, val weight: Double, val kind: String = ShowRules.SHOW)

    data class Rec(
        val id: Long, val title: String, val year: Int, val slug: String, val poster: String,
        val imdb: String, val tmdb: String, val tvdb: String,
        val score: Double,
        /** Titles of the seeds that brought it in, best first (empty for trending). */
        val because: List<String>,
        val overview: String = "", val genres: List<String> = emptyList(),
        val rating: Double = 0.0, val votes: Int = 0, val network: String = "", val status: String = "",
        val kind: String = ShowRules.SHOW,
    ) {
        fun url(): String = "https://simkl.com/${ShowRules.pathOf(kind)}/$id/$slug"
    }

    // ------------------------------------------------------------------ seeds

    /**
     * How much a show in the library says about what the person likes.
     * Positive: a seed. Negative: its recommendations count against.
     * Zero: ignored.
     */
    fun weight(s: ShowRules.Show, now: Long): Double {
        var w = when {
            s.rating >= 8 -> 3.0
            s.rating >= 6 -> 1.5
            s.rating >= 1 -> -1.0
            s.status == "dropped" -> -0.5
            s.status == "completed" -> 2.0
            s.status == "watching" -> if (s.watched >= 3) 2.0 else 1.0
            s.status == "hold" -> 0.5
            s.status == "plantowatch" -> 0.5
            else -> 0.0
        }
        if (w > 0 && s.lastWatchedMs > 0) {
            val age = now - s.lastWatchedMs
            if (age <= 30 * DAY) w += 1.0 else if (age <= 90 * DAY) w += 0.5
        }
        return w
    }

    /** The seeds, strongest first: all the negative ones count, plus the best [max] positive ones. */
    fun seeds(shows: List<ShowRules.Show>, now: Long, max: Int = MAX_SEEDS): List<Seed> {
        val all = shows.map { Seed(it.id, it.title, weight(it, now), it.kind) to it }
        val pos = all.filter { it.first.weight > 0 }
            .sortedWith(compareByDescending<Pair<Seed, ShowRules.Show>> { it.first.weight }.thenByDescending { it.second.lastWatchedMs }.thenBy { it.second.title.lowercase() })
            .take(max)
        val neg = all.filter { it.first.weight < 0 }
        return (pos + neg).map { it.first }
    }

    // ------------------------------------------------------------------ scoring

    /**
     * Adds up the lists of every seed. [details] maps a seed id to its
     * GET /tv/{id} (or /anime/{id}) record (seeds without one are skipped).
     * [exclude] is the library plus whatever the person hid: none of it is suggested.
     */
    fun build(seeds: List<Seed>, details: Map<Long, JSONObject>, exclude: Set<Long>, max: Int = 40): List<Rec> {
        class Acc(var score: Double, val because: HashMap<String, Double>, var item: JSONObject)
        val acc = HashMap<Long, Acc>()
        for (seed in seeds) {
            val d = details[seed.id] ?: continue
            for ((list, factor) in listOf("users_recommendations" to 1.0, "similar" to 0.6)) {
                val arr = d.optJSONArray(list) ?: continue
                for (i in 0 until arr.length()) {
                    val it = arr.optJSONObject(i) ?: continue
                    val id = idOf(it)
                    if (id <= 0 || id in exclude || id == seed.id) continue
                    val add = seed.weight * factor / (1.0 + 0.12 * i)
                    val a = acc.getOrPut(id) { Acc(0.0, HashMap(), if (it.has("type")) it else JSONObject(it.toString()).put("type", seed.kind)) }
                    a.score += add
                    if (seed.weight > 0) a.because[seed.title] = (a.because[seed.title] ?: 0.0) + add
                }
            }
        }
        return acc.entries.filter { it.value.score > 0 }
            .sortedWith(compareByDescending<Map.Entry<Long, Acc>> { it.value.score }.thenBy { ShowRules.str(it.value.item, "title").lowercase() })
            .take(max)
            .map { (id, a) ->
                val because = a.because.entries.sortedByDescending { it.value }.map { it.key }.take(3)
                rec(id, a.item, a.score, because)
            }
    }

    /** Simkl's trending file (an array of show records), minus the library. */
    fun trending(file: JSONArray?, exclude: Set<Long>, max: Int = 24, kind: String = ShowRules.SHOW): List<Rec> {
        if (file == null) return emptyList()
        val out = ArrayList<Rec>()
        for (i in 0 until file.length()) {
            val it = file.optJSONObject(i) ?: continue
            val id = idOf(it)
            if (id <= 0 || id in exclude) continue
            out.add(rec(id, it, (file.length() - i).toDouble(), emptyList(), kind))
            if (out.size >= max) break
        }
        return out
    }

    /** Several trending lists as one, taking turns from the top of each (TV, movies, anime...). */
    fun interleave(lists: List<List<Rec>>, max: Int = 30): List<Rec> {
        val out = ArrayList<Rec>()
        var i = 0
        while (out.size < max && lists.any { i < it.size }) {
            for (l in lists) if (i < l.size && out.size < max) out.add(l[i])
            i++
        }
        return out
    }

    private fun idOf(o: JSONObject): Long {
        val ids = o.optJSONObject("ids") ?: return 0L
        return ids.optLong("simkl", ids.optLong("simkl_id", 0L))
    }

    private fun rec(id: Long, o: JSONObject, score: Double, because: List<String>, defaultKind: String = ShowRules.SHOW): Rec {
        // list entries say type "tv" or "anime"; trending files are per type
        val kind = when (ShowRules.str(o, "type")) { "anime" -> ShowRules.ANIME; "tv", "show" -> ShowRules.SHOW; "movie", "movies" -> ShowRules.MOVIE; else -> defaultKind }
        val ids = o.optJSONObject("ids") ?: JSONObject()
        val simkl = o.optJSONObject("ratings")?.optJSONObject("simkl")
        val imdb = o.optJSONObject("ratings")?.optJSONObject("imdb")
        val genres = ArrayList<String>()
        o.optJSONArray("genres")?.let { g -> for (i in 0 until g.length()) g.optString(i).takeIf { it.isNotEmpty() }?.let { genres.add(it) } }
        return Rec(
            id = id, title = ShowRules.str(o, "title"), year = o.optInt("year", 0), slug = ShowRules.str(ids, "slug"),
            poster = ShowRules.str(o, "poster"),
            imdb = ShowRules.str(ids, "imdb"), tmdb = ShowRules.str(ids, "tmdb"), tvdb = ShowRules.str(ids, "tvdb"),
            score = score, because = because,
            overview = ShowRules.str(o, "overview"), genres = genres,
            rating = imdb?.optDouble("rating", 0.0)?.takeIf { it > 0 } ?: simkl?.optDouble("rating", 0.0) ?: 0.0,
            votes = imdb?.optInt("votes", 0)?.takeIf { it > 0 } ?: simkl?.optInt("votes", 0) ?: 0,
            network = ShowRules.str(o, "network"), status = ShowRules.str(o, "status"), kind = kind,
        )
    }

    // ------------------------------------------------------------------ JSON

    /** Only what scoring needs from a GET /tv/{id} record, so the cache stays small. */
    fun trimDetails(d: JSONObject): JSONObject {
        val out = JSONObject().put("ids", d.optJSONObject("ids") ?: JSONObject()).put("title", ShowRules.str(d, "title"))
        for (list in listOf("users_recommendations", "similar")) {
            val arr = d.optJSONArray(list) ?: continue
            val keep = JSONArray()
            for (i in 0 until minOf(arr.length(), 30)) {
                val it = arr.optJSONObject(i) ?: continue
                keep.put(JSONObject().put("title", ShowRules.str(it, "title")).put("year", it.optInt("year", 0)).put("type", ShowRules.str(it, "type"))
                    .put("poster", ShowRules.str(it, "poster")).put("ids", it.optJSONObject("ids") ?: JSONObject()))
            }
            out.put(list, keep)
        }
        return out
    }

    fun toJson(r: Rec): JSONObject = JSONObject()
        .put("id", r.id).put("title", r.title).put("year", r.year).put("poster", ShowRules.posterUrl(r.poster)).put("url", r.url())
        .put("imdb", r.imdb).put("tmdb", r.tmdb).put("tvdb", r.tvdb)
        .put("score", Math.round(r.score * 100) / 100.0).put("because", JSONArray(r.because))
        .put("overview", r.overview).put("genres", JSONArray(r.genres))
        .put("rating", r.rating).put("votes", r.votes).put("network", r.network).put("status", r.status).put("kind", r.kind)
}
