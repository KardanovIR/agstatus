package com.kardanov.agstatus

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.performScrollToKey
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import com.kardanov.agstatus.ui.BoardMotions
import com.kardanov.agstatus.ui.CardMotionState
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * A change on a card the reader cannot see (G1): drawn, as the iPhone's list
 * draws it, so the card is at rest in its new state when it is scrolled into
 * view, and nothing plays for news nobody watched arrive. "Out of view" is
 * outside the list's last layout (its visible items), which a card composed
 * only ahead of a scroll is too. Robolectric composes nothing ahead of a
 * scroll, so the card just past the bottom edge stands in for that one here.
 * The real app on a phone, forty cards long.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class OffScreenChangeTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>
    private lateinit var store: SessionStore

    private val start = System.currentTimeMillis()

    private var board = (1..40).map { i ->
        Session(
            id = "s$i",
            name = "Fix login",
            status = AgentStatus.CODING,
            message = "Editing #$i.",
            project = "acme-api",
            homeProject = "acme-api",
            createdAt = start,
            updatedAt = start,
        )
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

    @After
    fun close() {
        rule.mainClock.autoAdvance = true
        scenario.close()
    }

    private val motions: BoardMotions get() = checkNotNull(BoardMotions.latestForTest?.get())

    private fun card(id: String): CardMotionState = checkNotNull(motions[id]) { "no motion for $id" }

    private val list get() = rule.onNode(hasScrollToIndexAction())

    /** Card [i] turns to planning, in a frame that is news: what the stream sends. */
    private fun turn(i: Int) {
        board = board.map {
            if (it.id == "s$i") it.copy(status = AgentStatus.PLANNING, message = "Planning #$i.", updatedAt = it.updatedAt + 1) else it
        }
        store.showForTest(board, live = true)
    }

    private fun frames(millis: Long) = repeat(((millis + 15) / 16).toInt()) { rule.mainClock.advanceTimeByFrame() }

    /** Frames until the board shows card [i]'s change, which is a frame or two after the store has it. */
    private fun applied(i: Int) {
        repeat(5) {
            if (motions.shown.sessions.first { it.id == "s$i" }.status == AgentStatus.PLANNING) return
            rule.mainClock.advanceTimeByFrame()
        }
        error("card $i's change was never applied")
    }

    private fun composed(i: Int) = rule.onAllNodes(hasText("Editing #$i.", substring = true)).fetchSemanticsNodes().isNotEmpty()

    private fun displayed(i: Int) = composed(i) && rule.onAllNodes(hasText("Editing #$i.", substring = true))[0].isDisplayed()

    private fun window(): Bitmap {
        lateinit var image: Bitmap
        scenario.onActivity { activity ->
            val view = activity.window.decorView
            image = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(image))
        }
        return image
    }

    private fun cardAt(message: String): Rect {
        val b = rule.onNode(hasText(message, substring = true)).fetchSemanticsNode().boundsInWindow
        return Rect(b.left.toInt(), b.top.toInt(), b.right.toInt(), b.bottom.toInt())
    }

    private fun Bitmap.crop(r: Rect): Bitmap = Bitmap.createBitmap(this, r.left, r.top, r.width(), r.height())

    private fun diff(a: Bitmap, b: Bitmap): Int {
        var n = 0
        for (y in 0 until a.height) for (x in 0 until a.width) if (a.getPixel(x, y) != b.getPixel(x, y)) n++
        return n
    }

    /**
     * Card [i] scrolled into view [after] ms after its change, drawn then and
     * again two seconds later, at the same place: the same pixels if it came
     * into view at rest. The list is let go of the clock to settle the scroll,
     * and the board's clock stepped by frames either side.
     */
    private fun scrolledIntoView(i: Int, after: Long): Pair<Bitmap, Bitmap> {
        frames(after)
        list.performScrollToKey("s$i")
        rule.mainClock.advanceTimeByFrame()
        val place = cardAt("Planning #$i.")
        val seen = window().crop(place)
        frames(2_000)
        return seen to window().crop(place)
    }

    @Test
    fun `a card changed outside the list's last layout is drawn, and is at rest when scrolled into view`() {
        launch()
        assertTrue("card 30 is off screen", rule.onAllNodes(hasText("Editing #30.", substring = true)).fetchSemanticsNodes().isEmpty())
        rule.mainClock.autoAdvance = false
        turn(30)
        applied(30)
        assertTrue("no strip", card("s30").strip.isEmpty())
        assertFalse("nothing moves on it", card("s30").motion.moving)

        val (seen, rest) = scrolledIntoView(30, after = 300)
        assertTrue("at rest when it came into view: ${diff(seen, rest)} px differ", diff(seen, rest) == 0)
    }

    @Test
    fun `the card just past the bottom edge is drawn too`() {
        launch()
        // A drag up, so the edge falls between two cards mid-board.
        list.performTouchInput { swipeUp(startY = bottom - 400f, endY = bottom - 700f) }
        rule.waitForIdle()
        val next = (1..40).last { displayed(it) } + 1
        assertFalse("card $next is past the edge", displayed(next))
        rule.mainClock.autoAdvance = false
        turn(next)
        applied(next)
        assertTrue("card $next: no strip", card("s$next").strip.isEmpty())
        assertFalse("card $next: nothing moves on it", card("s$next").motion.moving)

        val (seen, rest) = scrolledIntoView(next, after = 300)
        assertTrue("at rest when it came into view: ${diff(seen, rest)} px differ", diff(seen, rest) == 0)
    }

    @Test
    fun `the same change on a card in view rolls`() {
        launch()
        rule.mainClock.autoAdvance = false
        turn(1)
        applied(1)
        assertTrue("a strip", card("s1").strip.isNotEmpty())
        assertTrue("a mark planned", card("s1").motion.mark != null)
    }
}
