package dev.shieldbridge

import dev.shieldbridge.PlaylistRules.Action
import dev.shieldbridge.PlaylistRules.Mode
import dev.shieldbridge.PlaylistRules.Obs
import dev.shieldbridge.PlaylistRules.Track
import org.junit.Assert.assertEquals
import org.junit.Test

class PlaylistRulesTest {

    private val min = 60_000L

    /** Feeds observations every 2 s from t=0 and returns the first non-WAIT action and when. */
    private fun run(track: Track, mode: Mode = Mode.CREDITS, okAllowed: Boolean = true, obs: (Long) -> Obs): Pair<Action, Long> {
        var now = 0L
        while (now < 6 * 3600_000L) {
            val a = PlaylistRules.decide(track, obs(now), now, mode, okAllowed)
            if (a != Action.WAIT) return Pair(a, now)
            now += 2_000L
        }
        return Pair(Action.WAIT, now)
    }

    private fun playing(pos: Long, dur: Long, title: String = "Show | S1 E1") =
        Obs(present = true, state = "playing", title = title, positionMs = pos, durationMs = dur)

    @Test fun episodeAdvancesAtCredits() {
        val dur = 44 * min
        val (a, at) = run(Track(0)) { now -> playing((now - 10_000L).coerceAtLeast(0), dur) }
        assertEquals(Action.ADVANCE, a)
        // 3 % of 44 min is 79 s of credits
        val margin = PlaylistRules.marginMs(dur, Mode.CREDITS)
        assert(at - 10_000L >= dur - margin && at - 10_000L < dur - margin + 4_000L) { "advanced at $at" }
    }

    @Test fun endModeWaitsForTheEnd() {
        val dur = 30 * min
        val (a, at) = run(Track(0), Mode.END) { now -> playing(now, dur) }
        assertEquals(Action.ADVANCE, a)
        assert(at >= dur - 5_000L) { "advanced at $at" }
    }

    @Test fun manualNeverAdvances() {
        val (a, _) = run(Track(0), Mode.MANUAL) { now -> if (now < 3600_000L) playing(now, 30 * min) else Obs(present = false) }
        assertEquals(Action.WAIT, a)
    }

    @Test fun stoppingEarlyInterrupts() {
        val (a, _) = run(Track(0)) { now -> if (now < 10 * min) playing(now, 44 * min) else Obs(true, "stopped") }
        assertEquals(Action.INTERRUPTED, a)
    }

    @Test fun stopNearEndAdvances() {
        val dur = 44 * min
        // jumps from 40 min straight to stopped (the person pressed back in the credits)
        val (a, _) = run(Track(0)) { now -> if (now < 20_000L) playing(41 * min + now, dur) else Obs(true, "stopped") }
        assertEquals(Action.ADVANCE, a)
    }

    @Test fun unknownLengthNeedsLongWatchBeforeStopCounts() {
        val short = run(Track(0)) { now -> if (now < 5 * min) Obs(true, "playing") else Obs(false) }
        assertEquals(Action.INTERRUPTED, short.first)
        val long = run(Track(0)) { now -> if (now < 40 * min) Obs(true, "playing") else Obs(false) }
        assertEquals(Action.ADVANCE, long.first)
    }

    @Test fun sessionBlinkIsIgnored() {
        val dur = 44 * min
        val (a, _) = run(Track(0)) { now ->
            if (now in 5 * min..5 * min + 4_000L) Obs(false) else playing(now, dur)
        }
        assertEquals(Action.ADVANCE, a)   // reached the credits, not interrupted by the 4 s gap
    }

    @Test fun knownDurationFromSearchFillsIn() {
        val (a, at) = run(Track(0, knownDurationMs = 20 * min)) { now -> Obs(true, "playing", positionMs = now) }
        assertEquals(Action.ADVANCE, a)
        assert(at < 20 * min) { "advanced at $at" }
    }

    @Test fun pressesOkOnceWhenNothingPlays() {
        val t = Track(0)
        val (a, at) = run(t) { Obs(false) }
        assertEquals(Action.PRESS_OK, a)
        assert(at >= PlaylistRules.PRESS_OK_AFTER_MS && at < PlaylistRules.PRESS_OK_AFTER_MS + 2_000L) { "pressed at $at" }
        // then keeps waiting until it gives up
        var now = at + 2_000L
        var last = Action.WAIT
        while (now < 11 * min && last == Action.WAIT) {
            last = PlaylistRules.decide(t, Obs(false), now, Mode.CREDITS)
            now += 2_000L
        }
        assertEquals(Action.GAVE_UP, last)
    }

    @Test fun noOkWithoutAccessibility() {
        val (a, _) = run(Track(0), okAllowed = false) { Obs(false) }
        assertEquals(Action.GAVE_UP, a)
    }

    @Test fun anotherAppPlayingInterrupts() {
        val (a, _) = run(Track(0)) { now ->
            if (now < 5 * min) playing(now, 44 * min) else Obs(false, otherPlaying = "com.google.android.youtube.tv")
        }
        assertEquals(Action.INTERRUPTED, a)
    }

    @Test fun staleCreditsOfPreviousItemAreNotTakenAsPlaying() {
        val dur = 44 * min
        // for the first 20 s the previous episode's credits still play in the same app
        val (a, at) = run(Track(0)) { now ->
            if (now < 20_000L) playing(dur - 30_000L + now, dur, "Show | S1 E1") else playing(now - 20_000L, dur, "Show | S1 E2")
        }
        assertEquals(Action.ADVANCE, a)
        assert(at > 40 * min) { "advanced too early at $at" }
    }

    @Test fun appAutoplayNextEpisodeAdvances() {
        val dur = 44 * min
        // Mode END so the credits rule doesn't fire first; app rolls over to its next episode at 43:58
        val (a, at) = run(Track(0), Mode.END) { now ->
            if (now < dur - 60_000L) playing(now, dur, "Show | S1 E1") else playing(now - (dur - 60_000L), dur + 2 * min, "Show | S1 E2")
        }
        assertEquals(Action.ADVANCE, a)
        assert(at <= dur - 50_000L) { "advanced at $at" }
    }

    @Test fun longPauseGivesUp() {
        val (a, _) = run(Track(0)) { now -> if (now < 2 * min) playing(now, 44 * min) else Obs(true, "paused", positionMs = 2 * min, durationMs = 44 * min) }
        assertEquals(Action.INTERRUPTED, a)
    }
}
