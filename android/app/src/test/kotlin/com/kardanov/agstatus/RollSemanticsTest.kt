package com.kardanov.agstatus

import android.content.Intent
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * What TalkBack hears from a card while its reading rolls: one state, the new
 * one, from the change's frame on, in the row and in the stacked form, where
 * the header stays the one node it is at rest. The strip's old readings are
 * drawn, never said.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-xxhdpi")
class RollSemanticsTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>
    private lateinit var store: SessionStore

    private val start = System.currentTimeMillis()

    private fun card(i: Int, status: AgentStatus, message: String) = Session(
        id = "s$i",
        name = "Card $i",
        status = status,
        message = message,
        project = "acme-api",
        homeProject = "acme-api",
        createdAt = start,
        updatedAt = start,
    )

    private var board = listOf(card(1, AgentStatus.CODING, "Msg1: editing the limiter"), card(2, AgentStatus.DONE, "Msg2: finished"))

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

    /** What the card says as one node: its merged description and text. */
    private fun merged(): List<String> {
        val node = rule.onNode(hasText("Msg1:", substring = true)).fetchSemanticsNode()
        return node.config.getOrElse(SemanticsProperties.ContentDescription) { emptyList() } +
            node.config.getOrElse(SemanticsProperties.Text) { emptyList() }.map { it.text }
    }

    /**
     * Every node under the card that TalkBack can reach and that says
     * something: its description and text. A node that clears its
     * descendants' semantics stands for them, so they are not walked.
     */
    private fun parts(): List<String> {
        val card = rule.onNode(hasText("Msg1:", substring = true)).fetchSemanticsNode().id
        val root = rule.onNode(SemanticsMatcher("the card") { it.id == card }, useUnmergedTree = true).fetchSemanticsNode()
        val found = ArrayList<String>()
        fun walk(node: SemanticsNode) {
            val said = node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() +
                node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
            if (said.isNotEmpty()) found += said.joinToString(" | ")
            if (!node.config.isClearingSemantics) node.children.forEach(::walk)
        }
        root.children.forEach(::walk)
        return found
    }

    /** The card's parts and merged words in each of [count] frames from a roll from coding to testing. */
    private fun roll(count: Int = 30): List<Pair<List<String>, List<String>>> {
        rule.mainClock.autoAdvance = false
        board = board.map { if (it.id == "s1") it.copy(status = AgentStatus.TESTING, message = "Msg1: testing the limiter", updatedAt = start + 1) else it }
        store.showForTest(board, live = true)
        val frames = List(count) {
            rule.mainClock.advanceTimeByFrame()
            parts() to merged()
        }
        rule.mainClock.autoAdvance = true
        rule.waitForIdle()
        return frames
    }

    private fun assertSaysOnlyTheNewState(frames: List<Pair<List<String>, List<String>>>, form: String) {
        val f0 = frames.indexOfFirst { (_, words) -> words.any { "Msg1: testing" in it } }
        assertTrue("$form: the change showed", f0 >= 0)
        val landed = parts() to merged()
        for ((i, frame) in frames.withIndex().drop(f0)) {
            val (parts, words) = frame
            assertTrue("$form, frame $i: never the old state: $parts", parts.none { "Coding" in it || "CODING" in it })
            assertTrue("$form, frame $i: the new state: $parts", parts.any { "Testing" in it })
            assertEquals("$form, frame $i: said as it is said at rest", landed.second, words)
            assertEquals("$form, frame $i: the same parts as at rest", landed.first, parts)
        }
    }

    @Test
    fun `mid-roll the row says one state, the new one`() {
        launch()
        assertSaysOnlyTheNewState(roll(), "row")
    }

    @Test
    @Config(qualifiers = "w240dp-h800dp-xxhdpi")
    fun `mid-roll the stacked card says one state, the new one, and its header stays one node`() {
        RuntimeEnvironment.setFontScale(2f)
        launch()
        val rest = parts()
        val header = rest.filter { "Card 1" in it }
        assertEquals("stacked: the name and the state are one node at rest: $rest", 1, header.size)
        assertTrue("stacked: it says the state after the name: $header", "Coding" in header.single())
        val frames = roll()
        assertSaysOnlyTheNewState(frames, "stacked")
        for ((i, frame) in frames.withIndex()) {
            assertEquals("stacked, frame $i: one header node: ${frame.first}", 1, frame.first.count { "Card 1" in it })
        }
    }
}
