package com.kardanov.agstatus

import android.content.Intent
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ApplicationProvider
import com.kardanov.agstatus.ui.BoardMotions
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadow.api.Shadow
import org.robolectric.shadows.ShadowViewRootImpl
import org.robolectric.util.ReflectionHelpers

/**
 * The list's springs run only in the layout pass of a frame that is news
 * (BoardMotions.springs): a card news brings slides the cards below it, and
 * a turn of the phone or a change of width or density, which the activity
 * takes in place, lays the list out again and places every card, whatever
 * the last frame was. A Focus status line, or a machine's offline line, that
 * comes or goes on the stream is news the reader sees arrive, and slides the
 * cards below it as it always has. A roll in flight lands by its own times
 * through a change of width. The real activity, five cards, the board's clock
 * stepped a frame at a time.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-port-xxhdpi")
class ListSpringsTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private var controller: ActivityController<MainActivity>? = null
    private lateinit var store: SessionStore

    @After
    fun close() {
        rule.mainClock.autoAdvance = true
        controller?.close()
    }

    private val start = System.currentTimeMillis()

    private fun card(i: Int) = Session(
        id = "s$i",
        name = "Card $i",
        status = AgentStatus.CODING,
        message = "Msg$i: editing the rate limiter and its tests so the webhook stops failing",
        project = "acme-api",
        homeProject = "acme-api",
        createdAt = start,
        updatedAt = start,
    )

    private var board = (1..5).map { card(it) }

    private fun launch() {
        controller = Robolectric.buildActivity(
            MainActivity::class.java,
            Intent(ApplicationProvider.getApplicationContext(), MainActivity::class.java)
                .putExtra("agstatus_demo", true)
                .putExtra("agstatus_demo_freeze", true),
        ).setup()
        store = ViewModelProvider(checkNotNull(controller).get())[SessionStore::class.java]
        store.showForTest(board)
        rule.waitForIdle()
    }

    /** Each card's top and size in the root, in px, by its message; "-" for one not shown. */
    private fun tops(): List<String> = (1..5).map { i ->
        val nodes = rule.onAllNodes(hasText("Msg$i:", substring = true)).fetchSemanticsNodes()
        if (nodes.isEmpty()) "-" else nodes.first().boundsInRoot.let { "${it.top.toInt()}/${it.width.toInt()}x${it.height.toInt()}" }
    }

    private fun heightOf(i: Int): Int = rule.onNode(hasText("Msg$i:", substring = true)).fetchSemanticsNode().size.height

    /** A change of width or density the activity takes in place (configChanges), as a turn, a resized window or a new display size brings it. */
    private fun resize(qualifiers: String) {
        val activity = checkNotNull(controller)
        RuntimeEnvironment.setQualifiers(qualifiers)
        activity.configurationChange()
        val root = ReflectionHelpers.callInstanceMethod<Any>(activity.get().window.decorView, "getViewRootImpl")
        Shadow.extract<ShadowViewRootImpl>(root).callDispatchResized()
    }

    /** How many of [count] frames after [change] show any card off its final place or size. */
    private fun framesOffFinal(count: Int = 40, change: () -> Unit): Int {
        rule.mainClock.autoAdvance = false
        change()
        val frames = List(count) {
            rule.mainClock.advanceTimeByFrame()
            tops()
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        val final = tops()
        return frames.count { it != final }
    }

    /** News: card 5 heard from again, nothing on the board moved. The board's last frame is then live. */
    private fun news() {
        board = board.map { if (it.id == "s5") it.copy(updatedAt = it.updatedAt + 1) else it }
        store.showForTest(board, live = true)
        rule.waitForIdle()
    }

    @Test
    fun `news that adds a card above slides the cards below`() {
        launch()
        val off = framesOffFinal {
            board = listOf(card(0).copy(id = "s0", message = "New card at the top")) + board
            store.showForTest(board, live = true)
        }
        println("MEASURE news adding a card above: $off of 40 frames off the final layout")
        assertTrue("the cards below slid for $off of 40 frames", off >= 10)
    }

    @Test
    fun `a change of width after news places every card at once`() {
        launch()
        news()
        val off = framesOffFinal { resize("w240dp-h800dp-port-xxhdpi") }
        println("MEASURE 411 to 240dp after news: $off of 40 frames off the final layout")
        assertTrue("$off of 40 frames off the final layout", off <= 1)
    }

    @Test
    fun `a change of width after a drawn frame places every card at once`() {
        launch()
        board = board.map { if (it.id == "s5") it.copy(updatedAt = it.updatedAt + 1) else it }
        store.showForTest(board, live = false)
        rule.waitForIdle()
        val off = framesOffFinal { resize("w240dp-h800dp-port-xxhdpi") }
        println("MEASURE 411 to 240dp after a drawn frame: $off of 40 frames off the final layout")
        assertTrue("$off of 40 frames off the final layout", off <= 1)
    }

    /**
     * A new display size: a phone's 1080 × 2400 px from 420 to 480 dpi. The
     * cards are laid out again at the new density and placed. They are off
     * their final layout in two frames only: the change's first, before the
     * new density is composed, and the next, where a pass that is not news
     * draws them where they stood (a width change shows only that one). On a
     * phone the navigation bar is resized too, and the system animates its
     * inset (0.3 s on Android 16); the list's bottom edge follows it, as it
     * always has, and no card moves.
     */
    @Test
    @Config(qualifiers = "w411dp-h914dp-port-420dpi")
    fun `a change of density after news places every card at once`() {
        launch()
        news()
        val off = framesOffFinal { resize("w360dp-h800dp-port-480dpi") }
        println("MEASURE 420 to 480dpi after news: $off of 40 frames off the final layout")
        assertTrue("$off of 40 frames off the final layout", off <= 2)
    }

    /**
     * A Focus press on the top card, which shows "Sending…" under its button:
     * the card grows a line, and the cards below it move.
     */
    private fun pressFocus() {
        val host = DemoData.initialSessions().first { it.id == "demo-data-pipeline" }.host
        board = board.map { if (it.id == "s1") it.copy(host = host) else it }
        store.showForTest(board)
        rule.waitForIdle()
    }

    @Test
    fun `a Focus status line slides the cards below it, as it always has`() {
        launch()
        pressFocus()
        val off = framesOffFinal { store.sendCommand("s1", CommandType.FOCUS) }
        println("MEASURE a Focus press: $off of 40 frames off the final layout")
        assertTrue("the cards below slid for $off of 40 frames", off >= 10)
    }

    @Test
    fun `a Focus status line that comes while the board is not in front is placed`() {
        launch()
        pressFocus()
        store.boardResumed = false
        val off = framesOffFinal { store.sendCommand("s1", CommandType.FOCUS) }
        println("MEASURE a Focus press, board not in front: $off of 40 frames off the final layout")
        assertTrue("$off of 40 frames off the final layout", off <= 1)
    }

    /** The top card's machine, online, with the cards below it in view. */
    private fun onlineMachine(): MachinePresence {
        launch()
        pressFocus()
        val machine = board.first { it.id == "s1" }.host!!.machine
        val online = MachinePresence(id = machine.id, name = machine.name, online = true, since = start)
        store.presenceForTest(SseEvent.Machines(listOf(online)))
        rule.waitForIdle()
        return online
    }

    @Test
    fun `a machine that goes away on the stream slides the cards below its offline line`() {
        val online = onlineMachine()
        val gone = online.copy(online = false, since = null, lastSeen = start)
        val off = framesOffFinal { store.presenceForTest(SseEvent.Machine(gone)) }
        println("MEASURE a machine going offline: $off of 40 frames off the final layout")
        assertTrue("the cards below slid for $off of 40 frames", off >= 10)
    }

    @Test
    fun `presence sent whole after a snapshot is placed`() {
        val online = onlineMachine()
        val gone = online.copy(online = false, since = null, lastSeen = start)
        val off = framesOffFinal { store.presenceForTest(SseEvent.Machines(listOf(gone))) }
        println("MEASURE presence sent whole: $off of 40 frames off the final layout")
        assertTrue("$off of 40 frames off the final layout", off <= 1)
    }

    @Test
    fun `a change of width mid-roll lets the roll land by its own times, at one height in each form`() {
        launch()
        val motions = checkNotNull(BoardMotions.latestForTest?.get())
        val reading = checkNotNull(motions["s1"])
        rule.mainClock.autoAdvance = false
        board = board.map { if (it.id == "s1") it.copy(status = AgentStatus.TESTING, updatedAt = it.updatedAt + 1) else it }
        store.showForTest(board, live = true)
        var t0 = -1L
        repeat(5) {
            rule.mainClock.advanceTimeByFrame()
            if (t0 < 0 && reading.strip.isNotEmpty()) t0 = rule.mainClock.currentTime
        }
        assertTrue("the roll set off", t0 >= 0)
        val wide = HashSet<Int>()
        repeat(3) {
            wide += heightOf(1)
            rule.mainClock.advanceTimeByFrame()
        }
        resize("w240dp-h800dp-port-xxhdpi")
        val narrow = HashSet<Int>()
        var landedAt = -1L
        repeat(40) { frame ->
            rule.mainClock.advanceTimeByFrame()
            // From the second frame on: the first may still be laid out at the old width.
            if (frame > 0) narrow += heightOf(1)
            if (landedAt < 0 && reading.strip.isEmpty()) landedAt = rule.mainClock.currentTime - t0
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        println("MEASURE width change mid-roll: heights $wide at 411dp, $narrow at 240dp, landed at +${landedAt}ms")
        assertEquals("one height at 411dp", 1, wide.size)
        assertEquals("one height at 240dp, and the card at rest has it", setOf(heightOf(1)), narrow)
        assertTrue("landed by its own times: ${landedAt}ms after it set off", landedAt in 400L..416L)
    }
}
