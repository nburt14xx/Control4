package dev.shieldbridge

import dev.shieldbridge.ShowRules.Episode
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShowRulesTest {

    private val day = 24 * 3600_000L
    private val now = ShowRules.isoMs("2026-12-13T20:00:00Z")

    // The shape of GET /sync/all-items/shows?next_watch_info=yes, from Simkl's docs.
    private val library = JSONObject("""
    {"shows":[
      {"last_watched_at":"2026-12-01T19:40:59Z","status":"watching","last_watched":"S08E02","next_to_watch":"S08E03",
       "watched_episodes_count":126,"total_episodes_count":165,"not_aired_episodes_count":11,
       "show":{"title":"Futurama","poster":"18/18421459bbf0f06beb","year":1999,"ids":{"simkl":3407,"slug":"futurama","imdb":"tt0149460","tvdb":"73871"}},
       "next_to_watch_info":{"title":"How the West Was 1010001","season":8,"episode":3,"date":"2026-12-10T00:00:00-05:00"}},
      {"last_watched_at":"2026-12-12T02:00:00Z","status":"watching","last_watched":"S02E04","next_to_watch":"S02E05",
       "watched_episodes_count":14,"total_episodes_count":20,"not_aired_episodes_count":0,
       "show":{"title":"Severance","poster":"aa/bb","year":2022,"ids":{"simkl":100,"slug":"severance"}},
       "next_to_watch_info":{"title":"Trojan's Horse","season":2,"episode":5,"date":"2025-02-14T00:00:00Z"}},
      {"last_watched_at":"2026-11-01T02:00:00Z","status":"watching","last_watched":"S01E08","next_to_watch":null,
       "watched_episodes_count":8,"total_episodes_count":10,"not_aired_episodes_count":2,
       "show":{"title":"The Office (US)","poster":"cc/dd","year":2005,"ids":{"simkl":200,"slug":"the-office"}}},
      {"status":"plantowatch","next_to_watch":"S01E01","watched_episodes_count":0,"total_episodes_count":8,"not_aired_episodes_count":0,
       "show":{"title":"Shogun","poster":null,"year":2024,"ids":{"simkl":300,"slug":"shogun"}}}
    ]}""")

    private val calendar = JSONObject("""
    {"calendar":[
      {"simkl_id":200,"date":"2026-12-12T05:00:00Z","episode":{"season":1,"episode":9,"title":"Old"}},
      {"simkl_id":200,"date":"2026-12-18T02:00:00Z","episode":{"season":1,"episode":10,"title":"Finale"}},
      {"simkl_id":200,"date":"2026-12-16T02:00:00Z","episode":{"season":1,"episode":9,"title":"Nine"}},
      {"simkl_id":999,"date":"2026-12-15T02:00:00Z","episode":{"season":3,"episode":1,"title":"Other show"}}
    ],"metadata":{}}""")

    private fun shows() = ShowRules.parseLibrary(library)

    @Test fun readsTheLibrary() {
        val s = shows()
        assertEquals(4, s.size)
        val f = s.first { it.id == 3407L }
        assertEquals("Futurama", f.title)
        assertEquals(Episode(8, 3), f.next)
        assertEquals(Episode(8, 2), f.last)
        assertEquals("How the West Was 1010001", f.nextTitle)
        assertEquals(ShowRules.isoMs("2026-12-10T05:00:00Z"), f.nextAiredMs)
        assertEquals("https://simkl.com/tv/3407/futurama", f.url())
        assertNull(s.first { it.id == 200L }.next)
        assertEquals("", s.first { it.id == 300L }.poster)
    }

    @Test fun emptyOrOddLibrary() {
        assertTrue(ShowRules.parseLibrary(JSONObject()).isEmpty())
        assertTrue(ShowRules.parseLibrary(null).isEmpty())
        assertTrue(ShowRules.parseLibrary(JSONObject("""{"shows":[{"status":"watching"},{"show":{"ids":{}}}]}""")).isEmpty())
    }

    @Test fun newMeansAiredInTheLastWeekAndUnwatched() {
        val s = shows()
        assertTrue(s.first { it.id == 3407L }.isNew(now))           // aired 3 days ago
        assertFalse(s.first { it.id == 100L }.isNew(now))           // next episode is from 2025: backlog, not new
        assertFalse(s.first { it.id == 200L }.isNew(now))           // caught up
        assertFalse(s.first { it.id == 3407L }.isNew(now + 8 * day))
        assertFalse(s.first { it.id == 300L }.isNew(now))           // plan to watch, no date
    }

    @Test fun upcomingIsTheSoonestFutureAiring() {
        val up = ShowRules.upcoming(calendar, setOf(200L, 3407L), now)
        assertEquals(1, up.size)
        val a = up[200L]!!
        assertEquals(9, a.number)
        assertEquals("Nine", a.title)
    }

    @Test fun orderPutsNewFirstThenUpNextThenUpcoming() {
        val up = ShowRules.upcoming(calendar, setOf(200L), now)
        val rows = shows().map { s -> up[s.id]?.let { s.copy(upcoming = it) } ?: s }
        val order = ShowRules.sorted(rows, now).map { it.id }
        assertEquals(listOf(3407L, 100L, 200L, 300L), order)
    }

    @Test fun jsonHasWhatThePageShows() {
        val f = shows().first { it.id == 3407L }
        val o = ShowRules.toJson(f, now)
        assertEquals("S8 E3", o.getJSONObject("next").getString("label"))
        assertTrue(o.getBoolean("isNew"))
        assertEquals(154, o.getInt("aired"))
        assertTrue(o.getString("poster").startsWith("https://wsrv.nl/?url=https://simkl.in/posters/18/18421459bbf0f06beb_m.webp"))
    }

    @Test fun findsEpisodesInTheWaysAppsWriteThem() {
        assertEquals(Episode(2, 5), ShowRules.findEpisode("S2:E5 Trojan's Horse"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("S2 E5"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("S02E05"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("S2 · E5 · Trojan's Horse"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("Season 2 Episode 5"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("Season 2, Ep. 5"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode("2x05"))
        assertEquals(Episode(2, 5), ShowRules.findEpisode(null, "", "Severance - S2 E5"))
        assertNull(ShowRules.findEpisode("Episode 5"))
        assertNull(ShowRules.findEpisode("Apollo 13"))
        assertNull(ShowRules.findEpisode("1917"))
    }

    @Test fun matchesTitlesLoosely() {
        assertTrue(ShowRules.sameTitle("Severance", "Severance"))
        assertTrue(ShowRules.sameTitle("severance: Hello, Ms. Cobel", "Severance"))
        assertTrue(ShowRules.sameTitle("The Office", "Office"))
        assertTrue(ShowRules.sameTitle("Doctor Who", "Doctor Who 2005"))
        assertFalse(ShowRules.sameTitle("It", "It Chapter Two"))
        assertFalse(ShowRules.sameTitle("Severance Pay", "Sever"))
        assertFalse(ShowRules.sameTitle("", "Severance"))
    }

    @Test fun matchShowPrefersExactThenLongest() {
        val s = shows()
        assertEquals(100L, ShowRules.matchShow(s, "Severance", "S2:E5")?.id)
        assertEquals(100L, ShowRules.matchShow(s, "Trojan's Horse", "Severance")?.id)
        assertEquals(200L, ShowRules.matchShow(s, "The Office (US)")?.id)
        assertNull(ShowRules.matchShow(s, "Breaking Bad", "S1 E1"))
        assertNull(ShowRules.matchShow(s, null, ""))
    }

    @Test fun finishedNeedsTheCredits() {
        val min = 60_000L
        assertTrue(ShowRules.finished(40 * min, 44 * min))
        assertFalse(ShowRules.finished(30 * min, 44 * min))
        assertFalse(ShowRules.finished(3 * min, 3 * min))      // a trailer
        assertFalse(ShowRules.finished(60 * min, 0))           // length unknown
    }

    @Test fun datesRoundTrip() {
        assertEquals(0L, ShowRules.isoMs(""))
        assertEquals(0L, ShowRules.isoMs("not a date"))
        val t = ShowRules.isoMs("2026-12-13T20:00:00Z")
        assertEquals("2026-12-13T20:00:00Z", ShowRules.isoUtc(t))
        assertEquals(t, ShowRules.isoMs("2026-12-13T15:00:00-05:00"))
    }
}
