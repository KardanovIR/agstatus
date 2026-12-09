package com.kardanov.agstatus

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.kardanov.agstatus.BoardPixels.crop
import com.kardanov.agstatus.BoardPixels.diff
import com.kardanov.agstatus.BoardPixels.edge
import com.kardanov.agstatus.BoardPixels.hex
import com.kardanov.agstatus.BoardPixels.near
import com.kardanov.agstatus.BoardPixels.reading
import com.kardanov.agstatus.BoardPixels.same
import com.kardanov.agstatus.BoardPixels.surface
import com.kardanov.agstatus.ui.BoardMotions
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
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * Changes of state on the real board, a frame at a time: two cards in one
 * frame, a block and the needs-you bar, a stale card heard from again, a
 * burst on one card, and a card that changes project.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-port-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class CardChangesTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>
    private lateinit var store: SessionStore

    private val start = System.currentTimeMillis()

    private fun card(i: Int, status: AgentStatus = AgentStatus.CODING, project: String = "acme-api") = Session(
        id = "s$i",
        name = "Card $i",
        status = status,
        message = "Msg$i: editing the limiter",
        project = project,
        homeProject = project,
        createdAt = start,
        updatedAt = start,
    )

    private var board = listOf(card(1), card(2), card(3, AgentStatus.DONE))

    @After
    fun close() {
        rule.mainClock.autoAdvance = true
        scenario.close()
    }

    private fun launch() {
        scenario = ActivityScenario.launch(
            Intent(ApplicationProvider.getApplicationContext(), MainActivity::class.java)
                .putExtra("agstatus_demo", true)
                .putExtra("agstatus_demo_freeze", true),
        )
        scenario.onActivity { store = ViewModelProvider(it)[SessionStore::class.java] }
        store.showForTest(board)
        rule.waitForIdle()
    }

    private val motions get() = checkNotNull(BoardMotions.latestForTest?.get())

    private fun window(): Bitmap {
        lateinit var image: Bitmap
        scenario.onActivity { image = BoardPixels.window(it) }
        return image
    }

    private fun shows(text: String) = rule.onAllNodes(hasText(text, substring = true)).fetchSemanticsNodes().isNotEmpty()

    private fun rectOf(text: String): Rect = BoardPixels.rect(rule.onNode(hasText(text, substring = true)).fetchSemanticsNode().boundsInWindow)

    private fun change(id: String, status: AgentStatus, message: String, project: String? = null) {
        board = board.map {
            if (it.id != id) {
                it
            } else {
                it.copy(
                    status = status,
                    message = message,
                    project = project ?: it.project,
                    homeProject = project ?: it.homeProject,
                    updatedAt = System.currentTimeMillis(),
                )
            }
        }
    }

    private val bar = SemanticsMatcher("the needs-you bar") {
        it.config.getOrNull(SemanticsActions.OnClick)?.label == "show that session"
    }

    private fun barShows() = rule.onAllNodes(bar).fetchSemanticsNodes().isNotEmpty()

    /** One frame of a film: its time, each named place's pixels, and what else it holds. */
    private class Frame(val t: Long, val crops: Map<String, Bitmap>, val window: Bitmap, val news: Set<String>, val bar: Boolean)

    /** [count] frames from [change], each place in [places] cut from each; [news] are the texts to look for. */
    private fun film(count: Int, places: Map<String, Rect>, news: List<String>, change: () -> Unit): List<Frame> {
        rule.mainClock.autoAdvance = false
        change()
        val frames = List(count) {
            rule.mainClock.advanceTimeByFrame()
            val image = window()
            Frame(
                t = rule.mainClock.currentTime,
                crops = places.mapValues { (_, r) -> crop(image, r) },
                window = image,
                news = news.filterTo(HashSet()) { shows(it) },
                bar = barShows(),
            )
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        return frames
    }

    @Test
    fun `two cards in one frame start together, and only the one into blocked goes unmarked`() {
        launch()
        val places = mapOf("s1" to rectOf("Msg1:"), "s2" to rectOf("Msg2:"))
        val before = places.mapValues { (_, r) -> crop(window(), r) }
        val frames = film(80, places, listOf("Msg1: planning", "Msg2: approve")) {
            change("s1", AgentStatus.PLANNING, "Msg1: planning the limiter")
            change("s2", AgentStatus.BLOCKED, "Msg2: approve the push")
            store.showForTest(board, live = true)
        }
        val after = places.mapValues { (_, r) -> crop(window(), r) }
        val f0 = frames.indexOfFirst { it.news.size == 2 }
        assertTrue("both changed in one frame", f0 >= 0 && frames.take(f0).none { it.news.isNotEmpty() })
        val t0 = frames[f0].t
        for (id in places.keys) {
            val r = reading(after.getValue(id))
            assertTrue("$id: its old reading in the change's frame", same(frames[f0].crops.getValue(id), before.getValue(id), r))
            val mid = frames.first { it.t - t0 >= 160 }
            assertTrue("$id: rolling at 160ms", !same(mid.crops.getValue(id), before.getValue(id), r) && !same(mid.crops.getValue(id), after.getValue(id), r))
            val landed = frames.indexOfFirst { it.t - t0 >= 400 }
            assertTrue("$id: landed at 400ms", same(frames[landed].crops.getValue(id), after.getValue(id), r))
            assertTrue("$id: not before", !same(frames[landed - 1].crops.getValue(id), after.getValue(id), r))
        }
        val held = frames.first { it.t - t0 >= 416 }
        val planning = mix(Theme.colorFor(DisplayStatus.PLANNING), edge(after.getValue("s1")), 0.55f)
        assertTrue(
            "the phase is marked at 416ms: ${hex(edge(held.crops.getValue("s1")))} for ${hex(planning)}",
            near(planning, edge(held.crops.getValue("s1"))),
        )
        val blocked = edge(after.getValue("s2"))
        val marked = frames.filter { it.t - t0 >= 400 }.count { edge(it.crops.getValue("s2")) != blocked }
        assertEquals("the block: its own edge from 400ms on, never a mark", 0, marked)
    }

    @Test
    fun `into blocked the bar arrives in the change's frame, and a snapshot places it`() {
        launch()
        val place = mapOf("s1" to rectOf("Msg1:"))
        val live = film(30, place, listOf("Msg1: approve")) {
            change("s1", AgentStatus.BLOCKED, "Msg1: approve the push")
            store.showForTest(board, live = true)
        }
        val f0 = live.indexOfFirst { it.news.isNotEmpty() }
        assertTrue("the change showed", f0 >= 0)
        assertTrue("the bar arrives in the change's frame", live[f0].bar && live.take(f0).none { it.bar })

        // Back to coding, at rest, then the block again by a snapshot.
        change("s1", AgentStatus.CODING, "Msg1: editing the limiter")
        store.showForTest(board)
        rule.waitForIdle()
        assertTrue("the bar left", !barShows())
        val snapshot = film(30, place, listOf("Msg1: approve again")) {
            change("s1", AgentStatus.BLOCKED, "Msg1: approve again")
            store.showForTest(board)
        }
        val s0 = snapshot.indexOfFirst { it.news.isNotEmpty() }
        val barAt = BoardPixels.rect(rule.onNode(bar).fetchSemanticsNode().boundsInWindow)
        val rest = crop(window(), barAt)
        assertTrue("the bar comes with the snapshot's frame", snapshot[s0].bar && snapshot.take(s0).none { it.bar })
        assertTrue(
            "placed: the snapshot's frame shows it whole where it stands: ${diff(crop(snapshot[s0].window, barAt), rest)}",
            same(crop(snapshot[s0].window, barAt), rest),
        )
    }

    @Test
    fun `a stale card heard from again eases its colours, one line throughout`() {
        board = listOf(card(1).copy(updatedAt = start - 15 * 60_000L), card(2))
        launch()
        val place = rectOf("Msg1:")
        val before = crop(window(), place)
        val lines = ArrayList<Int>()
        rule.mainClock.autoAdvance = false
        board = board.map { if (it.id == "s1") it.copy(message = "Msg1: back at the limiter", updatedAt = System.currentTimeMillis()) else it }
        store.showForTest(board, live = true)
        val frames = List(40) {
            rule.mainClock.advanceTimeByFrame()
            lines += (motions["s1"]?.strip?.size ?: 0) + 1
            Triple(rule.mainClock.currentTime, crop(window(), place), shows("Msg1: back"))
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val after = crop(window(), place)
        assertEquals("one line throughout", setOf(1), lines.toSet())
        val f0 = frames.indexOfFirst { it.third }
        val t0 = frames[f0].first
        assertEquals("the stale surface in the change's frame", surface(before), surface(frames[f0].second))
        val half = frames.first { it.first - t0 >= 192 }
        val u = (half.first - t0) / 400f
        val expected = mix(lookOf(DisplayStatus.CODING, true).surface, lookOf(DisplayStatus.CODING, false).surface, 1f - glide(u))
        assertTrue(
            "the surface on the glide at ${half.first - t0}ms: ${hex(surface(half.second))} for ${hex(expected)}",
            near(expected, surface(half.second)),
        )
        val landed = frames.first { it.first - t0 >= 400 }
        assertEquals("the live surface from 400ms", surface(after), surface(landed.second))
    }

    @Test
    fun `a burst of ten changes 200ms apart never shows more than four lines, and rests 400ms after its last roll`() {
        board = listOf(card(1), card(2))
        launch()
        val cycle = listOf(AgentStatus.TESTING, AgentStatus.PLANNING, AgentStatus.CODING)
        rule.mainClock.autoAdvance = false
        val t0 = rule.mainClock.currentTime
        var sent = 0
        var lastRoll = 0L
        val lines = ArrayList<Pair<Long, Int>>()
        val ticks = ArrayList<Pair<Long, Int>>()
        repeat(200) {
            val t = rule.mainClock.currentTime
            if (sent < 10 && t - t0 >= 200L * sent) {
                change("s1", cycle[sent % 3], "Msg1: change ${sent + 1}")
                store.showForTest(board, live = true)
                sent++
            }
            rule.mainClock.advanceTimeByFrame()
            val card = motions["s1"]!!
            card.motion.rolls.lastOrNull()?.let { lastRoll = maxOf(lastRoll, it) }
            lines += rule.mainClock.currentTime to card.strip.size + 1
            ticks += rule.mainClock.currentTime to motions.ticks
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val most = lines.maxOf { it.second }
        val restAt = lastRoll + 400
        val stillMoving = lines.filter { it.first >= restAt + 16 && it.second > 1 }
        val ticking = ticks.zipWithNext().count { (a, b) -> a.first >= restAt + 16 && b.second != a.second }
        println("MEASURE a burst of ten: at most $most lines; last roll at ${lastRoll - t0}ms after the first change's post")
        assertTrue("at most four lines: $most", most <= 4)
        assertEquals("no strip from 400ms after the last roll", emptyList<Pair<Long, Int>>(), stillMoving)
        assertEquals("no frame for the board from then", 0, ticking)
        assertTrue("it said the last change", shows("Msg1: change 10"))
    }

    @Test
    fun `a card that changes project is drawn in its new section, and its reading still rolls`() {
        board = listOf(card(1), card(2), card(3, project = "web"))
        launch()
        rule.mainClock.autoAdvance = false
        change("s1", AgentStatus.TESTING, "Msg1: testing in web", project = "web")
        store.showForTest(board, live = true)
        val strips = ArrayList<Pair<Boolean, Int>>()
        repeat(40) {
            rule.mainClock.advanceTimeByFrame()
            strips += shows("Msg1: testing") to (motions["s1"]?.strip?.size ?: 0)
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val f0 = strips.indexOfFirst { it.first }
        val rolled = strips.drop(f0).takeWhile { it.second == 1 }.size
        println("MEASURE a project change: the strip stood for $rolled frames from the change's")
        assertTrue("its reading rolled from the change's frame: $rolled frames", rolled in 24..26)
        assertEquals("and landed", 0, strips.last().second)
        fun labelTop(name: String) = rule.onNode(
            SemanticsMatcher("the $name label") {
                it.config.getOrNull(SemanticsProperties.ContentDescription)?.firstOrNull()?.startsWith("$name, ") == true
            },
        ).fetchSemanticsNode().boundsInWindow.top
        val web = labelTop("web")
        val acme = labelTop("acme-api")
        val top = rectOf("Msg1: testing").top
        assertTrue("in its new section: card at $top, web at $web, acme-api at $acme", top > web && (acme < web || top < acme))
    }
}
