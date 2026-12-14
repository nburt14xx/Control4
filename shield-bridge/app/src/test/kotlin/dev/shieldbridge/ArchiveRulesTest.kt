package dev.shieldbridge

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ArchiveRulesTest {
    private fun file(name: String, format: String = "", w: String = "", h: String = "", size: String = "", source: String = "derivative", length: String = "") =
        JSONObject().put("name", name).put("format", format).put("width", w).put("height", h).put("size", size).put("source", source).put("length", length)

    @Test fun picksTheTallestMp4OverEverythingElse() {
        val files = JSONArray()
            .put(file("night.mkv", "Matroska", "1920", "1080", "9000000000", "original"))
            .put(file("night.ia.mp4", "h.264 IA", "640", "480", "700000000"))
            .put(file("night.mp4", "h.264", "1280", "720", "2000000000"))
            .put(file("night.ogv", "Ogg Video", "400", "300", "300000000"))
            .put(file("night_thumb.jpg", "Thumbnail"))
            .put(file("night.xml", "Metadata"))
        assertEquals("night.mp4", ArchiveRules.pickFile(files)!!.name)
    }

    @Test fun fallsBackToMatroskaWhenThereIsNoMp4() {
        val files = JSONArray().put(file("a.avi", "", "", "", "100")).put(file("a.mkv", "", "", "", "50"))
        assertEquals("a.mkv", ArchiveRules.pickFile(files)!!.name)
    }

    @Test fun samplesLoseToTheFeature() {
        val files = JSONArray().put(file("movie-sample.mp4", "", "1920", "1080", "5000")).put(file("movie.mp4", "", "640", "480", "900000"))
        assertEquals("movie.mp4", ArchiveRules.pickFile(files)!!.name)
    }

    @Test fun nothingPlayableGivesNull() {
        assertNull(ArchiveRules.pickFile(JSONArray().put(file("x.pdf")).put(file("x.jpg"))))
    }

    @Test fun mimeByExtension() {
        assertEquals("video/mp4", ArchiveRules.Pick("a.MP4", "", 0, 0, 0, 0, false).mime())
        assertEquals("video/x-matroska", ArchiveRules.Pick("a.mkv", "", 0, 0, 0, 0, false).mime())
        assertEquals("video/*", ArchiveRules.Pick("a.weird", "", 0, 0, 0, 0, false).mime())
    }

    @Test fun runtimeForms() {
        assertEquals(5760, ArchiveRules.seconds("96min"))
        assertEquals(5741, ArchiveRules.seconds("01:35:41"))
        assertEquals(5740, ArchiveRules.seconds("1:35:40"))
        assertEquals(95 * 60, ArchiveRules.seconds("95 minutes"))
        assertEquals(3600 + 35 * 60, ArchiveRules.seconds("1 hr 35 min"))
        assertEquals(5741, ArchiveRules.seconds("5741.2"))
        assertEquals(0, ArchiveRules.seconds(""))
        assertEquals(0, ArchiveRules.seconds("soon"))
        assertEquals("1h 36m", ArchiveRules.lengthLabel(5741))
        assertEquals("48m", ArchiveRules.lengthLabel(48 * 60))
        assertEquals("", ArchiveRules.lengthLabel(0))
    }

    @Test fun yearFromFieldDateOrTitle() {
        assertEquals(1968, ArchiveRules.year(JSONObject().put("year", "1968")))
        assertEquals(1968, ArchiveRules.year(JSONObject().put("date", "1968-10-01T00:00:00Z")))
        assertEquals(1968, ArchiveRules.year(JSONObject().put("title", "Night of the Living Dead (1968)")))
        assertEquals(0, ArchiveRules.year(JSONObject().put("title", "Night of the Living Dead")))
        assertEquals(1922, ArchiveRules.year(JSONObject().put("year", JSONArray().put("1922"))))
    }

    @Test fun cleanTitleForSimkl() {
        assertEquals("Night Of The Living Dead", ArchiveRules.cleanTitle("Night Of The Living Dead ( 1968 Colorized George A. Romero)"))
        assertEquals("Night of the Living Dead", ArchiveRules.cleanTitle("Night of the Living Dead (1968)"))
        assertEquals("Night Of The Living Dead", ArchiveRules.cleanTitle("Night.Of.The.Living.Dead_1080p"))
        assertEquals("Nosferatu", ArchiveRules.cleanTitle("Nosferatu 1922 full movie HD"))
        assertEquals("Plan 9 from Outer Space", ArchiveRules.cleanTitle("Plan 9 from Outer Space"))
        assertEquals("(((", ArchiveRules.cleanTitle("((("))
    }

    @Test fun hitRow() {
        val o = JSONObject().put("identifier", "night_of_the_living_dead").put("title", "Night of the Living Dead")
            .put("year", "1968").put("runtime", "1:35:40").put("downloads", 141391).put("description", "<p>A  classic.</p>")
        val h = ArchiveRules.hit(o)
        assertEquals("night_of_the_living_dead", h.getString("id"))
        assertEquals(1968, h.getInt("year"))
        assertEquals("1h 36m", h.getString("length"))
        assertEquals("https://archive.org/services/img/night_of_the_living_dead", h.getString("poster"))
        assertEquals("A classic.", h.getString("description"))
    }

    @Test fun queryStripsPunctuationAndSkipsTrailers() {
        val q = ArchiveRules.query("night of the \"living\" dead: 1968?")
        assertTrue(q, q.startsWith("mediatype:movies AND NOT collection:(movie_trailers OR movie_trailers_unsorted) AND title:("))
        assertTrue(q, q.endsWith("title:(night of the living dead 1968)"))
    }
}
