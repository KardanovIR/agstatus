package com.kardanov.agstatus

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performClick
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.kardanov.agstatus.BoardPixels.crop
import com.kardanov.agstatus.BoardPixels.diff
import com.kardanov.agstatus.BoardPixels.reading
import com.kardanov.agstatus.BoardPixels.same
import com.kardanov.agstatus.ui.BoardMotions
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
 * Changes the reader did not see arrive: the app stopped, or the session
 * screen over the board. Back on the board, every card that changed is drawn
 * as it now stands in the first frame that shows it, the same pixels a fresh
 * board draws there, saying its new state, and nothing moves after it. The
 * next change seen arriving rolls.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-port-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class AwayAndBackTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>
    private lateinit var store: SessionStore

    private val start = System.currentTimeMillis()

    private fun card(i: Int, status: AgentStatus = AgentStatus.CODING, message: String = "Msg$i: editing the limiter") = Session(
        id = "s$i",
        name = "Card $i",
        status = status,
        message = message,
        project = "acme-api",
        homeProject = "acme-api",
        createdAt = start,
        updatedAt = start,
    )

    private val board = (1..4).map { card(it) }

    /** Three of the four cards, each in a new state with a new message. */
    private val changed = listOf(
        card(1, AgentStatus.PLANNING, "Msg1: planning the limiter"),
        card(2, AgentStatus.DONE, "Msg2: finished the limiter"),
        card(3, AgentStatus.TESTING, "Msg3: testing the limiter"),
        card(4),
    ).map { if (it.id == "s4") it else it.copy(updatedAt = start + 1) }

    private val news = listOf("Msg1: planning", "Msg2: finished", "Msg3: testing")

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

    private fun window(): Bitmap {
        lateinit var image: Bitmap
        scenario.onActivity { image = BoardPixels.window(it) }
        return image
    }

    private fun shows(text: String) = rule.onAllNodes(hasText(text, substring = true)).fetchSemanticsNodes().isNotEmpty()

    private fun rectOf(text: String): Rect = BoardPixels.rect(rule.onNode(hasText(text, substring = true)).fetchSemanticsNode().boundsInWindow)

    private fun said(text: String): List<String> =
        rule.onNode(hasText(text, substring = true)).fetchSemanticsNode().config
            .getOrElse(SemanticsProperties.ContentDescription) { emptyList() }

    /** The three changed cards as one frame shows them: where, their pixels, and what each says. */
    private class Seen(val rects: List<Rect>, val crops: List<Bitmap>, val said: List<List<String>>)

    private fun seen(): Seen {
        val rects = news.map { rectOf(it) }
        val image = window()
        return Seen(rects, rects.map { crop(image, it) }, news.map { said(it) })
    }

    /**
     * Frames from [back] until the changed cards show their new messages: that
     * frame, compared with the same cards on a fresh board, and no frame for
     * the board's motion from two frames after it.
     */
    private fun assertDrawnOnReturn(back: () -> Unit) {
        rule.mainClock.autoAdvance = false
        back()
        var first: Seen? = null
        var waited = 0
        while (first == null) {
            rule.mainClock.advanceTimeByFrame()
            check(++waited < 20) { "the new messages never showed" }
            if (news.all { shows(it) }) first = seen()
        }
        repeat(2) { rule.mainClock.advanceTimeByFrame() }
        val motions = checkNotNull(BoardMotions.latestForTest?.get())
        val ticks = motions.ticks
        repeat(60) { rule.mainClock.advanceTimeByFrame() }
        assertEquals("no frame for the board's motion from two frames after", ticks, motions.ticks)
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()

        // The board taken away and drawn again: new cards, nothing carried over.
        store.showForTest(emptyList())
        rule.waitForIdle()
        store.showForTest(changed)
        rule.waitForIdle()
        val fresh = seen()
        for (i in news.indices) {
            assertEquals("${news[i]}: the same place", fresh.rects[i], first.rects[i])
            assertTrue(
                "${news[i]}: in its first frame, what a fresh board draws: ${diff(first.crops[i], fresh.crops[i])}",
                same(first.crops[i], fresh.crops[i]),
            )
            assertEquals("${news[i]}: says its new state", fresh.said[i], first.said[i])
        }
    }

    @Test
    fun `changes the stream brought while the app was stopped are drawn in its first frame back`() {
        launch()
        scenario.moveToState(Lifecycle.State.CREATED)
        store.showForTest(changed, live = true)
        assertDrawnOnReturn { scenario.moveToState(Lifecycle.State.RESUMED) }
    }

    @Test
    fun `a snapshot on the way back is drawn in its first frame`() {
        launch()
        scenario.moveToState(Lifecycle.State.CREATED)
        assertDrawnOnReturn {
            scenario.moveToState(Lifecycle.State.RESUMED)
            store.showForTest(changed)
        }
    }

    @Test
    fun `back from the session screen the board is drawn, and the next change rolls`() {
        launch()
        rule.onNode(hasText("Msg1:", substring = true)).performClick()
        rule.waitForIdle()
        assertTrue("the session screen is over the board", !shows("Msg2:"))
        store.showForTest(changed, live = true)
        rule.waitForIdle()

        scenario.onActivity { it.onBackPressedDispatcher.onBackPressed() }
        rule.waitForIdle()
        val motions = checkNotNull(BoardMotions.latestForTest?.get())
        assertTrue("back on the board", news.all { shows(it) })
        assertTrue("nothing rolls", news.indices.all { motions["s${it + 1}"]?.strip.isNullOrEmpty() })
        val drawn = seen()
        store.showForTest(emptyList())
        rule.waitForIdle()
        store.showForTest(changed)
        rule.waitForIdle()
        val fresh = seen()
        for (i in news.indices) {
            assertTrue("${news[i]}: drawn: ${diff(drawn.crops[i], fresh.crops[i])}", same(drawn.crops[i], fresh.crops[i]))
        }

        // The next change, seen arriving: it rolls.
        val place = rectOf("Msg1:")
        val before = crop(window(), place)
        rule.mainClock.autoAdvance = false
        store.showForTest(changed.map { if (it.id == "s1") it.copy(status = AgentStatus.CODING, message = "Msg1: coding it", updatedAt = start + 2) else it }, live = true)
        val frames = ArrayList<Pair<Long, Bitmap>>()
        repeat(40) {
            rule.mainClock.advanceTimeByFrame()
            frames += rule.mainClock.currentTime to crop(window(), place)
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val after = crop(window(), place)
        val moving = frames.count { (_, image) -> !same(image, before, reading(after)) && !same(image, after, reading(after)) }
        println("MEASURE back from the session screen, the next change: $moving of 40 frames mid-roll")
        assertTrue("it rolled for $moving frames", moving >= 15)
    }
}
