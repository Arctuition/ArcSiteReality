package com.arcsite.reality.ar

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import com.arcsite.reality.R
import com.arcsite.reality.fence.FenceStyle
import com.arcsite.reality.fence.StyleChoice
import com.arcsite.reality.fence.StylePicker
import java.io.InputStream

/** The sheet that changes the style, colour, height and gate width of the whole fence. It lies over the [FenceControls]. */
@SuppressLint("ViewConstructor", "SetTextI18n")
class StylePanel(context: Context, private val actions: Actions) : Panel(context) {
    interface Actions {
        /** [choice] is null while the fence has none of the styles. The panel is busy until [close] or [ready]. */
        fun confirm(choice: StyleChoice?, gate: Int)

        /** Closed without [close]; whatever was confirmed before is no longer wanted. */
        fun dismissed()
        fun openPicture(name: String): InputStream
    }

    var isOpen = false
        private set
    private var picker: StylePicker? = null
    private var gates = emptyList<String>()
    private var gate = 0
    private var busy = false

    /** Whether the picked style has been brought into view. */
    private var revealed = false
    private val pictures = PictureLoader(actions::openPicture)

    private val confirm = textButton("Confirm", 17f) {
        if (busy) return@textButton
        setBusy(true)
        actions.confirm(picker?.choice, gate)
    }.apply {
        gravity = Gravity.CENTER_VERTICAL or Gravity.END
        minWidth = dp(64)
    }
    private val progress = ProgressBar(context).apply {
        indeterminateTintList = ColorStateList.valueOf(Color.GRAY)
        contentDescription = "Changing the fence"
    }
    private val grid = Grid(context, dp(10)) { (it + dp(10)) / dp(150 + 10) }.apply { setPadding(dp(16), dp(2), dp(16), dp(14)) }
    private val cards = ScrollView(context).apply { addView(grid) }
    private val line = divider()
    private val colorName = shrinking(label(context, "", 13f, GRAY)).apply { gravity = Gravity.CENTER_VERTICAL }
    private val colors = LinearLayout(context)
    private val heights = chips()
    private val gateWidths = chips()
    private val gateRow = row("Gate Width", gateWidths)
    private val options = ScrollView(context).apply {
        isVerticalScrollBarEnabled = false
        clipToPadding = false
        addView(column().apply {
            setPadding(dp(16), dp(12), dp(16), dp(12))
            showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
            dividerDrawable = GradientDrawable().apply { setSize(0, dp(10)) }
            // The ring of a colour is in line with the chips.
            addView(row("Color", LinearLayout(context).apply {
                addView(colors)
                addView(colorName, LinearLayout.LayoutParams(0, dp(TOUCH), 1f).apply { marginStart = dp(3) })
            }, inset = -3))
            addView(row("Height", heights))
            addView(gateRow)
        })
    }
    private val body = LinearLayout(context).apply {
        addView(cards)
        addView(line, LinearLayout.LayoutParams(MATCH, 1))
        addView(options)
    }
    private val sheet = sheet(Color.WHITE).apply {
        addView(FrameLayout(context).apply {
            setPadding(dp(16), dp(4), dp(16), dp(4))
            addView(label(context, "Fence Style", 17f, INK, 600), LayoutParams(WRAP, WRAP, Gravity.CENTER))
            addView(confirm, LayoutParams(WRAP, dp(TOUCH), Gravity.END))
            addView(progress, LayoutParams(dp(20), dp(20), Gravity.CENTER_VERTICAL or Gravity.END))
        }, LinearLayout.LayoutParams(MATCH, dp(HEADER)))
        addView(body, LinearLayout.LayoutParams(MATCH, 0, 1f))
    }
    private val arrow = arrow(Color.WHITE)

    init {
        setBackgroundColor(DIM)
        shown = false
        accessibilityPaneTitle = "Fence Style"
        closesOnTap(::dismiss)
        addView(sheet)
        addView(arrow)
        setBusy(false)
    }

    // ---- opening and closing ----

    /** [gates] are the widths to choose from; without any the panel does not show them. */
    fun open(picker: StylePicker, gates: List<String>, gate: Int) {
        this.picker = picker
        this.gates = gates
        this.gate = gate
        isOpen = true
        revealed = false
        grid.removeAllViews()
        for (style in picker.styles) grid.addView(Card(style))
        setBusy(false)
        refresh()
        fade(this, true)
    }

    fun close() {
        isOpen = false
        fade(this, false) {
            grid.removeAllViews()
            picker = null
        }
    }

    fun dismiss() {
        if (!isOpen) return
        close()
        actions.dismissed()
    }

    /** What was confirmed did not happen, so the user can choose again. */
    fun ready() = setBusy(false)

    private fun setBusy(value: Boolean) {
        busy = value
        confirm.visibility = if (value) INVISIBLE else VISIBLE
        progress.shown = value
        body.alpha = if (value) 0.5f else 1f
    }

    override fun dispatchTouchEvent(event: MotionEvent) = isOpen && super.dispatchTouchEvent(event)

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        pictures.close()
    }

    // ---- size ----

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        val screen = MeasureSpec.getSize(heightSpec)
        val free = screen - safe.top - safe.bottom
        val tablet = context.isTablet
        var width = MeasureSpec.getSize(widthSpec) - safe.left - safe.right
        val height: Int
        if (tablet) {
            // Beside the Style button.
            val button = safe.left + dp(60)
            width = dp(420)
            height = minOf(dp(640), free)
            place(sheet, button + dp(ARROW), safe.top, width, height)
            place(arrow, button, safe.top + dp(98) - dp(ARROW_BASE) / 2, dp(ARROW), dp(ARROW_BASE))
        } else {
            height = (free * if (width > free) 0.92f else 0.8f).toInt() + safe.bottom
            place(sheet, safe.left, screen - height, width, height)
        }
        arrow.shown = tablet
        shape(sheet, popover = tablet)
        options.setPadding(0, 0, 0, if (tablet) 0 else safe.bottom)
        arrange(width, height - dp(HEADER))
        super.onMeasure(widthSpec, heightSpec)
    }

    /** The options stand below the cards, or beside them when that leaves too little of the cards. */
    private fun arrange(width: Int, height: Int) {
        val wide = width > height
        body.orientation = if (wide) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        line.shown = !wide
        if (wide) {
            size(cards, width / 2, MATCH)
            size(options, minOf(width / 2, dp(380)), MATCH)
        } else {
            options.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.UNSPECIFIED)
            // Some of the cards stay in sight, however large the text is.
            val below = minOf(options.measuredHeight, height * 2 / 3)
            size(cards, MATCH, height - below - 1)
            size(options, MATCH, below)
        }
    }

    override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) {
        revealed = false
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (revealed) return
        revealed = true
        val picked = picker?.let { grid.getChildAt(it.styles.indexOf(it.style)) } ?: return
        cards.scrollTo(0, (picked.top + picked.bottom - cards.height) / 2)
    }

    // ---- choices ----

    private fun pick(change: () -> Unit) {
        if (busy) return
        change()
        refresh()
    }

    private fun refresh() {
        val picker = picker ?: return
        for (i in 0 until grid.childCount) (grid.getChildAt(i) as Card).refresh(picker)
        val style = picker.style
        val choice = picker.choice
        colorName.text = choice?.color.orEmpty()
        colors.removeAllViews()
        style?.colors?.forEach { color ->
            colors.addView(swatch(color.swatch, color.name == choice?.color).apply {
                contentDescription = color.name
                onTap { pick { picker.pickColor(color.name) } }
            })
        }
        heights.removeAllViews()
        style?.heightsFt?.forEach { feet ->
            heights.addView(chip("$feet ft", feet == choice?.heightFt) { pick { picker.pickHeight(feet) } })
        }
        gateRow.shown = gates.isNotEmpty()
        gateWidths.removeAllViews()
        gates.forEachIndexed { index, name -> gateWidths.addView(chip(name, index == gate) { pick { gate = index } }) }
    }

    private inner class Card(private val style: FenceStyle) : FrameLayout(context) {
        private val picture = PictureView(context, pictures, 16 / 9f).apply {
            background = rounded(0x0A000000, 6f)
            clipToOutline = true
            outlineProvider = ViewOutlineProvider.BACKGROUND
        }
        private val check = ImageView(context).apply { setImageResource(R.drawable.arcsite_reality_panel_check) }

        init {
            contentDescription = style.name
            addView(column().apply {
                setPadding(dp(5), dp(5), dp(5), dp(5))
                addView(picture)
                addView(label(context, style.name, 13f, INK, 600).apply {
                    ellipsize = TextUtils.TruncateAt.END
                    maxLines = 2
                    minHeight = dp(34)
                    setPadding(dp(3), 0, dp(3), 0)
                }, LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(6) })
            })
            addView(check, LayoutParams(dp(20), dp(20), Gravity.TOP or Gravity.END).apply { setMargins(0, dp(9), dp(9), 0) })
            onTap { pick { picker?.pickStyle(style) } }
        }

        fun refresh(picker: StylePicker) {
            isSelected = picker.style === style
            background = outlined(isSelected, 0x1F000000)
            check.shown = isSelected
            picture.show(picker.picture(style))
        }
    }

    // ---- parts ----

    private fun outlined(picked: Boolean, line: Int) = rounded(Color.WHITE, 10f).apply {
        setStroke(dp(if (picked) 2 else 1), if (picked) BLUE else line)
    }

    private fun row(title: String, content: View, inset: Int = 0) = LinearLayout(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(shrinking(label(context, title, 13f, INK, 600)).apply { gravity = Gravity.CENTER_VERTICAL }, LinearLayout.LayoutParams(dp(76), dp(TOUCH)))
        addView(content, LinearLayout.LayoutParams(0, WRAP, 1f).apply { marginStart = dp(8 + inset) })
    }

    /** On iOS a chip is at least 58 wide; with 55 the usual four are one row on a screen of 360 too. */
    private fun chips() = Grid(context, dp(8)) { (it + dp(8)) / dp(55 + 8) }

    private fun chip(text: String, picked: Boolean, action: (View) -> Unit) = label(context, text, 15f, if (picked) BLUE else GRAY, if (picked) 600 else 400).apply {
        maxLines = 1
        gravity = Gravity.CENTER
        minHeight = dp(TOUCH)
        background = outlined(picked, 0x1A000000)
        isSelected = picked
        onTap(action)
    }

    /** A round of the colour, in a blue ring when picked. */
    private fun swatch(color: Int, picked: Boolean) = FrameLayout(context).apply {
        isSelected = picked
        fun ring(color: Int, width: Int) = round(Color.TRANSPARENT).apply { setStroke(dp(width), color) }
        addView(View(context).apply {
            background = round(color)
            foreground = ring(0x33000000, 1)
        }, LayoutParams(dp(30), dp(30), Gravity.CENTER))
        if (picked) addView(View(context).apply { background = ring(BLUE, 2) }, LayoutParams(dp(38), dp(38), Gravity.CENTER))
        layoutParams = LinearLayout.LayoutParams(dp(TOUCH), dp(TOUCH)).apply { marginEnd = dp(4) }
    }

    private companion object {
        const val HEADER = 52
    }
}
