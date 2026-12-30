package com.arcsite.reality.ar

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.arcsite.reality.R
import kotlin.math.roundToInt

/** What the panels over the AR screen share: the colours, parts and movements of the iOS ones. */
abstract class Panel(context: Context) : FrameLayout(context) {
    /** How far the system's bars and the cutout reach in from each side. */
    protected val safe = Rect()

    override fun onApplyWindowInsets(insets: WindowInsets): WindowInsets {
        safe.set(insets.safeArea())
        requestLayout()
        return insets
    }

    /** Where a child of this panel goes; for [onMeasure]. */
    protected fun place(child: View, left: Int, top: Int, width: Int, height: Int) {
        val params = child.layoutParams as LayoutParams
        params.gravity = Gravity.TOP or Gravity.LEFT
        params.setMargins(left, top, 0, 0)
        size(child, width, height)
    }

    protected fun size(view: View, width: Int, height: Int) {
        view.layoutParams.width = width
        view.layoutParams.height = height
    }

    // ---- sheets and popovers ----

    /** [shape] gives it its corners. */
    protected fun sheet(color: Int) = column().apply {
        background = GradientDrawable().apply { setColor(color) }
        clipToOutline = true
        isClickable = true // Or a tap between its parts would go to what is behind.
    }

    protected fun shape(sheet: View, popover: Boolean) {
        val top = dp(if (popover) 36 else 10).toFloat()
        val bottom = if (popover) top else 0f
        (sheet.background as GradientDrawable).cornerRadii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
    }

    /** What joins a popover to its button, pointing left: [ARROW] wide and [ARROW_BASE] high. */
    protected fun arrow(color: Int) = ImageView(context).apply {
        setImageResource(R.drawable.arcsite_reality_panel_arrow)
        imageTintList = ColorStateList.valueOf(color)
    }

    /** Sheets on iOS do not slide. */
    protected fun fade(view: View, show: Boolean, hidden: () -> Unit = {}) {
        if (show && view.visibility != VISIBLE) {
            view.alpha = 0f
            view.visibility = VISIBLE
        }
        view.animate().alpha(if (show) 1f else 0f).setDuration(400).setInterpolator(DecelerateInterpolator()).withEndAction {
            if (!show) {
                view.visibility = GONE
                hidden()
            }
        }
    }

    // ---- parts ----

    protected fun column() = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

    protected fun divider() = View(context).apply { setBackgroundColor(LINE) }

    protected fun round(color: Int) = GradientDrawable().apply {
        shape = GradientDrawable.OVAL
        setColor(color)
    }

    /** For a text of a fixed size: gets smaller rather than cut off. */
    protected fun shrinking(label: TextView) = label.apply {
        maxLines = 1
        val least = dp(10)
        setAutoSizeTextTypeUniformWithConfiguration(least, maxOf(least + 1, textSize.toInt()), 1, TypedValue.COMPLEX_UNIT_PX)
    }

    protected fun textButton(text: String, size: Float, action: (View) -> Unit) = label(context, text, size, BLUE, 600).apply {
        maxLines = 1
        gravity = Gravity.CENTER
        minHeight = dp(TOUCH)
        onTap(action)
    }

    /** An [image] of [size] in the middle of a view of [box]. */
    protected fun icon(image: Int, size: Float, box: Int, color: Int, text: String, action: (View) -> Unit) = ImageView(context).apply {
        setImageResource(image)
        imageTintList = ColorStateList.valueOf(color)
        val space = ((box - size) / 2 * resources.displayMetrics.density).roundToInt()
        setPadding(space, space, space, space)
        layoutParams = LayoutParams(dp(box), dp(box))
        contentDescription = text
        onTap(action)
    }

    /** Cells of the same width, [columns] of them beside each other in the width it is given; a row is as high as its highest cell. */
    protected class Grid(context: Context, private val gap: Int, private val columns: (Int) -> Int) : ViewGroup(context) {
        private var rows = emptyList<List<View>>()

        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            val width = MeasureSpec.getSize(widthSpec) - paddingLeft - paddingRight
            val count = columns(width).coerceAtLeast(1)
            val cell = exactly((width - gap * (count - 1)) / count)
            rows = (0 until childCount).map(::getChildAt).chunked(count)
            var height = paddingTop + paddingBottom + gap * (rows.size - 1).coerceAtLeast(0)
            for (row in rows) {
                row.forEach { it.measure(cell, MeasureSpec.UNSPECIFIED) }
                val highest = row.maxOf { it.measuredHeight }
                row.forEach { it.measure(cell, exactly(highest)) }
                height += highest
            }
            setMeasuredDimension(MeasureSpec.getSize(widthSpec), height)
        }

        private fun exactly(size: Int) = MeasureSpec.makeMeasureSpec(size, MeasureSpec.EXACTLY)

        override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
            var y = paddingTop
            for (row in rows) {
                row.forEachIndexed { i, cell ->
                    val x = paddingLeft + i * (cell.measuredWidth + gap)
                    cell.layout(x, y, x + cell.measuredWidth, y + cell.measuredHeight)
                }
                y += row[0].measuredHeight + gap
            }
        }
    }

    protected companion object {
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
        const val TOUCH = 44
        const val ARROW = 13
        const val ARROW_BASE = 27
        const val INK = 0xD9000000.toInt()
        const val GRAY = 0xA6000000.toInt()
        const val LINE = 0xFFC6C6C8.toInt()
        const val DIM = 0x4D000000
    }
}
