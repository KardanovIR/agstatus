package com.kardanov.agstatus.ui

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.runtime.Immutable
import androidx.compose.ui.graphics.Color
import com.kardanov.agstatus.DisplayStatus
import kotlin.math.max

/*
 * A change of state on one card, shown: the iPhone's and the web's reading,
 * colours and mark (public/app.js, "A change of state, shown": readingTo,
 * easeColours, markChange), as one immutable timeline per card. Nothing here
 * runs: a frame's time reads it. Times are the frame clock's milliseconds.
 */

/** The glide: speed u²(1−u)⁴, so it sets off and lands without a jolt and never goes past. */
internal fun glide(u: Float): Float {
    if (u <= 0f) return 0f
    if (u >= 1f) return 1f
    val x = u.toDouble()
    return (x * x * x * (35.0 + x * (-105.0 + x * (126.0 + x * (-70.0 + x * 15.0))))).coerceIn(0.0, 1.0).toFloat()
}

internal object ReadingTimes {
    const val ROLL_MS = 400L
    const val NEXT_MS = 300L
    const val UNSEEN_MS = 60L
    const val MARK_APART_MS = 2_000L
    const val MARK_GONE = 0.05f
    const val PHASE_PEAK = 0.55f
    const val PHASE_PEAK_MORE = 0.70f
    val Hold: Easing = LinearEasing
    val Rise: Easing = CubicBezierEasing(0f, 0f, 0.58f, 1f)
    val Fall: Easing = FastOutSlowInEasing
    val InkEase: Easing = CubicBezierEasing(0.6f, 0f, 0.4f, 1f)
}

/** The iPad's columns: a change within one is a phase, between two a turn. */
internal val DisplayStatus.lane: Int
    get() = when (this) {
        DisplayStatus.PLANNING, DisplayStatus.CODING, DisplayStatus.TESTING, DisplayStatus.WORKING -> 1
        DisplayStatus.DONE, DisplayStatus.IDLE -> 2
        DisplayStatus.BLOCKED -> 3
    }

/** A mark's opacity [values] at [times] (ms from its start), each step on its easing. */
@Immutable
internal class MarkPlan(val values: FloatArray, val times: LongArray, val eases: Array<Easing>) {
    val length: Long get() = times.last()

    fun opacityAt(ms: Long): Float {
        if (ms <= 0) return values[0]
        for (i in 1 until times.size) {
            if (ms < times[i]) {
                val u = (ms - times[i - 1]).toFloat() / (times[i] - times[i - 1])
                return values[i - 1] + (values[i] - values[i - 1]) * eases[i - 1].transform(u)
            }
        }
        return values.last()
    }

    /** The same plan, every time stretched by [by] (the animator scale). */
    fun stretched(by: Float): MarkPlan =
        if (by == 1f) this else MarkPlan(values, LongArray(times.size) { (times[it] * by).toLong() }, eases)

    companion object {
        fun phase(p: Float) = MarkPlan(
            floatArrayOf(0f, 0f, p, p, 0f), longArrayOf(0, 180, 300, 450, 1050),
            arrayOf(ReadingTimes.Hold, ReadingTimes.Rise, ReadingTimes.Hold, ReadingTimes.Fall),
        )

        fun turn(s: Float) = MarkPlan(
            floatArrayOf(s, s, 1f, 0f), longArrayOf(0, 180, 280, 1080),
            arrayOf(ReadingTimes.Hold, ReadingTimes.Rise, ReadingTimes.Fall),
        )

        fun heldPhase(p: Float) = MarkPlan(
            floatArrayOf(p, p, 0f), longArrayOf(0, 1600, 2000), arrayOf(ReadingTimes.Hold, ReadingTimes.Fall),
        )

        fun heldTurn() = MarkPlan(
            floatArrayOf(1f, 1f, 0f), longArrayOf(0, 2700, 3000), arrayOf(ReadingTimes.Hold, ReadingTimes.Fall),
        )

        fun loss(s: Float) = MarkPlan(floatArrayOf(s, 0f), longArrayOf(0, 120), arrayOf(ReadingTimes.Fall))
    }
}

/** A card's surface and its edge as it shows over that surface: both opaque. */
@Immutable
internal data class Look(val surface: Color, val edge: Color)

/** Mixes [from] into [to] by [share] per sRGB channel: what drawing [from] at that alpha over [to] shows. */
internal fun mix(from: Color, to: Color, share: Float): Color = Color(
    red = to.red + (from.red - to.red) * share,
    green = to.green + (from.green - to.green) * share,
    blue = to.blue + (from.blue - to.blue) * share,
    alpha = 1f,
)

internal enum class ChangeKind {
    /** Not news the reader sees arrive: no roll, no ease, no mark; a mark showing goes. */
    DRAWN,

    /** News, with animations off: no roll and no ease, a held mark. */
    MARKED,

    /** News: the reading rolls, the colours ease, the edge is marked. */
    ROLLED,
}

/** One card's change of state at [t], with what it showed then ([shows]) and the new state's [ink]. */
internal class Change(
    val kind: ChangeKind,
    val was: DisplayStatus,
    val now: DisplayStatus,
    val wasStale: Boolean,
    val t: Long,
    val shows: Look,
    val ink: Color,
    val contrastMore: Boolean,
    /** The animator duration scale; 0 is a device that asked for no animations (MARKED). */
    val scale: Float,
)

/**
 * One card's motion: the strip's readings above the newest ([was], oldest
 * first) and when each roll sets off ([rolls]); the colours' ease; the edge's
 * mark and its ink; and when the last mark rose ([rose]), which outlives the
 * rest for the 2 s rule.
 */
@Immutable
internal data class CardMotion(
    val was: List<DisplayStatus> = emptyList(),
    val rolls: List<Long> = emptyList(),
    val rollMs: Long = ReadingTimes.ROLL_MS,
    val easeFrom: Look? = null,
    val easeAt: Long = 0L,
    val easeMs: Long = ReadingTimes.ROLL_MS,
    val mark: MarkPlan? = null,
    val markAt: Long = 0L,
    val ink: Color = Color.Unspecified,
    val inkFrom: Color? = null,
    val inkAt: Long = 0L,
    val inkMs: Long = ReadingTimes.ROLL_MS,
    val rose: Long? = null,
) {
    /** Whether anything on the card moves: a frame's time is read only then. */
    val moving: Boolean get() = rolls.isNotEmpty() || easeFrom != null || mark != null || inkFrom != null

    /** Lines the strip still has to rise: each roll's share left, a roll still waiting a whole line. */
    fun rollLeft(t: Long): Float {
        var left = 0f
        for (r in rolls) left += 1f - glide((t - r).toFloat() / rollMs)
        return left
    }

    /** The share of the old look still showing over the new: 1 at the change, 0 once eased. */
    fun easeShare(t: Long): Float = if (easeFrom == null) 0f else 1f - glide((t - easeAt).toFloat() / easeMs)

    fun markOpacity(t: Long): Float = mark?.opacityAt(t - markAt) ?: 0f

    fun inkAt(t: Long): Color {
        val from = inkFrom ?: return ink
        val u = ((t - inkAt).toFloat() / inkMs).coerceIn(0f, 1f)
        return mix(from, ink, 1f - ReadingTimes.InkEase.transform(u))
    }

    /** What the card shows at [t], given its look at rest in the state it is in. */
    fun lookAt(t: Long, rest: Look): Look {
        val from = easeFrom ?: return rest
        val share = easeShare(t)
        return Look(mix(from.surface, rest.surface, share), mix(from.edge, rest.edge, share))
    }

    /**
     * Until when the card draws as it does at [t]: a mark holding still with
     * nothing else moving (animations off holds one for 1.6 or 2.7 s). The
     * board takes no frame for it until then. [t] itself while anything moves.
     */
    fun stillUntil(t: Long): Long {
        if (rolls.isNotEmpty() || easeFrom != null || inkFrom != null) return t
        val plan = mark ?: return Long.MAX_VALUE
        val ms = t - markAt
        for (i in 1 until plan.times.size) {
            if (ms < plan.times[i]) return if (plan.values[i - 1] == plan.values[i]) markAt + plan.times[i] else t
        }
        return t
    }

    /** The same motion with whatever has ended by [t] gone: the strip once its last roll lands. */
    fun settledAt(t: Long): CardMotion {
        val landed = rolls.isNotEmpty() && t >= rolls.last() + rollMs
        val eased = easeFrom != null && t >= easeAt + easeMs
        val marked = mark != null && t >= markAt + mark.length
        val inked = inkFrom != null && t >= inkAt + inkMs
        if (!landed && !eased && !marked && !inked) return this
        return copy(
            was = if (landed) emptyList() else was,
            rolls = if (landed) emptyList() else rolls,
            easeFrom = if (eased) null else easeFrom,
            mark = if (marked) null else mark,
            inkFrom = if (inked) null else inkFrom,
        )
    }

    /** Everything moving ends where it was going: the card drawn at rest. The 2 s rule keeps its time. */
    fun stopped(): CardMotion = CardMotion(ink = ink, rose = rose)

    /** This motion after [c]: the web's readingTo, easeColours and markChange, in that order. */
    fun after(c: Change): CardMotion {
        val stretch = if (c.scale > 0f) c.scale else 1f
        val roll = (ReadingTimes.ROLL_MS * stretch).toLong()

        // readingTo: rolls that have landed leave the strip.
        var was = was
        var rolls = rolls
        while (rolls.isNotEmpty() && c.t - rolls[0] >= rollMs) {
            rolls = rolls.drop(1)
            was = was.drop(1)
        }
        var at: Long? = null
        if (c.was != c.now) {
            if (c.kind != ChangeKind.ROLLED || c.wasStale) {
                was = emptyList()
                rolls = emptyList()
            } else {
                val last = rolls.lastOrNull()
                if (last != null && c.t < last + (ReadingTimes.UNSEEN_MS * stretch).toLong()) {
                    if (was.last() == c.now) {
                        was = was.dropLast(1)
                        rolls = rolls.dropLast(1)
                    } else {
                        at = max(c.t, last)
                    }
                } else {
                    val start = if (last == null) c.t else max(c.t, last + (ReadingTimes.NEXT_MS * stretch).toLong())
                    was = was + c.was
                    rolls = rolls + start
                    at = start
                }
            }
        }

        // easeColours: a rolled change eases from what showed; any other is drawn.
        val eases = c.kind == ChangeKind.ROLLED
        var next = copy(
            was = was,
            rolls = rolls,
            // One scale for a whole strip: a change of the setting stops everything first.
            rollMs = roll,
            easeFrom = if (eases) c.shows else null,
            easeAt = c.t,
            easeMs = roll,
        )

        // markChange.
        if (c.was == c.now) return next
        val plan = mark
        val due = plan != null && c.t < markAt + plan.length
        val showing = if (due) plan!!.opacityAt(c.t - markAt) else 0f
        if (c.kind == ChangeKind.DRAWN || c.now == DisplayStatus.BLOCKED) {
            if (!due) return next.copy(mark = null)
            return if (showing > 0.001f) {
                next.copy(mark = MarkPlan.loss(showing).stretched(stretch), markAt = c.t)
            } else {
                next.copy(mark = null)
            }
        }
        val turn = c.was.lane != c.now.lane
        val apart = (ReadingTimes.MARK_APART_MS * stretch).toLong()
        val glint = !turn && (showing >= ReadingTimes.MARK_GONE || (rose != null && c.t - rose < apart))
        if (glint && !due) return next.copy(mark = null)
        val inkStart = if (glint && at != null) at else c.t
        val seen = due && (showing > 0.001f || plan!!.opacityAt(inkStart - markAt) > 0.001f)
        val from = if (c.kind == ChangeKind.ROLLED && seen) inkAt(c.t) else null
        next = next.copy(ink = c.ink, inkFrom = from, inkAt = inkStart, inkMs = roll)
        if (glint) return next
        val p = if (c.contrastMore) ReadingTimes.PHASE_PEAK_MORE else ReadingTimes.PHASE_PEAK
        val s = showing.coerceIn(0f, 1f)
        val held = c.kind == ChangeKind.MARKED
        val newPlan = when {
            turn && held -> MarkPlan.heldTurn()
            turn -> MarkPlan.turn(s).stretched(stretch)
            held -> MarkPlan.heldPhase(p)
            else -> MarkPlan.phase(p).stretched(stretch)
        }
        return next.copy(mark = newPlan, markAt = c.t, rose = c.t)
    }
}
