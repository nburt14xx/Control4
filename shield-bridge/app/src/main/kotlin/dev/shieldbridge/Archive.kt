package dev.shieldbridge

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Internet Archive films (0.2.14): search archive.org, pick the best file of an
 * item and hand it to VLC (or whatever video player the Shield has). Nothing
 * here touches Simkl, so none of it counts against that allowance; the show
 * tracker only gets a hint of what was started, so a film VLC reports by file
 * name can still be matched and marked.
 */
object Archive {
    private const val TAG = "Archive"
    const val VLC = "org.videolan.vlc"
    const val SCHEME = "archive://"
    const val APP_NAME = "Internet Archive"
    private const val SEARCH_CACHE_MS = 30 * 60_000L
    private const val META_CACHE_MS = 6 * 3600_000L

    private class Cached<T>(val value: T, val atMs: Long)
    private val searches = HashMap<String, Cached<JSONArray>>()
    private val metas = HashMap<String, Cached<JSONObject>>()

    /** What was last started from the Archive, for the show tracker: VLC names the file, this names the film. */
    class Hint(val pkg: String, val id: String, val title: String, val year: Int, val lengthMs: Long, val atMs: Long)
    @Volatile private var hint: Hint? = null

    fun hintFor(pkg: String, nowMs: Long): Hint? {
        val h = hint ?: return null
        return if (h.pkg == pkg && nowMs - h.atMs < 6 * 3600_000L) h else null
    }

    fun isArchiveUri(uri: String): Boolean = uri.startsWith(SCHEME)
    fun idOf(uri: String): String = uri.removePrefix(SCHEME).trim('/').substringBefore('?').substringBefore('#')

    /** Films whose title matches [q], most downloaded first. */
    fun search(q: String, rows: Int): JSONArray {
        val key = q.trim().lowercase() + "|" + rows
        val now = System.currentTimeMillis()
        synchronized(searches) { searches[key]?.let { if (now - it.atMs < SEARCH_CACHE_MS) return it.value } }
        val url = "https://archive.org/advancedsearch.php?q=" + enc(ArchiveRules.query(q)) +
            "&fl[]=identifier&fl[]=title&fl[]=year&fl[]=date&fl[]=runtime&fl[]=downloads&fl[]=description" +
            "&sort[]=downloads+desc&rows=" + rows.coerceIn(1, 50) + "&page=1&output=json"
        val doc = JSONObject(get(url))
        val docs = doc.optJSONObject("response")?.optJSONArray("docs") ?: JSONArray()
        val out = JSONArray()
        for (i in 0 until docs.length()) {
            val o = docs.optJSONObject(i) ?: continue
            if (ArchiveRules.str(o, "identifier").isEmpty()) continue
            out.put(ArchiveRules.hit(o))
        }
        synchronized(searches) {
            if (searches.size > 40) searches.clear()
            searches[key] = Cached(out, now)
        }
        return out
    }

    /** The item's metadata record (cached): title, year, files. */
    fun metadata(id: String): JSONObject {
        val now = System.currentTimeMillis()
        synchronized(metas) { metas[id]?.let { if (now - it.atMs < META_CACHE_MS) return it.value } }
        val doc = JSONObject(get("https://archive.org/metadata/" + enc(id)))
        if (!doc.has("metadata")) throw Failure(404, "no such item on archive.org: $id")
        synchronized(metas) {
            if (metas.size > 60) metas.clear()
            metas[id] = Cached(doc, now)
        }
        return doc
    }

    class Chosen(val id: String, val title: String, val year: Int, val pick: ArchiveRules.Pick, val url: String, val lengthSec: Int)

    /** The file to play for an item, with its direct download URL. */
    fun choose(id: String): Chosen {
        val doc = metadata(id)
        val md = doc.optJSONObject("metadata") ?: JSONObject()
        val pick = ArchiveRules.pickFile(doc.optJSONArray("files") ?: JSONArray())
            ?: throw Failure(404, "that item has no video file")
        val name = pick.name.split('/').joinToString("/") { enc(it).replace("+", "%20") }
        val title = ArchiveRules.str(md, "title").ifEmpty { id }
        val len = ArchiveRules.seconds(ArchiveRules.str(md, "runtime")).takeIf { it > 0 } ?: pick.lengthSec
        return Chosen(id, title, ArchiveRules.year(md), pick, "https://archive.org/download/" + enc(id) + "/" + name, len)
    }

    fun chosenJson(c: Chosen): JSONObject = JSONObject()
        .put("id", c.id).put("title", c.title).put("year", c.year).put("url", c.url)
        .put("file", c.pick.name).put("format", c.pick.format).put("width", c.pick.width).put("height", c.pick.height)
        .put("sizeMb", c.pick.size / 1_000_000).put("lengthSec", c.lengthSec).put("mime", c.pick.mime())
        .put("player", VLC).put("poster", "https://archive.org/services/img/" + c.id)

    /** Starts the item in VLC, or in any video player when VLC is not installed. */
    fun play(ctx: Context, id: String): Launcher.Result {
        val c = try { choose(id) } catch (e: Failure) {
            return Launcher.Result(false, e.message ?: "archive.org error")
        } catch (e: Exception) {
            return Launcher.Result(false, "archive.org not reachable: " + (e.message ?: e.javaClass.simpleName))
        }
        val vlc = Launcher.isInstalled(ctx, VLC)
        val intent = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(c.url), c.pick.mime())
            .putExtra("title", c.title).putExtra("android.intent.extra.TITLE", c.title)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (vlc) intent.setPackage(VLC)
        val launchedPkg = if (vlc) VLC else (intent.resolveActivity(ctx.packageManager)?.packageName ?: "")
        return try {
            ctx.startActivity(intent)
            hint = Hint(launchedPkg, c.id, ArchiveRules.cleanTitle(c.title), c.year, c.lengthSec * 1000L, System.currentTimeMillis())
            Log.i(TAG, "playing ${c.id} ${c.pick.name} in ${launchedPkg.ifEmpty { "a video player" }}")
            Launcher.Result(true, "playing " + c.pick.name + " in " + (if (vlc) "VLC" else launchedPkg.ifEmpty { "a video player" }), c.url)
        } catch (e: ActivityNotFoundException) {
            Launcher.Result(false, "no video player can open this file; install VLC from the Play Store")
        } catch (e: Exception) {
            Launcher.Result(false, "launch failed: ${e.javaClass.simpleName}: ${e.message}")
        }
    }

    class Failure(val code: Int, message: String) : Exception(message)

    private fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")

    private fun get(url: String): String {
        val c = URL(url).openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 10_000
            c.readTimeout = 25_000
            c.instanceFollowRedirects = true
            c.setRequestProperty("User-Agent", "ShieldBridge/" + BridgeServer.VERSION)
            c.setRequestProperty("Accept", "application/json")
            val code = c.responseCode
            val stream = if (code in 200..299) c.inputStream else c.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
            if (code !in 200..299) throw Failure(code, "archive.org answered $code")
            return text
        } finally {
            c.disconnect()
        }
    }
}
