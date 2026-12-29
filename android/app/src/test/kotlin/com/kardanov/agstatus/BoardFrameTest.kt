package com.kardanov.agstatus

import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Duration

/**
 * The frames the store hands the board (SessionStore.frame): numbered one
 * by one, and quiet through the last frame that was not news the reader saw
 * arrive, so the board can tell news from a snapshot however many frames
 * StateFlow folds into one. The store alone, with every frame it publishes
 * caught as it is published.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class BoardFrameTest {

    private fun session(id: String, status: AgentStatus) =
        Session(id = id, name = "Session $id", status = status, project = "acme-api", homeProject = "acme-api")

    private val a = session("a", AgentStatus.CODING)
    private val b = session("b", AgentStatus.TESTING)
    private val c = session("c", AgentStatus.DONE)

    private val listening = ArrayList<Job>()

    @After
    fun close() {
        listening.forEach { it.cancel() }
        // A board a case adopts is saved in BoardStorage, whose preferences
        // live in a static for as long as the sandbox does: every class after
        // this one would start paired (BarBeatScreenTest forgets its own too).
        BoardStorage.clear(ApplicationProvider.getApplicationContext())
    }

    /** A store whose board is in front of the reader, as the board's screen keeps it. */
    private fun store() = SessionStore(ApplicationProvider.getApplicationContext()).apply { boardResumed = true }

    /** Every frame [store] publishes from now on, caught on the main thread as it is set. */
    private fun framesOf(store: SessionStore): List<BoardFrame> {
        val frames = ArrayList<BoardFrame>()
        listening += CoroutineScope(Dispatchers.Main.immediate).launch { store.frame.collect { frames += it } }
        return frames
    }

    /** A board adopted with nothing listening at its address, so a delete or a fetch fails at once. */
    private fun SessionStore.onAnUnreachableBoard(sessions: List<Session>) {
        adopt(Board(baseUrl = "http://127.0.0.1:9", token = "ags_" + "a".repeat(32)))
        disconnect()
        showForTest(sessions)
    }

    /** The board gone, as the server's 404 leaves it: the stream stopped, the cards still shown. */
    private fun SessionStore.goneForTest() {
        val field = SessionStore::class.java.getDeclaredField("_connection").apply { isAccessible = true }
        @Suppress("UNCHECKED_CAST")
        (field.get(this) as MutableStateFlow<SessionStore.Connection>).value = SessionStore.Connection.BOARD_GONE
    }

    private val BoardFrame.drawn: Boolean get() = quietThrough == serial

    @Test
    fun `each frame is numbered one past the frame before it`() {
        val store = store()
        assertEquals(0L, store.frame.value.serial)
        store.showForTest(listOf(a, b))
        assertEquals(1L, store.frame.value.serial)
        store.showForTest(listOf(a.copy(status = AgentStatus.PLANNING), b), live = true)
        assertEquals(2L, store.frame.value.serial)
        store.showForTest(listOf(b), live = true)
        assertEquals(3L, store.frame.value.serial)
        assertEquals(listOf(b), store.frame.value.sessions)
    }

    @Test
    fun `a write equal to the last frame publishes nothing, and the next live frame is news`() {
        val store = store()
        store.showForTest(listOf(a, b))
        val shown = store.frame.value

        // A pull to refresh that finds the board as it was.
        store.showForTest(listOf(a.copy(), b.copy()))
        assertSame(shown, store.frame.value)

        store.showForTest(listOf(a.copy(status = AgentStatus.TESTING), b), live = true)
        assertEquals(shown.serial + 1, store.frame.value.serial)
        assertTrue(store.frame.value.isNewsSince(shown.serial))
    }

    @Test
    fun `a snapshot folded between two live frames makes the frame that holds it drawn`() {
        val store = store()
        store.showForTest(listOf(a, b))
        val shown = store.frame.value.serial
        store.showForTest(listOf(a.copy(status = AgentStatus.TESTING), b), live = true)
        val news = store.frame.value.serial
        store.showForTest(listOf(a.copy(status = AgentStatus.TESTING), b.copy(status = AgentStatus.DONE)))
        val snapshot = store.frame.value.serial
        store.showForTest(listOf(a.copy(status = AgentStatus.PLANNING), b.copy(status = AgentStatus.DONE)), live = true)
        val last = store.frame.value

        assertFalse("a board that saw only the first frame and then this one draws it", last.isNewsSince(shown))
        assertFalse("so does one that saw the news before the snapshot", last.isNewsSince(news))
        assertTrue("one that saw the snapshot takes this frame as news", last.isNewsSince(snapshot))
    }

    @Test
    fun `a live frame while the board is paused, under the pairing sheet or gone is drawn`() {
        // Paused: another screen over the board, or the app in the background.
        val paused = store()
        val pausedFrames = framesOf(paused)
        paused.showForTest(listOf(a, b))
        paused.boardResumed = false
        paused.showForTest(listOf(a.copy(status = AgentStatus.TESTING), b), live = true)
        assertTrue(pausedFrames.last().drawn)
        paused.boardResumed = true
        val back = paused.frame.value.serial
        paused.showForTest(listOf(a.copy(status = AgentStatus.PLANNING), b), live = true)
        assertTrue("back in front, the next frame is news", paused.frame.value.isNewsSince(back))

        // The pairing sheet over the board.
        val sheet = store()
        val sheetFrames = framesOf(sheet)
        sheet.showForTest(listOf(a, b))
        sheet.sheetOverBoard = true
        sheet.showForTest(listOf(a.copy(status = AgentStatus.TESTING), b), live = true)
        assertTrue(sheetFrames.last().drawn)

        // The board gone: a card swiped away then is the one live write that can come.
        val gone = store()
        gone.onAnUnreachableBoard(listOf(a, b, c))
        val goneFrames = framesOf(gone)
        gone.goneForTest()
        runBlocking { gone.dismiss(c) }
        val removal = goneFrames.first { frame -> frame.sessions.none { it.id == "c" } }
        assertTrue(removal.drawn)
    }

    @Test
    fun `a dismissal is news and a card put back after a refused one is not`() {
        val demo = store()
        demo.startDemo(frozen = true)
        val before = demo.frame.value.serial
        val first = demo.sessions.value.first()
        runBlocking { demo.dismiss(first) }
        assertEquals(before + 1, demo.frame.value.serial)
        assertTrue("the demo's dismissal is news", demo.frame.value.isNewsSince(before))

        val store = store()
        store.onAnUnreachableBoard(listOf(a, b, c))
        val shown = store.frame.value.serial
        val frames = framesOf(store)
        runBlocking { store.dismiss(b) }

        val removal = frames.first { frame -> frame.sessions.none { it.id == "b" } }
        assertTrue("the dismissal is news", removal.isNewsSince(shown))
        val putBack = frames.last()
        assertEquals(listOf("a", "b", "c"), putBack.sessions.map { it.id })
        assertTrue("the card put back is drawn", putBack.drawn)
        assertEquals(listOf("a", "b", "c"), store.frame.value.sessions.map { it.id })
    }

    @Test
    fun `a Focus status is news while the board is in front, and drawn while it is not`() {
        val store = store()
        store.startDemo(frozen = true)
        val focusable = store.sessions.value.first { it.host != null && it.id == "demo-data-pipeline" }
        val shown = store.frame.value.serial
        store.sendCommand(focusable.id, CommandType.FOCUS)
        val pressed = store.frame.value
        assertEquals("the press is a frame", shown + 1, pressed.serial)
        assertTrue("with the status in it", pressed.focus[focusable.id] != null)
        assertTrue("and news", pressed.isNewsSince(shown))

        // The answer lands while another screen is over the board: drawn.
        store.boardResumed = false
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(2_000))
        val answered = store.frame.value
        assertTrue("the answer is in a frame", answered.serial > pressed.serial)
        assertTrue("drawn", answered.quietThrough == answered.serial)
        assertEquals(store.focus.value, answered.focus)
    }

    @Test
    fun `a dismissal gathers nothing for the voice and runs no beat`() {
        val store = store()
        store.startDemo(frozen = true)
        val blockedA = a.copy(status = AgentStatus.BLOCKED)
        val blockedB = b.copy(status = AgentStatus.BLOCKED)
        store.showForTest(listOf(blockedA, blockedB, c))
        val said = ArrayList<String>()
        var beats = 0
        listening += CoroutineScope(Dispatchers.Main.immediate).launch { store.spoken.collect { said += it } }
        listening += CoroutineScope(Dispatchers.Main.immediate).launch { store.beats.collect { beats++ } }

        runBlocking { store.dismiss(blockedA) }
        runBlocking { store.dismiss(c) }
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(BlockSpeech.GATHER_MILLIS + 500))
        assertEquals(emptyList<String>(), said)
        assertEquals(0, beats)

        // The same store says a block a live frame brings: the silence above is the dismissal's.
        store.showForTest(listOf(blockedB, session("d", AgentStatus.BLOCKED)), live = true)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(BlockSpeech.GATHER_MILLIS + 500))
        assertEquals(1, said.size)
    }
}
