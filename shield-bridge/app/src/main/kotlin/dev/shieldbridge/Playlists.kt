package dev.shieldbridge

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/**
 * Named playlists of shows, episodes and movies, kept on the Shield in one
 * small JSON file (filesDir/playlists.json). Living here rather than in the
 * Control4 driver means they survive re-adding the driver in Composer, and
 * every touch screen and remote sees the same lists. Updating the app keeps
 * the file; uninstalling it deletes it, hence export/import.
 *
 * An item is what a Room Favorite stores: a deep link (intentUri or url), the
 * app's package as a fallback, and what to show (title, subtitle, app, art).
 */
object Playlists {

    const val MAX_PLAYLISTS = 100
    const val MAX_ITEMS = 500
    private const val FILE = "playlists.json"

    data class Item(
        val id: String,
        val title: String,
        val subtitle: String,
        val app: String,
        val packageName: String,
        val intentUri: String,
        val url: String,
        val art: String,
        /** Length if the source knew it (search runtime, Watch Next), else 0. */
        val durationMs: Long,
        val addedMs: Long,
    ) {
        fun launchable(): Boolean = intentUri.isNotEmpty() || url.isNotEmpty() || packageName.isNotEmpty()

        fun toJson(): JSONObject = JSONObject()
            .put("id", id).put("itemId", id).put("title", title).put("subtitle", subtitle).put("app", app)
            .put("package", packageName).put("intentUri", intentUri).put("url", url).put("art", art)
            .put("uri", intentUri.ifEmpty { url })
            .put("durationMs", durationMs).put("addedMs", addedMs)

        companion object {
            /** From a request body or a stored file; null when nothing in it can be launched. */
            fun fromJson(o: JSONObject, keepId: Boolean): Item? {
                fun s(k: String, max: Int = 2000) = o.optString(k, "").let { if (it == "null") "" else it }.trim().take(max)
                // "uri" is a shorthand for whichever link the caller has.
                val uri = s("uri", 4000)
                val uriIsIntent = uri.startsWith("intent:")
                val item = Item(
                    id = if (keepId) s("id", 40).ifEmpty { newId() } else newId(),
                    title = s("title", 200),
                    subtitle = s("subtitle", 200),
                    app = s("app", 80),
                    packageName = s("package", 200),
                    intentUri = s("intentUri", 4000).ifEmpty { if (uriIsIntent) uri else "" },
                    url = s("url", 4000).ifEmpty { if (!uriIsIntent && s("intentUri").isEmpty()) uri else "" },
                    art = s("art", 2000),
                    durationMs = o.optLong("durationMs", 0L).coerceAtLeast(0L),
                    addedMs = o.optLong("addedMs", 0L).takeIf { keepId && it > 0 } ?: System.currentTimeMillis(),
                )
                return if (item.launchable()) item else null
            }
        }
    }

    data class Playlist(
        val id: String,
        val name: String,
        val items: List<Item>,
        val createdMs: Long,
        val updatedMs: Long,
        /** Last shuffle choice when it was played, offered as the default next time. */
        val shuffle: Boolean = false,
    ) {
        fun summary(): JSONObject {
            val arts = JSONArray()
            items.map { it.art }.filter { it.isNotEmpty() }.distinct().take(4).forEach { arts.put(it) }
            val apps = JSONArray()
            items.map { it.app }.filter { it.isNotEmpty() }.distinct().take(6).forEach { apps.put(it) }
            return JSONObject().put("id", id).put("name", name).put("count", items.size)
                .put("art", arts).put("apps", apps).put("shuffle", shuffle).put("updatedMs", updatedMs)
        }

        fun toJson(): JSONObject {
            val arr = JSONArray()
            items.forEach { arr.put(it.toJson()) }
            return summary().put("items", arr).put("createdMs", createdMs)
        }
    }

    class Failure(message: String) : Exception(message)

    private val lock = Any()
    private var cache: MutableList<Playlist>? = null

    /** Forget the in-memory copy (unit tests: a "new process"). */
    internal fun resetForTests() = synchronized(lock) { cache = null }

    fun newId(): String = UUID.randomUUID().toString().replace("-", "").take(12)

    // ----------------------------------------------------------- reading

    fun all(ctx: Context): List<Playlist> = synchronized(lock) { load(ctx).toList() }

    fun get(ctx: Context, id: String): Playlist? = synchronized(lock) { load(ctx).firstOrNull { it.id == id } }

    // ----------------------------------------------------------- changing

    fun create(ctx: Context, name: String): Playlist = change(ctx) { list ->
        if (list.size >= MAX_PLAYLISTS) throw Failure("at most $MAX_PLAYLISTS playlists")
        val now = System.currentTimeMillis()
        val p = Playlist(newId(), cleanName(name, list), emptyList(), now, now)
        list.add(p)
        p
    }

    fun rename(ctx: Context, id: String, name: String): Playlist = change(ctx) { list ->
        val i = indexOf(list, id)
        val others = list.filterIndexed { k, _ -> k != i }
        val p = list[i].copy(name = cleanName(name, others), updatedMs = System.currentTimeMillis())
        list[i] = p
        p
    }

    fun delete(ctx: Context, id: String): Playlist = change(ctx) { list ->
        list.removeAt(indexOf(list, id))
    }

    /** Adds [item] at [position] (0-based; past the end or negative = append). */
    fun add(ctx: Context, id: String, item: Item, position: Int = -1): Pair<Playlist, Item> = change(ctx) { list ->
        val i = indexOf(list, id)
        val p = list[i]
        if (p.items.size >= MAX_ITEMS) throw Failure("a playlist holds at most $MAX_ITEMS items")
        val items = p.items.toMutableList()
        val at = if (position < 0 || position > items.size) items.size else position
        items.add(at, item)
        val np = p.copy(items = items, updatedMs = System.currentTimeMillis())
        list[i] = np
        Pair(np, item)
    }

    fun remove(ctx: Context, id: String, itemId: String): Playlist = change(ctx) { list ->
        val i = indexOf(list, id)
        val p = list[i]
        val items = p.items.filter { it.id != itemId }
        if (items.size == p.items.size) throw Failure("no item $itemId in that playlist")
        val np = p.copy(items = items, updatedMs = System.currentTimeMillis())
        list[i] = np
        np
    }

    /** Moves an item to index [to] (clamped), or by [delta] places when to is null. */
    fun move(ctx: Context, id: String, itemId: String, to: Int?, delta: Int?): Playlist = change(ctx) { list ->
        val i = indexOf(list, id)
        val p = list[i]
        val from = p.items.indexOfFirst { it.id == itemId }
        if (from < 0) throw Failure("no item $itemId in that playlist")
        val target = (to ?: (from + (delta ?: 0))).coerceIn(0, p.items.size - 1)
        val items = p.items.toMutableList()
        val it = items.removeAt(from)
        items.add(target, it)
        val np = p.copy(items = items, updatedMs = System.currentTimeMillis())
        list[i] = np
        np
    }

    fun setShuffle(ctx: Context, id: String, shuffle: Boolean): Playlist = change(ctx) { list ->
        val i = indexOf(list, id)
        val p = list[i].copy(shuffle = shuffle)
        list[i] = p
        p
    }

    // ----------------------------------------------------------- backup

    fun export(ctx: Context): JSONObject = synchronized(lock) {
        val arr = JSONArray()
        load(ctx).forEach { arr.put(it.toJson()) }
        JSONObject().put("format", "shield-bridge-playlists").put("version", 1).put("playlists", arr)
    }

    /**
     * replace = drop every playlist first; otherwise a playlist with the same
     * id is replaced and the rest are added. Returns how many were imported.
     */
    fun import(ctx: Context, data: JSONObject, replace: Boolean): Int = change(ctx) { list ->
        val incoming = parse(data.optJSONArray("playlists") ?: throw Failure("no playlists in that data"))
        if (replace) list.clear()
        for (p in incoming) {
            val k = list.indexOfFirst { it.id == p.id }
            if (k >= 0) list[k] = p else if (list.size < MAX_PLAYLISTS) list.add(p)
        }
        incoming.size
    }

    // ----------------------------------------------------------- internals

    private fun cleanName(raw: String, others: List<Playlist>): String {
        val base = raw.replace(Regex("\\s+"), " ").trim().take(60).ifEmpty { "Playlist" }
        val taken = others.map { it.name.lowercase() }.toSet()
        if (base.lowercase() !in taken) return base
        var n = 2
        while ("$base $n".lowercase() in taken) n++
        return "$base $n"
    }

    private fun indexOf(list: List<Playlist>, id: String): Int {
        val i = list.indexOfFirst { it.id == id }
        if (i < 0) throw Failure("no playlist $id")
        return i
    }

    private fun <T> change(ctx: Context, block: (MutableList<Playlist>) -> T): T = synchronized(lock) {
        val list = load(ctx)
        val before = list.toList()
        try {
            val r = block(list)
            save(ctx, list)
            r
        } catch (e: Exception) {
            list.clear()
            list.addAll(before)
            throw e
        }
    }

    private fun file(ctx: Context) = File(ctx.filesDir, FILE)

    private fun load(ctx: Context): MutableList<Playlist> {
        cache?.let { return it }
        val f = file(ctx)
        val list = try {
            if (f.exists()) parse(JSONObject(f.readText()).optJSONArray("playlists") ?: JSONArray()).toMutableList()
            else mutableListOf()
        } catch (e: Exception) {
            // Keep the unreadable file for a human to look at; start empty.
            f.renameTo(File(ctx.filesDir, "$FILE.broken-${System.currentTimeMillis()}"))
            mutableListOf()
        }
        cache = list
        return list
    }

    private fun parse(arr: JSONArray): List<Playlist> {
        val out = ArrayList<Playlist>()
        val seen = HashSet<String>()
        for (k in 0 until arr.length()) {
            val o = arr.optJSONObject(k) ?: continue
            var id = o.optString("id", "").take(40)
            if (id.isEmpty() || !seen.add(id)) id = newId().also { seen.add(it) }
            val itemsArr = o.optJSONArray("items") ?: JSONArray()
            val items = ArrayList<Item>()
            val itemIds = HashSet<String>()
            for (j in 0 until itemsArr.length()) {
                val io = itemsArr.optJSONObject(j) ?: continue
                var item = Item.fromJson(io, keepId = true) ?: continue
                if (!itemIds.add(item.id)) item = item.copy(id = newId().also { itemIds.add(it) })
                items.add(item)
                if (items.size >= MAX_ITEMS) break
            }
            val now = System.currentTimeMillis()
            out.add(Playlist(id, o.optString("name", "").trim().take(60).ifEmpty { "Playlist" }, items,
                o.optLong("createdMs", now), o.optLong("updatedMs", now), o.optBoolean("shuffle", false)))
            if (out.size >= MAX_PLAYLISTS) break
        }
        return out
    }

    /** Write to a temp file and rename, so a power cut never leaves half a file. */
    private fun save(ctx: Context, list: List<Playlist>) {
        val arr = JSONArray()
        list.forEach { arr.put(it.toJson()) }
        val text = JSONObject().put("format", "shield-bridge-playlists").put("version", 1).put("playlists", arr).toString()
        val tmp = File(ctx.filesDir, "$FILE.tmp")
        tmp.writeText(text)
        if (!tmp.renameTo(file(ctx))) {
            file(ctx).writeText(text)
            tmp.delete()
        }
    }
}
