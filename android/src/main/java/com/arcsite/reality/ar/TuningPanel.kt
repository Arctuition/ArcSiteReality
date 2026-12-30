package com.arcsite.reality.ar

import android.animation.ArgbEvaluator
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.ClipDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.LayerDrawable
import android.view.Gravity
import android.view.animation.DecelerateInterpolator
import android.widget.CompoundButton
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Switch
import com.arcsite.reality.R
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.LookTuning
import com.arcsite.reality.fence.LookValue
import kotlin.math.roundToInt

/** For development: a small button, and the sheet it opens to change a [LookTuning] while the fence is in view. */
@SuppressLint("ViewConstructor", "SetTextI18n")
class TuningPanel(context: Context, private val tuning: LookTuning, private val actions: Actions) : Panel(context) {
    interface Actions {
        /** A value of the tuning is another one now. Called for every move of a slider. */
        fun changed()

        /** The sheet covers the lower part of the screen while it is open. */
        fun opened(open: Boolean)
    }

    var isOpen = false
        private set
    private var kit: FenceKit? = null

    private val button = icon(R.drawable.arcsite_reality_tune, 24f, TOUCH, 0x8C000000.toInt(), "Tune the look") { open(!isOpen) }
        .apply { background = rounded(0x8AF1F1F1.toInt(), 8f) }
    private val resetAll = textButton("Reset all", 15f) {
        tuning.resetAll()
        change()
    }.apply { setPadding(dp(10), 0, dp(10), 0) }
    private val copy = textButton("Copy", 15f) { copy() }.apply { minWidth = dp(72) }
    private val copied = Runnable { copy.text = "Copy" }
    private val rows = LookValue.entries.map(::Row)
    private val list = column().apply {
        for ((section, values) in rows.groupBy { it.value.section }) {
            addView(label(context, section.title, 13f, 0x73000000, 600).apply {
                setPadding(dp(16), dp(14), dp(16), dp(2))
                isAccessibilityHeading = true
            })
            values.forEach { addView(it) }
        }
    }
    private val sheet = sheet(Color.WHITE).apply {
        accessibilityPaneTitle = "Look"
        shape(this, popover = false)
        addView(LinearLayout(context).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), 0, dp(4), 0)
            addView(label(context, "Look", 17f, INK, 600), LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(resetAll)
            addView(copy, LinearLayout.LayoutParams(WRAP, WRAP).apply { setMargins(dp(4), 0, dp(4), 0) })
            addView(icon(R.drawable.arcsite_reality_close, 24f, TOUCH, GRAY, "Close") { open(false) })
        }, LinearLayout.LayoutParams(MATCH, dp(48)))
        addView(divider(), LinearLayout.LayoutParams(MATCH, 1))
        addView(ScrollView(context).apply { addView(list) }, LinearLayout.LayoutParams(MATCH, 0, 1f))
    }

    init {
        shown = false
        sheet.shown = false
        addView(button)
        addView(sheet)
        refresh()
    }

    /** What the fence is drawn with now; null, and nothing to tune, until the kit has been read. */
    fun show(kit: FenceKit?) {
        if (kit === this.kit) return
        this.kit = kit
        shown = kit != null
        refresh()
    }

    fun open(open: Boolean) {
        if (open == isOpen) return
        isOpen = open
        val hidden = height * SHARE
        if (open) {
            sheet.translationY = hidden
            sheet.shown = true
        }
        sheet.animate().translationY(if (open) 0f else hidden).setDuration(350).setInterpolator(DecelerateInterpolator())
            .withEndAction { sheet.shown = isOpen }
        actions.opened(open)
    }

    private fun change() {
        refresh()
        actions.changed()
    }

    private fun refresh() {
        resetAll.isEnabled = !tuning.isDefault
        resetAll.setTextColor(if (tuning.isDefault) FAINT_BLUE else BLUE)
        rows.forEach { it.refresh() }
    }

    private fun copy() {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newPlainText("AR fence look", LookStore.json(tuning, kit)))
        copy.text = "Copied"
        removeCallbacks(copied)
        postDelayed(copied, 1500)
    }

    /** Name, slider and value or switch, and a button that puts it back when it is not the default. */
    private inner class Row(val value: LookValue) : LinearLayout(context) {
        private val name = label(context, value.label, 14f, INK).apply { maxLines = 2 }

        /** Why the value shows nothing now. */
        private val reason = label(context, "", 11f, GRAY).apply { setPadding(0, dp(1), 0, 0) }
        private val titles = column().apply {
            addView(name)
            addView(reason)
        }
        private val number = label(context, "", 13f, GRAY).apply {
            gravity = Gravity.END
            maxLines = 1
            fontFeatureSettings = "tnum"
        }
        private val steps = ((value.max - value.min) / value.step).roundToInt()
        private val reset = icon(R.drawable.arcsite_reality_panel_reset, 24f, TOUCH, BLUE, "Reset ${value.label}") {
            tuning.reset(value)
            change()
        }
        private val switch = if (!value.isSwitch) null else Toggle(context).apply {
            contentDescription = value.label
            setOnCheckedChangeListener { _, on -> if (on != tuning.isOn(value)) set(if (on) 1f else 0f) }
        }
        private val slider = if (value.isSwitch) null else slider().apply {
            max = steps
            contentDescription = value.label
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                    if (fromUser) set(value.min + progress * value.step)
                }
                override fun onStartTrackingTouch(bar: SeekBar) = Unit
                override fun onStopTrackingTouch(bar: SeekBar) = Unit
            })
        }

        init {
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(16), 0, dp(4), 0)
            if (slider != null) {
                addView(titles, LayoutParams(dp(112), WRAP))
                addView(slider, LayoutParams(0, dp(48), 1f))
                addView(number, LayoutParams(dp(66), WRAP))
            } else {
                addView(titles, LayoutParams(0, WRAP, 1f))
                addView(switch, LayoutParams(dp(61), dp(TOUCH)).apply { marginStart = dp(8) })
            }
            addView(reset, LayoutParams(dp(TOUCH), dp(TOUCH)).apply { marginStart = dp(8) })
        }

        private fun set(to: Float) {
            tuning[value] = to
            change()
        }

        fun refresh() {
            val now = tuning[value]
            val changed = tuning.isChanged(value)
            val hint = kit?.let { tuning.hint(value, it) }
            val usable = kit != null && hint == null
            name.setTextColor(if (changed) BLUE else INK)
            name.typeface = Typeface.create(Typeface.DEFAULT, if (changed) 600 else 400, false)
            reason.text = hint
            reason.shown = hint != null
            titles.alpha = if (usable) 1f else 0.55f
            number.text = value.text(now)
            number.alpha = if (usable) 1f else 0.45f
            reset.visibility = if (changed) VISIBLE else INVISIBLE
            switch?.isChecked = tuning.isOn(value)
            slider?.progress = ((now - value.min) / value.step).roundToInt()
            for (control in listOfNotNull(switch, slider)) {
                control.isEnabled = usable
                control.alpha = if (usable) 1f else 0.5f
            }
        }
    }

    // ---- size ----

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        val height = MeasureSpec.getSize(heightSpec)
        val free = MeasureSpec.getSize(widthSpec) - safe.left - safe.right
        val width = minOf(free, dp(560))
        val top = height - (height * SHARE).toInt()
        place(sheet, safe.left + (free - width) / 2, top, width, height - top)
        list.setPadding(0, 0, 0, safe.bottom + dp(8))
        // Below the buttons for closing and for the style.
        place(button, safe.left + dp(16), safe.top + dp(if (context.isTablet) 136 else 122), dp(TOUCH), dp(TOUCH))
        super.onMeasure(widthSpec, heightSpec)
    }

    // ---- parts ----

    private fun slider() = SeekBar(context).apply {
        val knob = Knob(resources.displayMetrics.density)
        val half = knob.intrinsicWidth / 2
        thumb = knob
        thumbOffset = half
        splitTrack = false
        background = null
        maxHeight = dp(6)
        progressDrawable = LayerDrawable(arrayOf(
            rounded(0xFFE5E5E5.toInt(), 3f),
            ClipDrawable(rounded(BLUE, 3f), Gravity.LEFT, ClipDrawable.HORIZONTAL),
        )).apply {
            setId(0, android.R.id.background)
            setId(1, android.R.id.progress)
            // The knob ends where the line does.
            for (i in 0..1) setLayerInset(i, -half, 0, -half, 0)
        }
        setPadding(dp(8) + half, 0, dp(8) + half, 0)
    }

    /** The white capsule of iOS's sliders and switches. */
    private class Knob(private val density: Float) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            setShadowLayer(4 * density, 0f, density, 0x33000000)
        }

        override fun getIntrinsicWidth() = (37 * density).roundToInt()
        override fun getIntrinsicHeight() = (24 * density).roundToInt()

        override fun draw(canvas: Canvas) = bounds.run {
            val radius = height() / 2f
            canvas.drawRoundRect(left.toFloat(), top.toFloat(), right.toFloat(), bottom.toFloat(), radius, radius, paint)
        }

        override fun setAlpha(alpha: Int) = Unit
        override fun setColorFilter(filter: ColorFilter?) = Unit
        @Deprecated("Still has to be there") override fun getOpacity() = PixelFormat.TRANSLUCENT
    }

    private class Toggle(context: Context) : CompoundButton(context) {
        private val knob = Knob(resources.displayMetrics.density)
        private val track = Paint(Paint.ANTI_ALIAS_FLAG)
        private var animator: ValueAnimator? = null

        /** Of the knob: 0 is off, 1 is on. */
        private var position = 0f

        init {
            isClickable = true
            isFocusable = true
        }

        override fun setChecked(checked: Boolean) {
            if (checked == isChecked) return
            super.setChecked(checked)
            animator?.cancel()
            animator = ValueAnimator.ofFloat(position, if (checked) 1f else 0f).apply {
                duration = 200
                addUpdateListener {
                    position = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
        }

        override fun onDraw(canvas: Canvas) {
            val top = (height - dp(28)) / 2
            track.color = ArgbEvaluator().evaluate(position, 0xFFC5C5C7.toInt(), BLUE) as Int
            canvas.drawRoundRect(0f, top.toFloat(), width.toFloat(), top + dp(28).toFloat(), dp(14).toFloat(), dp(14).toFloat(), track)
            val left = dp(2) + ((width - dp(4) - knob.intrinsicWidth) * position).toInt()
            knob.setBounds(left, top + dp(2), left + knob.intrinsicWidth, top + dp(2) + knob.intrinsicHeight)
            knob.draw(canvas)
        }

        /** Or the track would shine through the knob of a faint switch. */
        override fun hasOverlappingRendering() = true

        override fun getAccessibilityClassName(): CharSequence = Switch::class.java.name
    }

    private companion object {
        /** How much of the screen's height the sheet covers. */
        const val SHARE = 0.45f
        const val FAINT_BLUE = 0x59388AE8
    }
}
