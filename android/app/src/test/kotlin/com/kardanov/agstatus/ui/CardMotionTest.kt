package com.kardanov.agstatus.ui

import androidx.compose.ui.graphics.Color
import com.kardanov.agstatus.DisplayStatus
import com.kardanov.agstatus.DisplayStatus.BLOCKED
import com.kardanov.agstatus.DisplayStatus.CODING
import com.kardanov.agstatus.DisplayStatus.DONE
import com.kardanov.agstatus.DisplayStatus.PLANNING
import com.kardanov.agstatus.DisplayStatus.TESTING
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A card's motion, by its numbers alone: the iPhone's and the web's, at the frame clock's times. */
class CardMotionTest {

    private val look = Look(Color.Black, Color.DarkGray)

    private fun change(
        was: DisplayStatus,
        now: DisplayStatus,
        t: Long,
        kind: ChangeKind = ChangeKind.ROLLED,
        more: Boolean = false,
        scale: Float = 1f,
        wasStale: Boolean = false,
    ) = Change(kind, was, now, wasStale, t, look, Color.White, more, scale)

    @Test
    fun `the glide sets off and lands at rest and is the iPhone's halfway`() {
        assertEquals(0f, glide(0f), 0f)
        assertEquals(1f, glide(1f), 0f)
        assertEquals(0.7734375f, glide(0.5f), 1e-6f)
        var last = 0f
        for (i in 1..400) {
            val g = glide(i / 400f)
            assertTrue("never back, never past", g >= last && g <= 1f)
            last = g
        }
    }

    @Test
    fun `a phase rolls one line in 400ms and is marked at 0_55 from 300 to 450ms`() {
        val m = CardMotion().after(change(CODING, PLANNING, 1_000))
        assertEquals(listOf(CODING), m.was)
        assertEquals(1f, m.rollLeft(1_000), 0f)
        assertEquals(1f - 0.7734375f, m.rollLeft(1_200), 1e-6f)
        assertEquals(0f, m.rollLeft(1_400), 0f)
        assertEquals(0f, m.markOpacity(1_180), 1e-6f)
        assertEquals(0.55f, m.markOpacity(1_300), 1e-6f)
        assertEquals(0.55f, m.markOpacity(1_449), 1e-6f)
        assertEquals(0f, m.markOpacity(1_050 + 1_000), 0f)
        assertEquals(1f, m.easeShare(1_000), 0f)
        assertEquals(0f, m.easeShare(1_400), 0f)
        val rest = m.settledAt(2_050)
        assertTrue(rest.was.isEmpty() && !rest.moving)
        assertEquals(1_000L, rest.rose)
    }

    @Test
    fun `more contrast raises a phase to 0_70 and a turn stays full ink`() {
        val phase = CardMotion().after(change(CODING, TESTING, 0, more = true))
        assertEquals(0.70f, phase.markOpacity(350), 1e-6f)
        val turn = CardMotion().after(change(TESTING, DONE, 0, more = true))
        assertEquals(1f, turn.markOpacity(280), 1e-6f)
    }

    @Test
    fun `into BLOCKED rolls and eases with no mark, and a mark showing goes in 120ms`() {
        val calm = CardMotion().after(change(CODING, BLOCKED, 0))
        assertEquals(listOf(CODING), calm.was)
        assertNull(calm.mark)
        val marked = CardMotion().after(change(CODING, TESTING, 0)).after(change(TESTING, BLOCKED, 350))
        assertEquals(0.55f, marked.markOpacity(350), 1e-6f)
        assertEquals(0f, marked.markOpacity(470), 0f)
    }

    @Test
    fun `a phase within 2s of the last rise is a glint, and a turn always marks`() {
        val first = CardMotion().after(change(CODING, TESTING, 0))
        val glint = first.after(change(TESTING, CODING, 1_500))
        assertEquals(0L, glint.markAt)
        assertEquals(0L, glint.rose)
        val turn = first.after(change(TESTING, DONE, 1_500))
        assertEquals(1_500L, turn.markAt)
        assertEquals(1f, turn.markOpacity(1_780), 1e-6f)
    }

    @Test
    fun `a burst at 0, 150 and 300ms makes two rolls and lands at 700ms`() {
        val a = CardMotion().after(change(CODING, TESTING, 0))
        val b = a.after(change(TESTING, PLANNING, 150))
        assertEquals(listOf(0L, 300L), b.rolls)
        val c = b.after(change(PLANNING, CODING, 300))
        assertEquals(listOf(CODING, TESTING), c.was)
        assertEquals(listOf(0L, 300L), c.rolls)
        assertEquals(1f + 1f - glide(150f / 400f), b.rollLeft(150), 1e-6f)
        assertTrue(c.settledAt(699).was.isNotEmpty())
        assertTrue(c.settledAt(700).was.isEmpty())
    }

    @Test
    fun `a change undone within 60ms undoes its roll`() {
        val a = CardMotion().after(change(CODING, TESTING, 0))
        val back = a.after(change(TESTING, CODING, 30))
        assertTrue(back.was.isEmpty() && back.rolls.isEmpty())
    }

    @Test
    fun `with animations off nothing rolls or eases and the marks hold 1_6 and 2_7s`() {
        val phase = CardMotion().after(change(CODING, PLANNING, 0, ChangeKind.MARKED, scale = 0f))
        assertTrue(phase.was.isEmpty())
        assertNull(phase.easeFrom)
        assertEquals(0.55f, phase.markOpacity(0), 0f)
        assertEquals(0.55f, phase.markOpacity(1_600), 0f)
        assertEquals(0f, phase.markOpacity(2_000), 0f)
        val turn = CardMotion().after(change(TESTING, DONE, 0, ChangeKind.MARKED, scale = 0f))
        assertEquals(1f, turn.markOpacity(2_700), 0f)
        assertEquals(0f, turn.markOpacity(3_000), 0f)
    }

    @Test
    fun `a card heard from after going stale never rolls, eases, and is marked by lane`() {
        val same = CardMotion().after(change(CODING, CODING, 0, wasStale = true))
        assertTrue(same.was.isEmpty())
        assertTrue(same.easeFrom != null && same.mark == null)
        val phase = CardMotion().after(change(CODING, TESTING, 0, wasStale = true))
        assertTrue(phase.was.isEmpty())
        assertEquals(0.55f, phase.markOpacity(350), 1e-6f)
    }

    @Test
    fun `a drawn change ends the roll and the ease`() {
        val rolling = CardMotion().after(change(CODING, TESTING, 0))
        val drawn = rolling.after(change(TESTING, PLANNING, 100, ChangeKind.DRAWN))
        assertTrue(drawn.was.isEmpty() && drawn.easeFrom == null)
    }

    @Test
    fun `a slower animator scale stretches every time`() {
        val m = CardMotion().after(change(CODING, PLANNING, 0, scale = 4f))
        assertEquals(1f - 0.7734375f, m.rollLeft(800), 1e-6f)
        assertEquals(0.55f, m.markOpacity(1_200), 1e-6f)
    }

    @Test
    fun `a mark holding still with nothing else moving asks for no frame until it falls`() {
        val held = CardMotion().after(change(DisplayStatus.CODING, DisplayStatus.PLANNING, 1_000L, ChangeKind.MARKED, scale = 0f))
        assertEquals(2_600L, held.stillUntil(1_000L))
        assertEquals(2_600L, held.stillUntil(2_000L))
        assertEquals(2_700L, held.stillUntil(2_700L))
        val rolled = CardMotion().after(change(DisplayStatus.CODING, DisplayStatus.PLANNING, 1_000L))
        assertEquals("a roll moves every frame", 1_100L, rolled.stillUntil(1_100L))
        assertEquals("at rest", Long.MAX_VALUE, CardMotion().stillUntil(5_000L))
    }
}
