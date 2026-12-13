package dev.shieldbridge

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RecsTest {

    private val day = 24 * 3600_000L
    private val now = ShowRules.isoMs("2026-12-13T20:00:00Z")

    private fun show(id: Long, title: String, status: String = "watching", rating: Int = 0, watched: Int = 5, lastWatchedMs: Long = 0L) =
        ShowRules.Show(id, title, 2020, title.lowercase(), "", status, "", "", "", watched, 10, 0, lastWatchedMs, null, null, "", 0L, null, rating, 0L)

    private fun item(id: Long, title: String) = JSONObject().put("title", title).put("year", 2021).put("poster", "ab/cd")
        .put("ids", JSONObject().put("simkl", id).put("slug", title.lowercase()).put("imdb", "tt$id"))

    private fun details(vararg recs: Pair<Long, String>, similar: List<Pair<Long, String>> = emptyList()) = JSONObject()
        .put("users_recommendations", JSONArray(recs.map { item(it.first, it.second) }))
        .put("similar", JSONArray(similar.map { item(it.first, it.second) }))

    @Test fun `ratings and status decide the weight`() {
        assertEquals(3.0, Recs.weight(show(1, "A", "completed", rating = 9), now), 0.001)
        assertEquals(1.5, Recs.weight(show(1, "A", "completed", rating = 6), now), 0.001)
        assertEquals(-1.0, Recs.weight(show(1, "A", "completed", rating = 3), now), 0.001)
        assertEquals(2.0, Recs.weight(show(1, "A", "completed"), now), 0.001)
        assertEquals(1.0, Recs.weight(show(1, "A", "watching", watched = 1), now), 0.001)
        assertEquals(0.5, Recs.weight(show(1, "A", "plantowatch"), now), 0.001)
        assertEquals(-0.5, Recs.weight(show(1, "A", "dropped"), now), 0.001)
        // watched lately counts more
        assertEquals(3.0, Recs.weight(show(1, "A", "watching", lastWatchedMs = now - 2 * day), now), 0.001)
        assertEquals(2.5, Recs.weight(show(1, "A", "watching", lastWatchedMs = now - 60 * day), now), 0.001)
    }

    @Test fun `seeds are the strongest shows plus every disliked one`() {
        val lib = (1..20).map { show(it.toLong(), "Show$it", "completed", lastWatchedMs = now - it * day) } +
            show(50, "Bad", "completed", rating = 2) + show(51, "Meh", "hold")
        val seeds = Recs.seeds(lib, now)
        assertEquals(Recs.MAX_SEEDS + 1, seeds.size)
        assertEquals("Show1", seeds.first().title)          // most recent first among equal weights
        assertTrue(seeds.any { it.id == 50L && it.weight < 0 })
        assertFalse(seeds.any { it.id == 51L })
    }

    @Test fun `scores add up across seeds and the library is left out`() {
        val seeds = listOf(Recs.Seed(1, "Alpha", 3.0), Recs.Seed(2, "Beta", 2.0))
        val d = mapOf(
            1L to details(100L to "Shared", 101L to "OnlyAlpha", 2L to "Beta"),
            2L to details(100L to "Shared", 102L to "OnlyBeta", similar = listOf(103L to "SimBeta")),
        )
        val recs = Recs.build(seeds, d, exclude = setOf(1L, 2L))
        assertEquals(listOf("Shared", "OnlyAlpha", "OnlyBeta", "SimBeta"), recs.map { it.title })
        assertEquals(listOf("Alpha", "Beta"), recs[0].because)
        assertFalse(recs.any { it.id == 2L })
        assertEquals("tt100", recs[0].imdb)
        assertEquals("https://simkl.com/tv/100/shared", recs[0].url())
        // the first entry of a list counts more than the tenth
        assertTrue(recs.first { it.title == "OnlyAlpha" }.score > recs.first { it.title == "SimBeta" }.score)
    }

    @Test fun `a disliked show pushes its recommendations down`() {
        val seeds = listOf(Recs.Seed(1, "Liked", 2.0), Recs.Seed(9, "Hated", -1.0))
        val d = mapOf(
            1L to details(100L to "Good", 101L to "Mixed"),
            9L to details(101L to "Mixed", 102L to "Awful", 103L to "Awful2"),
        )
        val recs = Recs.build(seeds, d, exclude = emptySet())
        assertEquals(listOf("Good", "Mixed"), recs.map { it.title })
        assertEquals(listOf("Liked"), recs[1].because)
    }

    @Test fun `a seed without a record is skipped`() {
        val recs = Recs.build(listOf(Recs.Seed(1, "A", 2.0)), emptyMap(), emptySet())
        assertTrue(recs.isEmpty())
    }

    @Test fun `trending keeps order and drops the library`() {
        val file = JSONArray(listOf(item(1, "InLib"), item(2, "Hot").put("ratings", JSONObject().put("imdb", JSONObject().put("rating", 8.4).put("votes", 1200)))
            .put("overview", "Text").put("genres", JSONArray(listOf("Drama", "Crime"))), item(3, "Warm")))
        val t = Recs.trending(file, setOf(1L))
        assertEquals(listOf("Hot", "Warm"), t.map { it.title })
        assertEquals(8.4, t[0].rating, 0.001)
        assertEquals(listOf("Drama", "Crime"), t[0].genres)
        val j = Recs.toJson(t[0])
        assertEquals("Text", j.getString("overview"))
        assertTrue(j.getString("poster").contains("ab/cd"))
    }

    @Test fun `trimmed records keep only what scoring needs`() {
        val full = details(100L to "X").put("overview", "long text").put("trailers", JSONArray())
        val t = Recs.trimDetails(full)
        assertFalse(t.has("overview"))
        assertEquals("X", t.getJSONArray("users_recommendations").getJSONObject(0).getString("title"))
        assertEquals(100L, t.getJSONArray("users_recommendations").getJSONObject(0).getJSONObject("ids").getLong("simkl"))
    }

    @Test fun `library rows carry the rating`() {
        val row = JSONObject("""{"status":"completed","user_rating":9,"user_rated_at":"2026-12-01T10:00:00Z","watched_episodes_count":10,"total_episodes_count":10,
            "show":{"title":"Dark","year":2017,"ids":{"simkl":5,"slug":"dark"}}}""")
        val s = ShowRules.parseItem(row)!!
        assertEquals(9, s.rating)
        assertTrue(s.ratedMs > 0)
        assertEquals(9, ShowRules.toJson(s, now).getInt("rating"))
        assertEquals(0, ShowRules.parseItem(JSONObject("""{"status":"watching","user_rating":null,"show":{"title":"N","ids":{"simkl":6}}}"""))!!.rating)
    }

    @Test fun `anime and movies are read with their kind`() {
        val lib = JSONObject("""{"shows":[],"anime":[{"status":"watching","last_watched":"E12","next_to_watch":"E13","watched_episodes_count":12,"total_episodes_count":24,
            "show":{"title":"Frieren","year":2023,"ids":{"simkl":7,"slug":"frieren","mal":"52991"}},"anime_type":"tv","next_to_watch_info":{"episode":13,"date":"2026-12-12T00:00:00Z"}}],
            "movies":[{"status":"plantowatch","movie":{"title":"Dune","year":2021,"ids":{"simkl":8,"slug":"dune","imdb":"tt1160419"}}},
                      {"status":"completed","user_rating":9,"movie":{"title":"Heat","year":1995,"ids":{"simkl":9,"slug":"heat"}}}]}""")
        val rows = ShowRules.parseLibrary(lib)
        assertEquals(listOf("anime", "movie", "movie"), rows.map { it.kind })
        val anime = rows[0]
        assertEquals(ShowRules.Episode(1, 13), anime.next)
        assertEquals("E13", anime.epLabel(anime.next!!))
        assertEquals("https://simkl.com/anime/7/frieren", anime.url())
        assertTrue(anime.isNew(now))
        val dune = rows[1]
        assertEquals(0, dune.watched); assertEquals(1, dune.total); assertEquals("https://simkl.com/movies/8/dune", dune.url())
        assertEquals(1, rows[2].watched)
        assertEquals("movie", ShowRules.toJson(dune, now).getString("kind"))
        assertEquals(3.0, Recs.weight(rows[2], now), 0.001)
        assertEquals("shows", ShowRules.listKey("show")); assertEquals("anime", ShowRules.listKey("anime")); assertEquals("movies", ShowRules.listKey("movie"))
    }

    @Test fun `the anime and movie calendars have no season or episode`() {
        val cal = JSONObject("""{"calendar":[
            {"simkl_id":7,"date":"2026-12-19T08:00:00Z","episode":{"episode":14,"title":"Episode 14"}},
            {"simkl_id":8,"date":"2026-12-25T05:00:00Z"}]}""")
        val up = ShowRules.upcoming(cal, setOf(7L, 8L), now)
        assertEquals(ShowRules.Airing(1, 14, "Episode 14", ShowRules.isoMs("2026-12-19T08:00:00Z")), up[7L])
        assertEquals(0, up[8L]!!.number)
        val movie = ShowRules.Show(8, "Dune", 2021, "dune", "", "plantowatch", "", "", "", 0, 1, 0, 0L, null, null, "", 0L, up[8L], 0, 0L, "movie")
        assertEquals("Release", ShowRules.toJson(movie, now).getJSONObject("upcoming").getString("label"))
    }

    @Test fun `recommendation kinds come from the list entries and the lists interleave`() {
        val seeds = listOf(Recs.Seed(1, "Heat", 3.0, "movie"), Recs.Seed(2, "Frieren", 2.0, "anime"))
        val d = mapOf(
            1L to JSONObject().put("users_recommendations", JSONArray(listOf(item(100, "Collateral").put("type", "movie"), item(101, "Fargo").put("type", "tv")))),
            2L to JSONObject().put("users_recommendations", JSONArray(listOf(item(102, "Mushishi")))),   // no type: the seed's kind
        )
        val recs = Recs.build(seeds, d, emptySet())
        assertEquals(listOf("movie", "show", "anime"), recs.map { it.kind })
        assertEquals("https://simkl.com/movies/100/collateral", recs[0].url())
        assertEquals("movie", Recs.toJson(recs[0]).getString("kind"))
        val mixed = Recs.interleave(listOf(listOf(recs[0], recs[1]), listOf(recs[2])), 5)
        assertEquals(listOf("Collateral", "Mushishi", "Fargo"), mixed.map { it.title })
        assertEquals(2, Recs.interleave(listOf(recs, recs), 2).size)
    }
}
