package com.arcsite.reality.ar

import android.annotation.SuppressLint
import android.app.Dialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.Drawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView

/** Alerts and action sheets that look like those of iOS 26. */
object Dialogs {
    enum class Role { NORMAL, CANCEL, DESTRUCTIVE }

    class Button(val text: String, val role: Role = Role.NORMAL, val action: () -> Unit = {})

    /** In the middle. Back does [onCancel], or else what the cancel button does; a tap beside it does nothing. */
    fun alert(context: Context, title: String?, message: String?, vararg buttons: Button, onCancel: (() -> Unit)? = null) {
        val cancel = onCancel ?: buttons.firstOrNull { it.role == Role.CANCEL }?.action
        show(context, title, message, buttons.toList(), ALERT_WIDTH, null, cancel).setCanceledOnTouchOutside(false)
    }

    /**
     * Pointing at [anchor], or at the bottom without one. As on iOS a cancel button is left out where the sheet points at
     * something: there a tap beside it does the same.
     */
    fun sheet(context: Context, title: String?, message: String?, vararg buttons: Button, anchor: View? = null) {
        val cancel = buttons.firstOrNull { it.role == Role.CANCEL }
        val shown = if (anchor == null) buttons.sortedBy { it.role == Role.CANCEL } else buttons.filter { it !== cancel }
        val width = if (context.isTablet) 288 else if (anchor != null) 240 else ALERT_WIDTH
        show(context, title, message, shown, width, Place(anchor), cancel?.action)
    }

    /** Where a sheet goes; null in place of this is an alert. */
    private class Place(val anchor: View?)

    private fun show(
        context: Context, title: String?, message: String?, buttons: List<Button>, width: Int, place: Place?, onCancel: (() -> Unit)?,
    ): Dialog {
        val dialog = Dialog(context, android.R.style.Theme_Translucent_NoTitleBar)
        val card = Card(context, title, message, buttons, sideBySide = place == null && buttons.size == 2) { button ->
            dialog.dismiss()
            button.action()
        }
        val screen = Screen(context, card, width, place)
        if (place != null) screen.closesOnTap(dialog::cancel)
        screen.alpha = 0f
        screen.animate().alpha(1f).setDuration(200).start()
        dialog.setContentView(screen)
        dialog.setOnCancelListener { onCancel?.invoke() }
        dialog.window?.drawBehindBars()
        dialog.show()
        return dialog
    }

    /** The whole window, with the [card] where it belongs. */
    @SuppressLint("ViewConstructor")
    private class Screen(context: Context, private val card: Card, private val cardWidth: Int, private val place: Place?) : FrameLayout(context) {
        private val anchor get() = place?.anchor
        private val bubble = Bubble(resources.displayMetrics.density)
        private val safe = Rect()

        init {
            clipChildren = false // The arrow is drawn beside the card.
            card.background = bubble
            if (anchor == null) setBackgroundColor(0x33000000)
            addView(card)
        }

        override fun onApplyWindowInsets(insets: WindowInsets): WindowInsets {
            safe.set(insets.safeArea())
            requestLayout()
            return insets
        }

        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            setMeasuredDimension(MeasureSpec.getSize(widthSpec), MeasureSpec.getSize(heightSpec))
            val width = minOf(dp(cardWidth), measuredWidth - safe.left - safe.right - dp(2 * EDGE))
            val height = measuredHeight - safe.top - safe.bottom - dp(2 * EDGE)
            card.measure(
                MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(height, MeasureSpec.AT_MOST),
            )
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            val w = card.measuredWidth
            val h = card.measuredHeight
            val target = anchor?.let(::frame)
            if (target == null) {
                val x = (width - w) / 2
                val y = if (place == null) (safe.top + height - safe.bottom - h) / 2 else height - safe.bottom - dp(EDGE) - h
                return card.layout(x, y, x + w, y + h)
            }
            val arrow = dp(ARROW)
            val left = safe.left + dp(SHEET_EDGE)
            val right = width - safe.right - dp(SHEET_EDGE)
            val fitsRight = target.right + arrow + w <= right
            val fitsLeft = target.left - arrow - w >= left
            // Beside a button near the left or right of the screen, else above it, if there is room.
            val side = when {
                fitsRight && target.centerX() < width / 4 -> Side.LEFT
                fitsLeft && target.centerX() > width * 3 / 4 -> Side.RIGHT
                target.top - arrow - h >= safe.top -> Side.BOTTOM
                fitsRight -> Side.LEFT
                fitsLeft -> Side.RIGHT
                else -> Side.TOP
            }
            var x = (target.centerX() - w / 2).coerceIn(left, maxOf(right - w, left))
            var y = (target.centerY() - h / 2).coerceIn(safe.top, maxOf(height - safe.bottom - h, safe.top))
            when (side) {
                Side.BOTTOM -> y = target.top - arrow - h
                Side.TOP -> y = minOf(target.bottom + arrow, height - safe.bottom - h)
                Side.LEFT -> x = target.right + arrow
                Side.RIGHT -> x = target.left - arrow - w
            }
            bubble.point(side, (if (side == Side.TOP || side == Side.BOTTOM) target.centerX() - x else target.centerY() - y).toFloat())
            card.layout(x, y, x + w, y + h)
        }

        private fun frame(view: View): Rect {
            val here = IntArray(2).also(::getLocationOnScreen)
            val there = IntArray(2).also(view::getLocationOnScreen)
            val left = there[0] - here[0]
            val top = there[1] - here[1]
            return Rect(left, top, left + view.width, top + view.height)
        }
    }

    @SuppressLint("ViewConstructor")
    private class Card(
        context: Context, title: String?, message: String?, buttons: List<Button>, sideBySide: Boolean, onButton: (Button) -> Unit,
    ) : LinearLayout(context) {
        init {
            orientation = VERTICAL
            isClickable = true // Or a tap between the buttons would close it.
            if (title != null || message != null) {
                val texts = LinearLayout(context).apply {
                    orientation = VERTICAL
                    setPadding(dp(30), dp(22), dp(30), dp(4))
                    title?.let { addView(label(context, it, 17f, Color.BLACK, 600).apply { isAccessibilityHeading = true }) }
                    message?.let {
                        addView(
                            label(context, it, 15f, 0x8C000000.toInt()).apply { setLineSpacing(0f, 1.14f) },
                            LayoutParams(MATCH, WRAP).apply { if (title != null) topMargin = dp(8) },
                        )
                    }
                }
                // Scrolls where a phone on its side is too low for it; the buttons always stay.
                addView(ScrollView(context).apply { addView(texts) }, LayoutParams(MATCH, WRAP, 1f))
            }
            addView(LinearLayout(context).apply {
                orientation = if (sideBySide) HORIZONTAL else VERTICAL
                setPadding(dp(16), dp(16), dp(16), dp(16))
                buttons.forEachIndexed { index, button ->
                    val params = if (sideBySide) LayoutParams(0, MATCH, 1f) else LayoutParams(MATCH, WRAP)
                    if (index > 0) if (sideBySide) params.marginStart = dp(8) else params.topMargin = dp(8)
                    addView(face(button).apply { onTap { onButton(button) } }, params)
                }
            }, LayoutParams(MATCH, WRAP))
        }

        private fun face(button: Button) =
            label(context, button.text, 17f, if (button.role == Role.DESTRUCTIVE) RED else Color.BLACK, 500).apply {
                gravity = Gravity.CENTER
                minHeight = dp(48)
                setPadding(dp(8), dp(4), dp(8), dp(4))
                background = rounded(0x1F000000, 24f)
            }
    }

    private enum class Side { LEFT, TOP, RIGHT, BOTTOM }

    /** The card's face, with an arrow outside its bounds on one side. Less see-through than on iOS, because nothing is blurred behind it. */
    private class Bubble(private val density: Float) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xF5F2F2F2.toInt() }
        private val path = Path()
        private var side: Side? = null
        private var at = 0f

        fun point(side: Side, at: Float) {
            this.side = side
            this.at = at
            shape()
        }

        override fun onBoundsChange(bounds: Rect) = shape()

        private fun shape() {
            if (bounds.isEmpty) return // It gets its size after it knows where to point.
            val box = RectF(bounds)
            val radii = FloatArray(8) { RADIUS * density }
            path.reset()
            val side = side
            if (side == null) return path.addRoundRect(box, radii, Path.Direction.CW)
            val base = 13.5f * density
            val length = if (side == Side.TOP || side == Side.BOTTOM) box.width() else box.height()
            val at = at.coerceIn(base + 4 * density, length - base - 4 * density)
            // An arrow near a corner leaves it less room.
            fun fit(corner: Int, room: Float) { for (i in 0..1) radii[corner * 2 + i] = minOf(radii[corner * 2 + i], room) }
            val (first, second) = when (side) { // Corners from the top left, clockwise.
                Side.TOP -> 0 to 1
                Side.RIGHT -> 1 to 2
                Side.BOTTOM -> 3 to 2
                Side.LEFT -> 0 to 3
            }
            fit(first, at - base)
            fit(second, length - at - base)
            path.addRoundRect(box, radii, Path.Direction.CW)
            val tip = ARROW * density
            val blunt = 2.5f * density
            val arrow = Path()
            // x runs along the side, y away from the card.
            fun point(x: Float, y: Float) = when (side) {
                Side.TOP -> box.left + x to box.top - y
                Side.BOTTOM -> box.left + x to box.bottom + y
                Side.LEFT -> box.left - y to box.top + x
                Side.RIGHT -> box.right + y to box.top + x
            }
            point(at - base, -1f).let { (x, y) -> arrow.moveTo(x, y) }
            point(at - blunt, tip - blunt).let { (x, y) -> arrow.lineTo(x, y) }
            val (cx, cy) = point(at, tip)
            point(at + blunt, tip - blunt).let { (x, y) -> arrow.quadTo(cx, cy, x, y) }
            point(at + base, -1f).let { (x, y) -> arrow.lineTo(x, y) }
            arrow.close()
            path.op(arrow, Path.Op.UNION)
        }

        override fun draw(canvas: Canvas) = canvas.drawPath(path, paint)
        override fun setAlpha(alpha: Int) = Unit
        override fun setColorFilter(filter: ColorFilter?) = Unit
        @Deprecated("Still has to be there") override fun getOpacity() = PixelFormat.TRANSLUCENT
    }

    private const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
    private const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
    private const val ALERT_WIDTH = 320
    private const val EDGE = 16
    private const val SHEET_EDGE = 28
    private const val RADIUS = 34f
    private const val ARROW = 13
    private const val RED = 0xFFEB2A2D.toInt()
}
