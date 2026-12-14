package dev.shieldbridge

import org.json.JSONArray
import org.json.JSONObject

/**
 * Internet Archive (archive.org) logic with no Android in it, so it has JVM tests:
 * which file of an item to play, how long a film is, a clean title for Simkl.
 */
object ArchiveRules {

    /** One playable file of an item. */
    data class Pick(val name: String, val format: String, val width: Int, val height: Int, val size: Long, val lengthSec: Int, val original: Boolean) {
        val ext: String get() = name.substringAfterLast('.', "").lowercase()
        fun mime(): String = when (ext) {
            "mp4", "m4v" -> "video/mp4"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            "ogv", "ogg" -> "video/ogg"
            "avi" -> "video/x-msvideo"
            "mpg", "mpeg" -> "video/mpeg"
            "mov" -> "video/quicktime"
            "ts" -> "video/mp2t"
            else -> "video/*"
        }
    }

    /** How much we like a container: mp4/h.264 first (plays everywhere), then Matroska and WebM, then the rest. */
    private fun tier(ext: String): Int = when (ext) {
        "mp4", "m4v" -> 3
        "mkv", "webm" -> 2
        "avi", "mpg", "mpeg", "mov", "ogv", "ts" -> 1
        else -> 0
    }

    /**
     * The file to play from an item's `files` list: the best container, then the
     * tallest picture, then the biggest file. Samples and trailers inside the
     * item lose to the feature. Null when nothing is a video.
     */
    fun pickFile(files: JSONArray): Pick? {
        val picks = ArrayList<Pick>()
        for (i in 0 until files.length()) {
            val f = files.optJSONObject(i) ?: continue
            val name = f.optString("name", "")
            val p = Pick(name, f.optString("format", ""), f.optString("width", "").toIntOrNull() ?: 0,
                f.optString("height", "").toIntOrNull() ?: 0, f.optString("size", "").toLongOrNull() ?: 0L,
                seconds(f.optString("length", "")), f.optString("source", "") == "original")
            if (tier(p.ext) == 0) continue
            if (name.contains('/') && name.startsWith("__ia_thumb")) continue
            picks.add(p)
        }
        if (picks.isEmpty()) return null
        fun extra(p: Pick): Int {
            val n = p.name.lowercase()
            var s = 0
            if (n.contains("sample") || n.contains("trailer") || n.contains("preview")) s -= 10
            return s
        }
        return picks.maxWithOrNull(compareBy<Pick> { extra(it) }.thenBy { tier(it.ext) }.thenBy { it.height }.thenBy { it.size })
    }

    /** "96min", "1:35:41", "01:35", "5741.2", "1 hr 35 min" as seconds; 0 when unreadable. */
    fun seconds(text: String?): Int {
        val t = (text ?: "").trim().lowercase()
        if (t.isEmpty()) return 0
        if (t.contains(':')) {
            val parts = t.split(':').map { it.trim().substringBefore('.').toIntOrNull() ?: return 0 }
            return when (parts.size) {
                3 -> parts[0] * 3600 + parts[1] * 60 + parts[2]
                2 -> parts[0] * 60 + parts[1]
                else -> 0
            }
        }
        val hm = Regex("(\\d+)\\s*(?:hours|hour|hrs|hr|h)\\s*(\\d+)?").find(t)
        if (hm != null) return hm.groupValues[1].toInt() * 3600 + (hm.groupValues[2].toIntOrNull() ?: 0) * 60
        val m = Regex("(\\d+)\\s*(?:minutes|mins|min|m)").find(t)
        if (m != null) return m.groupValues[1].toInt() * 60
        val n = t.toDoubleOrNull() ?: return 0
        return n.toInt()
    }

    /** "1h 35m" / "48m" for a length in seconds; empty when unknown. */
    fun lengthLabel(sec: Int): String {
        if (sec <= 0) return ""
        val h = sec / 3600
        val m = (sec % 3600 + 30) / 60
        return if (h > 0) "${h}h ${m}m" else "${m}m"
    }

    /** The year of an item: its year field, its date, or a year in the title. */
    fun year(o: JSONObject): Int {
        val y = str(o, "year").take(4).toIntOrNull()
        if (y != null && y in 1880..2100) return y
        val d = str(o, "date").take(4).toIntOrNull()
        if (d != null && d in 1880..2100) return d
        return Regex("\\b(18[89]\\d|19\\d\\d|20\\d\\d)\\b").find(str(o, "title"))?.value?.toIntOrNull() ?: 0
    }

    /**
     * A title Simkl can match: "Night Of The Living Dead ( 1968 Colorized George A. Romero)"
     * becomes "Night Of The Living Dead". Brackets, a trailing year, quality tags and
     * "full movie" go; the rest stays as written.
     */
    fun cleanTitle(raw: String): String {
        var t = raw.replace(Regex("\\s*[\\(\\[][^\\)\\]]*[\\)\\]]"), " ")
        t = t.replace(Regex("[._]+"), " ")
        t = t.replace(Regex("(?i)\\b(full movie|full film|1080p|720p|480p|4k|uhd|hd|bluray|blu-ray|dvdrip|dvd|colorized|remastered|restored|public domain)\\b"), " ")
        t = t.replace(Regex("\\s+-\\s*$"), "")
        t = t.replace(Regex("\\s*\\b(18[89]\\d|19\\d\\d|20\\d\\d)\\s*$"), "")
        t = t.replace(Regex("\\s+"), " ").trim().trim('-', ':', ',', ' ')
        return t.ifEmpty { raw.trim() }
    }

    /** A search result row for the driver. */
    fun hit(o: JSONObject): JSONObject {
        val id = str(o, "identifier")
        val title = str(o, "title").ifEmpty { id }
        val len = seconds(str(o, "runtime"))
        return JSONObject()
            .put("id", id).put("title", title).put("year", year(o)).put("lengthSec", len).put("length", lengthLabel(len))
            .put("downloads", o.optLong("downloads", 0L))
            .put("poster", "https://archive.org/services/img/$id")
            .put("description", str(o, "description").replace(Regex("<[^>]+>"), " ").replace(Regex("\\s+"), " ").trim().take(300))
    }

    /** archive.org metadata fields can be a string or an array of strings; the first one. */
    fun str(o: JSONObject, key: String): String {
        val v = o.opt(key) ?: return ""
        return when (v) {
            is JSONArray -> if (v.length() > 0) v.opt(0)?.toString() ?: "" else ""
            else -> v.toString()
        }.trim().let { if (it == "null") "" else it }
    }

    /** The advancedsearch query for what the person typed: feature films, no trailer collections. */
    fun query(q: String): String {
        val words = q.replace(Regex("[^\\p{L}\\p{N} ']+"), " ").replace(Regex("\\s+"), " ").trim()
        return "mediatype:movies AND NOT collection:(movie_trailers OR movie_trailers_unsorted) AND title:($words)"
    }
}
