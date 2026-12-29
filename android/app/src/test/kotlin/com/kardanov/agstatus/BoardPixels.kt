package com.kardanov.agstatus

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import androidx.compose.ui.geometry.Rect as ComposeRect
import androidx.compose.ui.graphics.Color
import kotlin.math.abs

/**
 * The window as the activity draws it, cut to a card and compared: the motion
 * tests' pixels. Every identity check compares one place on the screen at two
 * times: two identical cards at two places can differ by one level in a few
 * anti-aliased pixels, so a check across places would prove nothing.
 */
internal object BoardPixels {

    fun window(activity: Activity): Bitmap {
        val view = activity.window.decorView
        return Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
    }

    fun rect(bounds: ComposeRect) = Rect(bounds.left.toInt(), bounds.top.toInt(), bounds.right.toInt(), bounds.bottom.toInt())

    fun crop(image: Bitmap, r: Rect): Bitmap = Bitmap.createBitmap(image, r.left, r.top, r.width(), r.height())

    fun whole(image: Bitmap) = Rect(0, 0, image.width, image.height)

    /** The card's top edge, halfway across: the row the 1dp edge covers whole. */
    fun edge(card: Bitmap) = Color(card.getPixel(card.width / 2, 1))

    /** The card's surface, in its bottom padding. */
    fun surface(card: Bitmap) = Color(card.getPixel(card.width / 2, card.height - 12))

    /** Where the reading stands: the header's trailing half, clear of the name and the edge. */
    fun reading(card: Bitmap) = Rect(card.width / 2, 48, card.width - 48, 112)

    fun same(a: Bitmap, b: Bitmap, r: Rect = whole(a)): Boolean {
        for (y in r.top until r.bottom) for (x in r.left until r.right) if (a.getPixel(x, y) != b.getPixel(x, y)) return false
        return true
    }

    fun diff(a: Bitmap, b: Bitmap, r: Rect = whole(a)): String {
        var n = 0
        var first = ""
        for (y in r.top until r.bottom) for (x in r.left until r.right) if (a.getPixel(x, y) != b.getPixel(x, y)) {
            if (n == 0) first = "($x,$y) ${Integer.toHexString(a.getPixel(x, y))} vs ${Integer.toHexString(b.getPixel(x, y))}"
            n++
        }
        return "$n px differ, first $first"
    }

    /** Within two levels a channel: what one rounding in a blend can move. */
    fun near(expected: Color, actual: Color): Boolean =
        abs(expected.red - actual.red) <= 2 / 255f &&
            abs(expected.green - actual.green) <= 2 / 255f &&
            abs(expected.blue - actual.blue) <= 2 / 255f

    fun hex(c: Color) = "#%02X%02X%02X".format((c.red * 255).toInt(), (c.green * 255).toInt(), (c.blue * 255).toInt())
}
