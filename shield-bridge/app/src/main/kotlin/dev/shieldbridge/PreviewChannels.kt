package dev.shieldbridge

import android.content.Context
import android.database.Cursor
import android.net.Uri
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Reads the app rows on the Android TV home screen ("preview channels"), such
 * as Netflix's own row, which never shows up in Watch Next.
 *
 * Same access rule as Watch Next (verified in the TvProvider source,
 * createSqlParams): with READ_TV_LISTINGS a query returns our own rows plus
 * every row whose searchable flag is set, and searchable defaults to 1 for both
 * channels and preview programs. An app can still opt out by clearing it, so an
 * empty result is possible and /api/channels exists to show what is visible.
 *
 * Preview programs get NEGATIVE ids in /api/continue (-programId), so the
 * existing /api/art/{id} and /api/launch?id= paths serve them without the
 * driver knowing the difference, and they never collide with Watch Next ids.
 */
object PreviewChannels {

    val CHANNELS_URI: Uri = Uri.parse("content://android.media.tv/channel")
    val PREVIEW_URI: Uri = Uri.parse("content://android.media.tv/preview_program")

    /** Words in a channel name that mean "things you were watching". */
    private val RESUME_WORDS = listOf("continue", "keep watching", "recent", "resume", "watching", "watch again", "last watched")

    data class Channel(
        val id: Long,
        val packageName: String,
        val name: String,
        val type: String,
        val browsable: Boolean,
        val appLinkIntentUri: String?,
    ) {
        val looksLikeResume: Boolean get() = name.lowercase().let { n -> RESUME_WORDS.any { n.contains(it) } }
    }

    data class Program(
        val id: Long,
        val channelId: Long,
        val packageName: String,
        val title: String?,
        val episodeTitle: String?,
        val season: String?,
        val episode: String?,
        val type: Int,
        val positionMs: Long,
        val durationMs: Long,
        val posterUri: String?,
        val thumbnailUri: String?,
        val aspect: Int,
        val intentUri: String?,
        val contentId: String?,
        val description: String?,
        val browsable: Boolean,
        val weight: Int,
    )

    data class Snapshot(val channels: List<Channel>, val programs: List<Program>, val error: String?)

    /** Last-seen time of each app's playing media session, fed by /api/nowplaying polls. */
    val lastPlayed = ConcurrentHashMap<String, Long>()

    /** Programs from the last query, by program id, for /api/art and /api/launch. */
    private val cache = ConcurrentHashMap<Long, Program>()

    @Volatile var lastError: String? = null

    fun snapshot(ctx: Context): Snapshot {
        val channels = ArrayList<Channel>()
        val programs = ArrayList<Program>()
        var error: String? = null
        try {
            ctx.contentResolver.query(CHANNELS_URI, null, null, null, null)?.use { c ->
                val col = Cols(c)
                while (c.moveToNext()) {
                    channels.add(
                        Channel(
                            id = col.lng(c, "_id"),
                            packageName = col.str(c, "package_name") ?: "",
                            name = col.str(c, "display_name") ?: "",
                            type = col.str(c, "type") ?: "",
                            browsable = col.int(c, "browsable", 1) != 0,
                            appLinkIntentUri = col.str(c, "app_link_intent_uri"),
                        )
                    )
                }
            } ?: run { error = "channel query returned no cursor" }
        } catch (e: Exception) {
            error = "channels: ${e.javaClass.simpleName}: ${e.message}"
        }
        try {
            ctx.contentResolver.query(PREVIEW_URI, null, null, null, null)?.use { c ->
                val col = Cols(c)
                while (c.moveToNext()) {
                    programs.add(
                        Program(
                            id = col.lng(c, "_id"),
                            channelId = col.lng(c, "channel_id", -1),
                            packageName = col.str(c, "package_name") ?: "",
                            title = col.str(c, "title"),
                            episodeTitle = col.str(c, "episode_title"),
                            season = col.str(c, "season_display_number"),
                            episode = col.str(c, "episode_display_number"),
                            type = col.int(c, "type", -1),
                            positionMs = col.lng(c, "last_playback_position_millis", -1),
                            durationMs = col.lng(c, "duration_millis", -1),
                            posterUri = col.str(c, "poster_art_uri"),
                            thumbnailUri = col.str(c, "thumbnail_uri"),
                            aspect = col.int(c, "poster_art_aspect_ratio", TvConstants.ASPECT_RATIO_16_9),
                            intentUri = col.str(c, "intent_uri"),
                            contentId = col.str(c, "content_id"),
                            description = col.str(c, "short_description"),
                            browsable = col.int(c, "browsable", 1) != 0,
                            weight = col.int(c, "weight", 0),
                        )
                    )
                }
            } ?: run { error = (error?.plus("; ") ?: "") + "preview query returned no cursor" }
        } catch (e: Exception) {
            error = (error?.plus("; ") ?: "") + "preview programs: ${e.javaClass.simpleName}: ${e.message}"
        }
        lastError = error
        cache.clear()
        for (p in programs) cache[p.id] = p
        return Snapshot(channels, programs, error)
    }

    fun find(ctx: Context, programId: Long): Program? {
        cache[programId]?.let { return it }
        snapshot(ctx)
        return cache[programId]
    }

    /**
     * Rows to add to Continue Watching: for each app that has no Watch Next row
     * of its own, the programs of its home-screen channels that look like
     * "keep watching" (a resume-style channel name, or a saved position). The
     * app's row order is kept; they sort by when that app last played.
     */
    fun continueRows(ctx: Context, watchNextPackages: Set<String>, onlyPackage: String? = null): List<WatchNextItem> {
        val snap = snapshot(ctx)
        val byId = snap.channels.associateBy { it.id }
        val labels = HashMap<String, String>()
        val out = ArrayList<WatchNextItem>()
        val grouped = snap.programs
            .filter { it.browsable && !it.title.isNullOrBlank() }
            .filter { onlyPackage == null || it.packageName == onlyPackage }
            .filter { it.packageName !in watchNextPackages && it.packageName != ctx.packageName }
            .groupBy { it.channelId }
        for ((channelId, progs) in grouped) {
            val ch = byId[channelId]
            if (ch != null && !ch.browsable) continue
            val resumeChannel = ch?.looksLikeResume == true
            val keep = progs.filter { resumeChannel || it.positionMs > 0 }
            if (keep.isEmpty()) continue
            // Higher weight shows first on the home screen; ties keep insertion (id) order.
            val ordered = keep.sortedWith(compareByDescending<Program> { it.weight }.thenBy { it.id })
            val playedAt = lastPlayed[ordered.first().packageName] ?: 0L
            ordered.forEachIndexed { i, p ->
                val label = labels.getOrPut(p.packageName) { WatchNextRepository.appLabelFor(ctx, p.packageName) }
                out.add(toItem(p, label, (playedAt - i).coerceAtLeast(0)))
            }
        }
        return out
    }

    fun toItem(p: Program, appLabel: String, engagementMs: Long) = WatchNextItem(
        id = -p.id,
        packageName = p.packageName,
        appLabel = appLabel,
        title = p.title,
        episodeTitle = p.episodeTitle,
        season = p.season,
        episode = p.episode,
        type = p.type,
        watchNextType = TvConstants.WATCH_NEXT_TYPE_CONTINUE,
        positionMs = p.positionMs,
        durationMs = p.durationMs,
        lastEngagementMs = engagementMs,
        posterUri = p.posterUri,
        thumbnailUri = p.thumbnailUri,
        aspect = p.aspect,
        intentUri = p.intentUri,
        contentId = p.contentId,
        description = p.description,
        browsable = p.browsable,
        source = "channel",
    )

    fun channelJson(ch: Channel, programs: List<Program>, artBase: String): JSONObject {
        val arr = org.json.JSONArray()
        for (p in programs.sortedWith(compareByDescending<Program> { it.weight }.thenBy { it.id })) {
            arr.put(
                JSONObject()
                    .put("id", -p.id)
                    .put("programId", p.id)
                    .put("title", p.title ?: "")
                    .put("episodeTitle", p.episodeTitle ?: "")
                    .put("season", p.season ?: "")
                    .put("episode", p.episode ?: "")
                    .put("type", TvConstants.typeName(p.type))
                    .put("positionMs", p.positionMs)
                    .put("durationMs", p.durationMs)
                    .put("weight", p.weight)
                    .put("browsable", p.browsable)
                    .put("art", if (p.posterUri != null || p.thumbnailUri != null) "$artBase/api/art/${-p.id}" else "")
                    .put("artSource", p.posterUri ?: p.thumbnailUri ?: "")
                    .put("intentUri", p.intentUri ?: "")
                    .put("contentId", p.contentId ?: "")
                    .put("description", p.description ?: "")
                    .put("launch", "$artBase/api/launch?id=${-p.id}")
            )
        }
        return JSONObject()
            .put("channelId", ch.id)
            .put("package", ch.packageName)
            .put("name", ch.name)
            .put("type", ch.type)
            .put("browsable", ch.browsable)
            .put("looksLikeResume", ch.looksLikeResume)
            .put("appLinkIntentUri", ch.appLinkIntentUri ?: "")
            .put("programCount", programs.size)
            .put("programs", arr)
    }

    private class Cols(c: Cursor) {
        private val idx = HashMap<String, Int>()

        init {
            for (name in c.columnNames) idx[name] = c.getColumnIndex(name)
        }

        fun str(c: Cursor, name: String): String? {
            val i = idx[name] ?: return null
            return if (i < 0 || c.isNull(i)) null else c.getString(i)
        }

        fun lng(c: Cursor, name: String, def: Long = 0): Long {
            val i = idx[name] ?: return def
            return if (i < 0 || c.isNull(i)) def else c.getLong(i)
        }

        fun int(c: Cursor, name: String, def: Int = 0): Int {
            val i = idx[name] ?: return def
            return if (i < 0 || c.isNull(i)) def else c.getInt(i)
        }
    }
}
