package dev.shieldbridge

/**
 * When is a playlist item finished? Pure logic, no Android, so it can be unit
 * tested. PlaylistPlayer feeds it one [Obs] every couple of seconds and acts
 * on the answer.
 *
 * Signals, strongest first:
 *  - the app reports a length and position, and the position reaches the
 *    credits (or the very end in "end" mode);
 *  - the position jumps from near the end back to the start, or the title
 *    changes after a long watch: the app autoplayed its own next episode;
 *  - the app's session stops or disappears after it played near the end,
 *    or, when the app reports no length, after a long enough watch.
 * Stopping early, or another app starting to play, means the person left
 * the playlist: it stops waiting rather than skipping ahead.
 */
object PlaylistRules {

    enum class Action { WAIT, PRESS_OK, ADVANCE, INTERRUPTED, GAVE_UP }

    /** How the player decides an item is over. */
    enum class Mode { CREDITS, END, MANUAL;
        companion object {
            fun parse(s: String?): Mode = when (s?.lowercase()) {
                "end" -> END
                "manual" -> MANUAL
                else -> CREDITS
            }
        }
    }

    /** What the media session of the item's app looks like right now. */
    data class Obs(
        /** The app has a media session at all. */
        val present: Boolean,
        /** playing | paused | buffering | seeking | stopped | none | error */
        val state: String = "none",
        val title: String = "",
        val positionMs: Long = 0,
        val durationMs: Long = 0,
        /** Package of another app that is playing now, if any. */
        val otherPlaying: String = "",
    )

    /** Mutable memory of one item's playback. */
    class Track(val launchedAt: Long, val knownDurationMs: Long = 0) {
        var sawPlayingAt = 0L
        var firstTitle = ""
        var playedMs = 0L
        var lastTickAt = 0L
        var lastPos = 0L
        var lastDur = 0L
        var okPressed = false
        var pausedSince = 0L
        var goneSince = 0L
    }

    const val SETTLE_MS = 8_000L
    const val PRESS_OK_AFTER_MS = 15_000L
    const val LAUNCH_GIVE_UP_MS = 10 * 60_000L
    const val SESSION_GONE_GRACE_MS = 6_000L
    const val PAUSE_GIVE_UP_MS = 4 * 3600_000L
    /** With no length from the app, a stop after this much watching counts as finished. */
    const val UNKNOWN_LENGTH_MIN_WATCH_MS = 15 * 60_000L
    /** A title change only means "next episode" after this much watching. */
    const val TITLE_CHANGE_MIN_WATCH_MS = 10 * 60_000L

    /** Time left at which the item counts as done. */
    fun marginMs(durationMs: Long, mode: Mode): Long = when (mode) {
        Mode.END -> 5_000L
        Mode.MANUAL -> 0L
        Mode.CREDITS ->
            if (durationMs >= 75 * 60_000L) (durationMs * 0.04).toLong().coerceIn(60_000L, 6 * 60_000L)  // a film
            else (durationMs * 0.03).toLong().coerceIn(20_000L, 90_000L)                                 // an episode
    }

    fun decide(t: Track, o: Obs, now: Long, mode: Mode, okAllowed: Boolean = true): Action {
        val dt = if (t.lastTickAt > 0) (now - t.lastTickAt).coerceIn(0L, 30_000L) else 0L
        t.lastTickAt = now

        if (t.sawPlayingAt == 0L) {
            // Right after a launch the previous item may still be playing its
            // credits in the same app; give the new one a moment to take over.
            if (now - t.launchedAt < SETTLE_MS) return Action.WAIT
            val dur = duration(t, o)
            val stale = dur > 0 && o.positionMs >= dur - marginMs(dur, mode).coerceAtLeast(30_000L)
            if (o.present && o.state == "playing" && !stale) {
                t.sawPlayingAt = now
                t.firstTitle = o.title
                remember(t, o)
                return Action.WAIT
            }
            val waited = now - t.launchedAt
            // Never "press OK" over something that plays (it could pause it).
            if (okAllowed && !t.okPressed && waited >= PRESS_OK_AFTER_MS && !(o.present && o.state == "playing")) {
                t.okPressed = true
                return Action.PRESS_OK
            }
            if (waited >= LAUNCH_GIVE_UP_MS) return Action.GAVE_UP
            return Action.WAIT
        }

        if (o.otherPlaying.isNotEmpty()) return Action.INTERRUPTED
        if (mode == Mode.MANUAL) {
            if (o.present && o.state == "playing") t.playedMs += dt
            return Action.WAIT
        }

        if (!o.present) {
            if (t.goneSince == 0L) t.goneSince = now
            return if (now - t.goneSince >= SESSION_GONE_GRACE_MS) ended(t) else Action.WAIT
        }
        t.goneSince = 0L

        when (o.state) {
            "playing" -> {
                t.playedMs += dt
                t.pausedSince = 0L
                val dur = duration(t, o)
                // The app went on to its own next episode: position back near zero after the end.
                if (t.lastDur > 0 && t.lastPos >= t.lastDur * 0.85 && dur > 0 && o.positionMs < dur * 0.1 &&
                    (o.durationMs != t.lastDur || o.positionMs + 60_000L < t.lastPos)) return Action.ADVANCE
                if (t.firstTitle.isNotBlank() && o.title.isNotBlank() && o.title != t.firstTitle &&
                    t.playedMs >= TITLE_CHANGE_MIN_WATCH_MS &&
                    (t.lastDur <= 0 || t.lastPos >= t.lastDur * 0.85)) return Action.ADVANCE
                if (t.firstTitle.isBlank() && o.title.isNotBlank()) t.firstTitle = o.title
                remember(t, o)
                if (dur > 0 && o.positionMs > 0 && o.positionMs >= dur - marginMs(dur, mode)) return Action.ADVANCE
                return Action.WAIT
            }
            "paused" -> {
                remember(t, o)
                if (t.pausedSince == 0L) t.pausedSince = now
                return if (now - t.pausedSince >= PAUSE_GIVE_UP_MS) Action.INTERRUPTED else Action.WAIT
            }
            "buffering", "seeking" -> {
                remember(t, o)
                return Action.WAIT
            }
            else -> return ended(t)   // stopped, none, error
        }
    }

    private fun duration(t: Track, o: Obs): Long = if (o.durationMs > 0) o.durationMs else t.knownDurationMs

    private fun remember(t: Track, o: Obs) {
        val dur = duration(t, o)
        if (dur > 0) t.lastDur = dur
        if (o.positionMs > 0) t.lastPos = o.positionMs
    }

    /** The app stopped playing. Finished, or did the person stop it early? */
    private fun ended(t: Track): Action {
        if (t.lastDur > 0 && t.lastPos > 0) return if (t.lastPos >= t.lastDur * 0.9) Action.ADVANCE else Action.INTERRUPTED
        return if (t.playedMs >= UNKNOWN_LENGTH_MIN_WATCH_MS) Action.ADVANCE else Action.INTERRUPTED
    }
}
