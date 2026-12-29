package com.kardanov.agstatus.ui

import androidx.annotation.VisibleForTesting
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LongState
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kardanov.agstatus.BoardFrame
import com.kardanov.agstatus.DisplayStatus
import com.kardanov.agstatus.Session
import com.kardanov.agstatus.Theme
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.ceil

/** What the board reads from the device: the animator scale every frame, the contrast only at a change. */
internal class MotionSense(val scale: Float, val contrastMore: () -> Boolean)

/**
 * One card's motion, kept by session id above the list, so a card the list
 * drops and makes again carries on where it was and never replays.
 * [strip] is read where the reading is composed; [motion] only where the
 * card is drawn and the strip is moved, with [clock].
 */
@Stable
internal class CardMotionState(val clock: LongState, internal var heard: Session) {
    var strip: List<DisplayStatus> by mutableStateOf(emptyList())
        private set
    var motion: CardMotion by mutableStateOf(CardMotion())
        private set

    internal fun publish(next: CardMotion) {
        if (next == motion) return
        motion = next
        if (strip != next.was) strip = next.was
    }
}

/**
 * The board's news, applied on the frame clock. A frame from the store is
 * shown at the next frame's tick, before that frame composes, with each
 * card's motion beside it: whatever composes first, the card and its reading
 * agree. Then each frame moves only what moves, by its own times, until
 * nothing does; at rest the loop waits and asks for no frame.
 */
@Stable
internal class BoardMotions(
    first: BoardFrame,
    private val staleNow: () -> Long,
    /**
     * The keys of the items in the list's last layout. A change on a card
     * outside it was not seen to arrive, so it is drawn: scrolled into view,
     * the card is at rest in its new state, as the iPhone's list has it. A
     * card composed only ahead of a scroll is outside it too.
     */
    private val inView: () -> Set<Any>,
) {
    /** The frame the board draws. */
    var shown: BoardFrame by mutableStateOf(first)
        private set

    /** Whether the frame shown is news the reader saw arrive: the bar moves only then. */
    var live: Boolean by mutableStateOf(false)
        private set

    /**
     * Whether this layout pass's placements are news. It is true from the tick
     * that applies a live frame until the next tick, so only that frame's
     * arrivals, removals and moves take the springs. A turn, a resize or
     * anything else that lays the list out again is placed. WhenLive reads it
     * as a spring starts, which is in a coroutine the measure pass launches,
     * before the next frame's tick. It is a plain field, so nothing composes
     * from it.
     */
    var springs = false
        private set

    private val clock = mutableLongStateOf(0L)
    private val cards = HashMap<String, CardMotionState>()
    private val busy = LinkedHashSet<CardMotionState>()
    private var incoming: BoardFrame? = null
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var scale = Float.NaN
    private var lastFrame = 0L
    private var stillUntil = 0L

    /** Frames the loop has taken: none at rest. */
    @VisibleForTesting
    internal var ticks = 0
        private set

    internal companion object {
        /** A frame at 60 Hz: the loop wakes this much before a hold ends. */
        const val FRAME_MS = 16L

        /** A hold the loop sleeps through: only animations-off marks hold this long. */
        const val LONG_HOLD_MS = 250L

        /** The board's holder last made, for a test to count its frames. */
        @VisibleForTesting
        internal var latestForTest: java.lang.ref.WeakReference<BoardMotions>? = null
    }

    init {
        for (session in first.sessions) cards[session.id] = CardMotionState(clock, session)
        latestForTest = java.lang.ref.WeakReference(this)
    }

    operator fun get(id: String): CardMotionState? = cards[id]

    suspend fun run(frames: StateFlow<BoardFrame>, sense: () -> MotionSense) = coroutineScope {
        launch {
            frames.collect { frame ->
                if (frame.serial != shown.serial) {
                    incoming = frame
                    wake.trySend(Unit)
                }
            }
        }
        while (true) {
            // Never waits while the springs are on, so the next frame's tick
            // turns them off.
            if (incoming == null && !springs) {
                when {
                    busy.isEmpty() -> wake.receive()
                    // Only marks holding still, for long (animations off holds one 1.6 or
                    // 2.7 s): no frame until the first of them moves again, or news.
                    stillUntil - lastFrame > LONG_HOLD_MS -> withTimeoutOrNull(stillUntil - lastFrame - FRAME_MS) { wake.receive() }
                }
            }
            withFrameMillis { t -> tick(t, sense()) }
        }
    }

    private fun tick(t: Long, sense: MotionSense) {
        springs = false
        ticks++
        if (sense.scale != scale) {
            // Animations turned off or on: whatever moves ends where it was going.
            if (!scale.isNaN()) stopAll()
            scale = sense.scale
        }
        incoming?.let {
            incoming = null
            apply(it, t, sense)
        }
        val each = busy.iterator()
        while (each.hasNext()) {
            val card = each.next()
            card.publish(card.motion.settledAt(t))
            if (!card.motion.moving) each.remove()
        }
        clock.longValue = t
        lastFrame = t
        stillUntil = busy.minOfOrNull { it.motion.stillUntil(t) } ?: Long.MAX_VALUE
    }

    private fun apply(frame: BoardFrame, t: Long, sense: MotionSense) {
        val live = frame.isNewsSince(shown.serial)
        val now = staleNow()
        val more by lazy(LazyThreadSafetyMode.NONE) { sense.contrastMore() }
        // Read once a frame, and only for a frame that changes a card's state.
        val seen by lazy(LazyThreadSafetyMode.NONE) { inView() }
        val present = HashSet<String>(frame.sessions.size)
        for (session in frame.sessions) {
            present += session.id
            val display = session.displayStatus
            val stale = session.isStale(now)
            val card = cards[session.id]
            if (card == null) {
                cards[session.id] = CardMotionState(clock, session)
                continue
            }
            // What the card showed until now, stale or not by the same clock
            // the board draws staleness with.
            val was = card.heard.displayStatus
            val wasStale = card.heard.isStale(now)
            card.heard = session
            if (was == display && wasStale == stale) continue
            val next = if (stale) {
                card.motion.stopped()
            } else {
                card.motion.after(
                    Change(
                        kind = when {
                            !live || session.id !in seen -> ChangeKind.DRAWN
                            sense.scale == 0f -> ChangeKind.MARKED
                            else -> ChangeKind.ROLLED
                        },
                        was = was,
                        now = display,
                        wasStale = wasStale,
                        t = t,
                        shows = card.motion.lookAt(t, lookOf(was, wasStale)),
                        ink = Theme.colorFor(display),
                        contrastMore = more,
                        scale = sense.scale,
                    ),
                )
            }
            card.publish(next)
            if (next.moving) busy += card
        }
        val gone = cards.keys.filter { it !in present }
        for (id in gone) {
            cards.remove(id)?.let { card ->
                card.publish(card.motion.stopped())
                busy -= card
            }
        }
        shown = frame
        this.live = live
        springs = live
    }

    private fun stopAll() {
        for (card in busy) card.publish(card.motion.stopped())
        busy.clear()
    }
}

/** A card's look at rest: its surface, and its edge as it shows over that surface. */
internal fun lookOf(display: DisplayStatus, stale: Boolean): Look {
    val surface = Theme.cardSurface(display, stale)
    return Look(surface, Theme.cardEdge(display, stale).compositeOver(surface))
}

// MARK: - The surface and the edge

/**
 * A card's surface and edge, and the edge's mark, drawn by one node: what
 * `background(surface)` and `border(1.dp, edge, shape)` drew, with the same
 * calls in the same order (the border's own geometry: a stroke of ceil(1dp)
 * inside the shape), so a card at rest is drawn exactly as before. While the
 * colours ease, it draws the colours that show, each once; over the edge, the
 * mark, the same stroke in its ink at its opacity. The clock is read only
 * while something moves.
 */
internal fun Modifier.cardColours(surface: Color, edge: Color, state: CardMotionState?): Modifier =
    this then CardColoursElement(surface, edge, state)

private data class CardColoursElement(
    val surface: Color,
    val edge: Color,
    val state: CardMotionState?,
) : ModifierNodeElement<CardColoursNode>() {
    override fun create() = CardColoursNode(surface, edge, state)

    override fun update(node: CardColoursNode) {
        node.surface = surface
        node.edge = edge
        node.state = state
        node.invalidateDraw()
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "cardColours"
    }
}

private class CardColoursNode(var surface: Color, var edge: Color, var state: CardMotionState?) :
    Modifier.Node(), DrawModifierNode {
    override fun ContentDrawScope.draw() {
        val card = state
        val m = card?.motion?.takeIf { it.moving }
        val t = if (m != null) card.clock.longValue else 0L
        val look = if (m?.easeFrom != null) m.lookAt(t, Look(surface, edge.compositeOver(surface))) else null
        drawRect(look?.surface ?: surface)
        drawContent()
        val stroke = ceil(1.dp.toPx())
        val half = stroke / 2
        val topLeft = Offset(half, half)
        val inner = Size(size.width - stroke, size.height - stroke)
        val radius = CornerRadius(16.dp.toPx() - half)
        drawRoundRect(look?.edge ?: edge, topLeft, inner, radius, Stroke(stroke))
        if (m != null) {
            val opacity = m.markOpacity(t)
            if (opacity > 0f) drawRoundRect(m.inkAt(t), topLeft, inner, radius, Stroke(stroke), alpha = opacity)
        }
    }
}

// MARK: - The reading's window

/**
 * The reading while it rolls: every reading on the strip, the newest last,
 * one line apart in a window one line tall, as wide as the widest. The
 * strip rises in its layer alone, so a roll recomposes and measures nothing.
 * [alignEnd] on the row header, where the reading stands at the end.
 */
@Composable
internal fun ReadingWindow(
    readings: List<DisplayStatus>,
    state: CardMotionState,
    alignEnd: Boolean,
    said: String,
    glyph: Dp,
) {
    Layout(
        content = { for (reading in readings) Reading(reading, glyph) },
        modifier = Modifier
            .clearAndSetSemantics { contentDescription = said }
            .clipToBounds(),
    ) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val rows = measurables.map { it.measure(loose) }
        val width = rows.maxOf { it.width }
        val pitch = rows.last().height
        val newest = rows.lastIndex
        layout(width, pitch) {
            rows.forEachIndexed { i, row ->
                val x = if (alignEnd) width - row.width else 0
                row.placeRelativeWithLayer(x, (i - newest) * pitch) {
                    translationY = state.motion.rollLeft(state.clock.longValue) * pitch
                }
            }
        }
    }
}

/** One reading, as StatusMark draws it at rest. */
@Composable
private fun Reading(status: DisplayStatus, glyph: Dp) {
    val color = Theme.colorFor(status)
    Row(
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(imageVector = Theme.iconFor(status), contentDescription = null, tint = color, modifier = Modifier.size(glyph))
        Text(
            text = status.label.uppercase(),
            style = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 0.6.sp),
            color = color,
            maxLines = 1,
        )
    }
}

/** A card's colours at rest, with no motion: for the test that holds them to background and border. */
@VisibleForTesting
internal fun Modifier.cardColoursForTest(surface: Color, edge: Color): Modifier = cardColours(surface, edge, null)
