package com.kardanov.agstatus

import android.content.Intent
import androidx.compose.ui.semantics.AccessibilityAction
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.test.SemanticsNodeInteractionsProvider
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.text.AnnotatedString
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import kotlin.math.roundToInt

/**
 * What TalkBack is handed, node for node: the frozen demo's whole semantics
 * tree, unmerged, at rest, on a phone-sized screen. Held to the tree the board
 * handed before a card's change of state moved anything
 * (src/test/resources/semantics/frozen-demo.txt), so motion adds no node, no
 * word and no pixel of layout to a board at rest.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h914dp-xxhdpi")
class SemanticsAtRestTest {

    @get:Rule
    val rule = createEmptyComposeRule()

    private lateinit var scenario: ActivityScenario<MainActivity>

    @After
    fun close() = scenario.close()

    @Test
    fun `at rest the frozen demo hands TalkBack the tree it handed before cards moved`() {
        scenario = ActivityScenario.launch(
            Intent(ApplicationProvider.getApplicationContext(), MainActivity::class.java)
                .putExtra("agstatus_demo", true)
                .putExtra("agstatus_demo_freeze", true),
        )
        rule.waitForIdle()

        val golden = checkNotNull(javaClass.getResourceAsStream(GOLDEN)) { "no $GOLDEN" }.bufferedReader().readText()
        assertEquals(golden, semanticsTree(rule))
    }

    private companion object {
        const val GOLDEN = "/semantics/frozen-demo.txt"
    }
}

/**
 * The screen's semantics tree, unmerged, one node a line, indented by depth:
 * its bounds in px, whether it merges or clears what is under it, and every
 * property it carries, by name. Actions are named by their labels, never by
 * the lambdas behind them, so the text is the same from run to run.
 */
internal fun semanticsTree(rule: SemanticsNodeInteractionsProvider): String {
    val out = StringBuilder()
    fun walk(node: SemanticsNode, depth: Int) {
        val b = node.boundsInRoot
        out.append("  ".repeat(depth))
            .append("[${b.left.roundToInt()},${b.top.roundToInt()},${b.right.roundToInt()},${b.bottom.roundToInt()}]")
        if (node.config.isMergingSemanticsOfDescendants) out.append(" merges")
        if (node.config.isClearingSemantics) out.append(" clears")
        for ((name, value) in node.config.map { (key, value) -> key.name to shown(value) }.sortedBy { it.first }) {
            out.append(' ').append(name).append('=').append(value)
        }
        out.append('\n')
        for (child in node.children) walk(child, depth + 1)
    }
    walk(rule.onRoot(useUnmergedTree = true).fetchSemanticsNode(), 0)
    return out.toString()
}

private fun shown(value: Any?): String = when (value) {
    null -> "null"
    is AccessibilityAction<*> -> "action(${value.label})"
    is CustomAccessibilityAction -> "custom(${value.label})"
    is AnnotatedString -> value.text
    is List<*> -> value.joinToString(prefix = "[", postfix = "]") { shown(it) }
    is Function<*> -> "fn"
    else -> value.toString().replace(Regex("@[0-9a-f]+"), "@")
}
