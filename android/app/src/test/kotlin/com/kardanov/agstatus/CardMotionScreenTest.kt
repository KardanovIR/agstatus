package com.kardanov.agstatus

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.provider.Settings
import androidx.compose.runtime.Composer
import androidx.compose.runtime.CompositionTracer
import androidx.compose.runtime.InternalComposeTracingApi
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.kardanov.agstatus.ui.cardColoursForTest
import com.kardanov.agstatus.ui.glide
import com.kardanov.agstatus.ui.lookOf
import com.kardanov.agstatus.ui.mix
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.abs

/**
 * A change of state on a card, frame by frame, as the real app draws it on a
 * phone: the board's own frame clock stepped one frame at a time, each frame
 * drawn into a bitmap, and the app's composables counted.
 */
@OptIn(InternalComposeTracingApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CardMotionScreenTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>
    private lateinit var store: SessionStore
    private val resolver get() = ApplicationProvider.getApplicationContext<android.app.Application>().contentResolver

    private val runs = HashMap<String, Int>()
    private val tracer = object : CompositionTracer {
        override fun traceEventStart(key: Int, dirty1: Int, dirty2: Int, info: String) {
            val name = info.substringBefore(" (")
            if (name.startsWith(APP)) runs.merge(name.removePrefix(APP), 1, Int::plus)
        }

        override fun traceEventEnd() {}

        override fun isTraceInProgress(): Boolean = true
    }
    private val idle = object : CompositionTracer {
        override fun traceEventStart(key: Int, dirty1: Int, dirty2: Int, info: String) {}

        override fun traceEventEnd() {}

        override fun isTraceInProgress(): Boolean = false
    }

    private val start = System.currentTimeMillis()

    private fun session(id: String, status: AgentStatus, message: String) = Session(
        id = id,
        name = "Fix login",
        status = status,
        message = message,
        project = "acme-api",
        homeProject = "acme-api",
        createdAt = start,
        updatedAt = start,
    )

    private var board = listOf(
        session("s1", AgentStatus.CODING, "Editing src/limit.ts"),
        session("s2", AgentStatus.DONE, "Finished, 3 files changed"),
    )

    private fun launch(scale: Float = 1f) {
        Settings.Global.putFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, scale)
        scenario = ActivityScenario.launch(
            Intent(ApplicationProvider.getApplicationContext(), MainActivity::class.java)
                .putExtra("agstatus_demo", true)
                .putExtra("agstatus_demo_freeze", true),
        )
        scenario.onActivity { store = ViewModelProvider(it)[SessionStore::class.java] }
        store.showForTest(board)
        rule.waitForIdle()
    }

    @After
    fun close() {
        Composer.setTracer(idle)
        Settings.Global.putFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
        scenario.close()
    }

    private fun window(): Bitmap {
        lateinit var image: Bitmap
        scenario.onActivity { activity ->
            val view = activity.window.decorView
            image = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(image))
        }
        return image
    }

    /** The card showing [message]: its bounds in the window, in px. */
    private fun cardAt(message: String): android.graphics.Rect {
        val b = rule.onNode(hasText(message, substring = true)).fetchSemanticsNode().boundsInWindow
        return android.graphics.Rect(b.left.toInt(), b.top.toInt(), b.right.toInt(), b.bottom.toInt())
    }

    private fun Bitmap.crop(r: android.graphics.Rect): Bitmap = Bitmap.createBitmap(this, r.left, r.top, r.width(), r.height())

    private fun Bitmap.at(x: Int, y: Int) = Color(getPixel(x, y))

    /** The card's top edge, halfway across: the row the 1dp edge covers whole. */
    private fun Bitmap.edge() = at(width / 2, 1)

    /** The card's surface, in its bottom padding. */
    private fun Bitmap.surface() = at(width / 2, height - 12)

    /** Where the reading stands: the header's trailing half, clear of the name and the edge. */
    private fun readingOf(card: Bitmap) = android.graphics.Rect(card.width / 2, 48, card.width - 48, 112)

    /** The card's top, its edge and corners included, above the reading. */
    private fun topOf(card: Bitmap) = android.graphics.Rect(0, 0, card.width, 48)

    private fun diff(a: Bitmap, b: Bitmap, r: android.graphics.Rect): String {
        var n = 0
        var first = ""
        for (y in r.top until r.bottom) for (x in r.left until r.right) if (a.getPixel(x, y) != b.getPixel(x, y)) {
            if (n == 0) first = "($x,$y) ${Integer.toHexString(a.getPixel(x, y))} vs ${Integer.toHexString(b.getPixel(x, y))}"
            n++
        }
        return "$n px differ, first $first"
    }

    private fun same(a: Bitmap, b: Bitmap, r: android.graphics.Rect): Boolean {
        for (y in r.top until r.bottom) for (x in r.left until r.right) if (a.getPixel(x, y) != b.getPixel(x, y)) return false
        return true
    }

    private fun assertColor(expected: Color, actual: Color, what: String) {
        val close = abs(expected.red - actual.red) <= 2 / 255f &&
            abs(expected.green - actual.green) <= 2 / 255f &&
            abs(expected.blue - actual.blue) <= 2 / 255f
        assertTrue("$what: expected ${hex(expected)}, was ${hex(actual)}", close)
    }

    private fun hex(c: Color) = "#%02X%02X%02X".format((c.red * 255).toInt(), (c.green * 255).toInt(), (c.blue * 255).toInt())

    private class Frame(val t: Long, val card: Bitmap, val newMessage: Boolean, val ran: Map<String, Int>)

    /** [count] frames from [change], each drawn, with what ran for it. */
    private fun frames(card: android.graphics.Rect, newMessage: String, count: Int, change: () -> Unit): List<Frame> {
        rule.mainClock.autoAdvance = false
        runs.clear()
        Composer.setTracer(tracer)
        change()
        val frames = List(count) {
            rule.mainClock.advanceTimeByFrame()
            val image = window().crop(card)
            val ran = HashMap(runs)
            runs.clear()
            Frame(
                t = rule.mainClock.currentTime,
                card = image,
                newMessage = rule.onAllNodes(hasText(newMessage, substring = true)).fetchSemanticsNodes().isNotEmpty(),
                ran = ran,
            )
        }
        Composer.setTracer(idle)
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        return frames
    }

    private fun turn(id: String, status: AgentStatus, message: String) {
        board = board.map { if (it.id == id) it.copy(status = status, message = message, updatedAt = it.updatedAt + 1) else it }
    }

    @Test
    fun `a phase change shows its message at once and its old reading, rolls one line, and marks the edge at 0_55`() {
        launch()
        val card = cardAt("Editing src/limit.ts")
        val before = window().crop(card)
        val frames = frames(card, "Planning the limiter", 80) {
            turn("s1", AgentStatus.PLANNING, "Planning the limiter")
            store.showForTest(board, live = true)
        }
        val after = window().crop(card)
        val reading = readingOf(before)

        val f0 = frames.indexOfFirst { it.newMessage }
        assertTrue("the message changed", f0 >= 0)
        val t0 = frames[f0].t
        // The change's frame: the new message, and everything else as it was.
        assertTrue("the old reading in its place", same(frames[f0].card, before, reading))
        assertEquals("the old edge", before.edge(), frames[f0].card.edge())
        assertTrue("the old top, corners and all: ${diff(frames[f0].card, before, topOf(before))}", same(frames[f0].card, before, topOf(before)))
        assertEquals("the old surface", before.surface(), frames[f0].card.surface())
        // No frame before it shows the new state at all.
        for (i in 0 until f0) assertTrue("frame $i is the old card", same(frames[i].card, before, reading))

        // It moves in between, and is the reading at rest from 400ms.
        val mid = frames.indexOfFirst { it.t - t0 >= 160 }
        assertTrue("moving at 160ms", !same(frames[mid].card, before, reading) && !same(frames[mid].card, after, reading))
        val landed = frames.indexOfFirst { it.t - t0 >= 400 }
        assertTrue("landed at ${frames[landed].t - t0}ms", same(frames[landed].card, after, reading))
        assertTrue("not landed before 400ms", !same(frames[landed - 1].card, after, reading))

        // The surface on the glide: the old one's share is 1 - glide(u).
        val half = frames.indexOfFirst { it.t - t0 >= 192 }
        val u = (frames[half].t - t0) / 400f
        val s0 = lookOf(DisplayStatus.CODING, false).surface
        val s1 = lookOf(DisplayStatus.PLANNING, false).surface
        assertColor(mix(s0, s1, 1f - glide(u)), frames[half].card.surface(), "the surface at ${frames[half].t - t0}ms")

        // The mark: planning's ink at 0.55 over the new edge, eased in, in its hold.
        val held = frames.indexOfFirst { it.t - t0 >= 416 }
        assertColor(mix(Theme.colorFor(DisplayStatus.PLANNING), after.edge(), 0.55f), frames[held].card.edge(), "the mark at 416ms")
        val gone = frames.indexOfFirst { it.t - t0 >= 1056 }
        assertEquals("the mark gone by 1.05s", after.edge(), frames[gone].card.edge())

        // What ran: the card once for its news, its reading again as it landed, and nothing in between.
        val between = frames.subList(f0 + 1, landed).flatMap { it.ran.entries }.filter { it.key in WATCHED }
        assertEquals("nothing ran while it rolled", emptyList<Any>(), between.map { it.key })
        assertEquals("the card ran once", 1, frames.take(f0 + 1).sumOf { it.ran["ui.SessionCard"] ?: 0 })
        assertEquals("the reading ran as it landed", 1, frames[landed].ran["ui.StatusMark"] ?: 0)
    }

    @Test
    fun `a finish marks the edge in full ink at 0_28s`() {
        launch()
        val card = cardAt("Editing src/limit.ts")
        val frames = frames(card, "Finished the limiter", 40) {
            turn("s1", AgentStatus.DONE, "Finished the limiter")
            store.showForTest(board, live = true)
        }
        val after = window().crop(card)
        val t0 = frames[frames.indexOfFirst { it.newMessage }].t
        val peak = frames.indexOfFirst { it.t - t0 >= 288 }
        // 288ms: just past the 280ms peak, falling on 0.4, 0, 0.2, 1 over 800ms.
        val m = 1f - androidx.compose.animation.core.FastOutSlowInEasing.transform((frames[peak].t - t0 - 280) / 800f)
        val e1 = after.edge()
        assertColor(mix(Theme.colorFor(DisplayStatus.DONE), e1, m), frames[peak].card.edge(), "the turn's mark")
    }

    @Test
    fun `a refresh is drawn in its first frame, with no mark`() {
        launch()
        val card = cardAt("Editing src/limit.ts")
        val before = window().crop(card)
        val frames = frames(card, "Planning the limiter", 12) {
            turn("s1", AgentStatus.PLANNING, "Planning the limiter")
            store.showForTest(board, live = false)
        }
        val after = window().crop(card)
        val f0 = frames.indexOfFirst { it.newMessage }
        assertTrue("drawn at once", same(frames[f0].card, after, android.graphics.Rect(0, 0, after.width, after.height)))
        assertTrue("and different from before", !same(after, before, readingOf(after)))
    }

    @Test
    fun `with animations off nothing rolls or eases and a phase's mark holds 0_55 for 1_6s`() {
        launch(scale = 0f)
        val card = cardAt("Editing src/limit.ts")
        val frames = frames(card, "Planning the limiter", 135) {
            turn("s1", AgentStatus.PLANNING, "Planning the limiter")
            store.showForTest(board, live = true)
        }
        val after = window().crop(card)
        val f0 = frames.indexOfFirst { it.newMessage }
        val t0 = frames[f0].t
        val marked = mix(Theme.colorFor(DisplayStatus.PLANNING), after.edge(), 0.55f)
        assertTrue("the new reading at once", same(frames[f0].card, after, readingOf(after)))
        assertEquals("the new surface at once", after.surface(), frames[f0].card.surface())
        assertColor(marked, frames[f0].card.edge(), "the mark at once")
        assertColor(marked, frames[frames.indexOfFirst { it.t - t0 >= 1584 }].card.edge(), "the mark at 1.58s")
        assertEquals("gone at 2s", after.edge(), frames[frames.indexOfFirst { it.t - t0 >= 2000 }].card.edge())
    }

    @Test
    fun `turning animations off mid-roll ends everything at once`() {
        launch()
        val card = cardAt("Editing src/limit.ts")
        val frames = frames(card, "Planning the limiter", 20) {
            turn("s1", AgentStatus.PLANNING, "Planning the limiter")
            store.showForTest(board, live = true)
            // Five frames in, the setting changes.
            repeat(5) { rule.mainClock.advanceTimeByFrame() }
            Settings.Global.putFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 0f)
            resolver.notifyChange(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), null)
            shadowOf(Looper.getMainLooper()).idle()
        }
        val after = window().crop(card)
        assertTrue(
            "at rest within two frames",
            same(frames[1].card, after, android.graphics.Rect(0, 0, after.width, after.height)),
        )
    }

    // Every pixel-identity check here compares one place on the screen at two
    // times. Two identical cards at two places can differ by one level in a
    // few anti-aliased pixels (the rasteriser is not translation-exact), so a
    // check across places would prove nothing either way.

    @Test
    fun `a card that rolled and landed is the card a fresh board draws, pixel for pixel`() {
        launch()
        val card = cardAt("Editing src/limit.ts")
        turn("s1", AgentStatus.PLANNING, "Planning the limiter")
        store.showForTest(board, live = true)
        rule.waitForIdle()
        val landed = window().crop(card)
        // The board taken away and drawn again: new cards, nothing carried over.
        store.showForTest(emptyList(), live = false)
        rule.waitForIdle()
        store.showForTest(board, live = false)
        rule.waitForIdle()
        assertEquals("the same place", card, cardAt("Planning the limiter"))
        val fresh = window().crop(card)
        val all = android.graphics.Rect(0, 0, fresh.width, fresh.height)
        assertTrue("identical: ${diff(landed, fresh, all)}", same(landed, fresh, all))
    }

    @Test
    fun `at rest the card's own node draws exactly what background and border drew, at 3x`() = assertNodeDrawsStock()

    @Test
    @Config(qualifiers = "w411dp-h914dp-420dpi")
    fun `at rest the card's own node draws exactly what background and border drew, at 2_625x`() = assertNodeDrawsStock()

    @Test
    @Config(qualifiers = "w411dp-h914dp-xhdpi")
    fun `at rest the card's own node draws exactly what background and border drew, at 2x`() = assertNodeDrawsStock()

    /** Every state, stale or not, drawn by the card's node and by background and border: the same pixels. */
    private fun assertNodeDrawsStock() {
        launch()
        val shape = androidx.compose.foundation.shape.RoundedCornerShape(16.dp)
        val cases = DisplayStatus.entries.flatMap { s -> listOf(s to false, s to true) }
        val ours = androidx.compose.runtime.mutableStateOf(false)
        scenario.onActivity { activity ->
            activity.setContent {
                androidx.compose.foundation.layout.Column(
                    androidx.compose.ui.Modifier.background(Theme.background).padding(8.dp),
                ) {
                    for ((s, stale) in cases) {
                        val colours = if (ours.value) {
                            androidx.compose.ui.Modifier.cardColoursForTest(Theme.cardSurface(s, stale), Theme.cardEdge(s, stale))
                        } else {
                            androidx.compose.ui.Modifier.background(Theme.cardSurface(s, stale)).border(1.dp, Theme.cardEdge(s, stale), shape)
                        }
                        androidx.compose.foundation.layout.Box(
                            androidx.compose.ui.Modifier.padding(bottom = 4.dp).size(150.dp, 44.dp).clip(shape).then(colours),
                        )
                    }
                }
            }
        }
        rule.waitForIdle()
        val stock = window()
        ours.value = true
        rule.waitForIdle()
        val mine = window()
        val all = android.graphics.Rect(0, 0, stock.width, stock.height)
        assertTrue("identical: ${diff(stock, mine, all)}", same(stock, mine, all))
    }

    @Test
    fun `the board takes frames only while something moves`() {
        launch()
        val motions = com.kardanov.agstatus.ui.BoardMotions.latestForTest!!.get()!!
        rule.mainClock.autoAdvance = false
        val atRest = motions.ticks
        repeat(120) { rule.mainClock.advanceTimeByFrame() }
        assertEquals("none at rest", atRest, motions.ticks)
        turn("s1", AgentStatus.PLANNING, "Planning the limiter")
        store.showForTest(board, live = true)
        repeat(180) { rule.mainClock.advanceTimeByFrame() }
        val taken = motions.ticks - atRest
        println("MEASURE a phase change took $taken frames")
        assertTrue("a phase change: its roll, then its mark to 1.05s: $taken frames", taken in 64..70)
        val landed = motions.ticks
        repeat(120) { rule.mainClock.advanceTimeByFrame() }
        assertEquals("none once it is at rest", landed, motions.ticks)
        rule.mainClock.autoAdvance = true
    }

    @Test
    fun `with animations off a held mark takes frames only for its fall`() {
        launch(scale = 0f)
        val motions = com.kardanov.agstatus.ui.BoardMotions.latestForTest!!.get()!!
        rule.mainClock.autoAdvance = false
        val atRest = motions.ticks
        turn("s1", AgentStatus.PLANNING, "Planning the limiter")
        store.showForTest(board, live = true)
        repeat(180) { rule.mainClock.advanceTimeByFrame() }
        val taken = motions.ticks - atRest
        println("MEASURE a held phase mark took $taken frames")
        assertTrue("the change, then the 0.4s fall: $taken frames", taken in 24..30)
        rule.mainClock.autoAdvance = true
    }

    @Test
    fun `a card the list drops mid-roll is made again where it was, and never replays`() {
        board = (1..40).map { session("s$it", AgentStatus.CODING, "Editing #$it.") }
        launch()
        val card = cardAt("Editing #1.")
        val list = rule.onNode(hasScrollToIndexAction())
        rule.mainClock.autoAdvance = false
        turn("s1", AgentStatus.PLANNING, "Planning #1.")
        store.showForTest(board, live = true)
        repeat(3) { rule.mainClock.advanceTimeByFrame() }
        list.performScrollToIndex(38)
        repeat(4) { rule.mainClock.advanceTimeByFrame() }
        assertTrue("the list let the card go", rule.onAllNodes(hasText("Planning #1.", substring = true)).fetchSemanticsNodes().isEmpty())
        runs.clear()
        Composer.setTracer(tracer)
        list.performScrollToIndex(0)
        rule.mainClock.advanceTimeByFrame()
        Composer.setTracer(idle)
        assertEquals("the same place", card, cardAt("Planning #1."))
        assertEquals("made again with its strip", 1, runs["ui.ReadingWindow"] ?: 0)
        val back = window().crop(card)
        // Let it land and its mark go, then away and back once more.
        repeat(80) { rule.mainClock.advanceTimeByFrame() }
        val after = window().crop(card)
        assertTrue("mid-roll when it came back", !same(back, after, readingOf(after)))
        list.performScrollToIndex(38)
        repeat(4) { rule.mainClock.advanceTimeByFrame() }
        runs.clear()
        Composer.setTracer(tracer)
        list.performScrollToIndex(0)
        rule.mainClock.advanceTimeByFrame()
        Composer.setTracer(idle)
        assertEquals("at rest: no strip", 0, runs["ui.ReadingWindow"] ?: 0)
        val again = window().crop(card)
        val all = android.graphics.Rect(0, 0, after.width, after.height)
        assertTrue("never replays: ${diff(again, after, all)}", same(again, after, all))
        rule.mainClock.autoAdvance = true
    }

    @Test
    @Config(qualifiers = "w240dp-h800dp-xxhdpi")
    fun `at 240dp and 200 percent text a rolling card keeps its height and says its new state from the change`() {
        org.robolectric.RuntimeEnvironment.setFontScale(2f)
        board = listOf(session("s1", AgentStatus.PLANNING, "Editing src/limit.ts"), session("s2", AgentStatus.DONE, "Finished"))
        launch()
        val rest = heightOf("Editing src/limit.ts")
        val restSaid = said("Editing src/limit.ts")
        rule.mainClock.autoAdvance = false
        turn("s1", AgentStatus.DONE, "Editing src/limit.ts")
        store.showForTest(board, live = true)
        val heights = HashSet<Int>()
        val heard = ArrayList<List<String>>()
        repeat(30) {
            rule.mainClock.advanceTimeByFrame()
            heights += heightOf("Editing src/limit.ts")
            heard += said("Editing src/limit.ts")
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val landedSaid = said("Editing src/limit.ts")
        println("MEASURE 240dp/2x heights=$heights rest=$rest landed=${heightOf("Editing src/limit.ts")} before=$restSaid after=$landedSaid")
        assertEquals("one height throughout", setOf(rest), heights)
        assertEquals("and after", rest, heightOf("Editing src/limit.ts"))
        assertTrue("it said planning before", restSaid.any { "Planning" in it })
        assertTrue("it says done from the change on", heard.drop(1).all { it == landedSaid })
    }

    /** A card arriving by [live] or not: its crop two frames in, and at rest, at one place. */
    private fun arrival(message: String, live: Boolean): Pair<Bitmap, Bitmap> {
        rule.mainClock.autoAdvance = false
        board = board + session("n${board.size}", AgentStatus.CODING, message)
        store.showForTest(board, live = live)
        repeat(2) { rule.mainClock.advanceTimeByFrame() }
        val early = window()
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val place = cardAt(message)
        return early.crop(place) to window().crop(place)
    }

    @Test
    fun `a card news brings fades in, and one a refresh brings is placed at once`() {
        launch()
        val (fading, faded) = arrival("Arrived by news", live = true)
        val all = android.graphics.Rect(0, 0, faded.width, faded.height)
        assertTrue("fading in two frames after", !same(fading, faded, all))
        val (placed, rest) = arrival("Arrived by refresh", live = false)
        val all2 = android.graphics.Rect(0, 0, rest.width, rest.height)
        assertTrue("whole in the first frames: ${diff(placed, rest, all2)}", same(placed, rest, all2))
    }

    /** The card's whole height, in px, however much of it the list shows. */
    private fun heightOf(message: String): Int = rule.onNode(hasText(message, substring = true)).fetchSemanticsNode().size.height

    private fun said(message: String): List<String> =
        rule.onNode(hasText(message, substring = true)).fetchSemanticsNode().config
            .getOrElse(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription) { emptyList() }

    private companion object {
        const val APP = "com.kardanov.agstatus."
        val WATCHED = setOf("ui.SessionCard", "ui.StatusMark", "ui.ReadingWindow", "ui.CardHeader", "ui.BoardScreen")
    }
}
