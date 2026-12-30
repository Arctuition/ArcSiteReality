package com.arcsite.reality.ar

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Rect
import android.graphics.drawable.ClipDrawable
import android.graphics.drawable.LayerDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.Space
import android.widget.TextView
import com.arcsite.reality.R
import com.arcsite.reality.ar.Dialogs.Button
import com.arcsite.reality.ar.Dialogs.Role
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

/**
 * The buttons of the app's AR screen, laid out as on iOS: ARFenceView.swift. Knows nothing of AR: it shows a [State] and
 * reports taps to [Actions].
 */
@SuppressLint("ViewConstructor", "SetTextI18n")
class FenceControls(context: Context, private val actions: Actions) : FrameLayout(context) {
    interface Actions {
        fun close()
        fun finish()
        fun undo()
        fun photo()

        /** The photos taken so far. */
        fun openPhotos()

        /** A post or a gate. */
        fun add()
        fun gate()

        /** Another style, colour, height or gate width for the whole fence. */
        fun style()

        /** Back to the posts without a gate. */
        fun leaveGate()
        fun slideGate(fraction: Float)

        /** The gate stays where it is. */
        fun confirmGate()
        fun newRun()
        fun closePath()
    }

    enum class Mode { POSTS, PICK_GATE, ADJUST_GATE }

    data class State(
        val mode: Mode = Mode.POSTS,
        /** A distance, or what is wrong; null takes the box away. */
        val message: String? = null,
        val canAdd: Boolean = false,
        val canUndo: Boolean = false,
        /** In the run being placed. */
        val openPosts: Int = 0,
        val hasSections: Boolean = false,
        val hasStyles: Boolean = false,
        val hasGates: Boolean = false,
        val hasPhotos: Boolean = false,
        val photoCount: Int = 0,
        val lastPhoto: File? = null,
        /** Where the gate stands along its section, 0 to 1, from the user's left. */
        val gateFraction: Float = 0f,
        val gateSlides: Boolean = true,
        /** From the gate to the posts on the user's left and right. */
        val gateLeft: String = "",
        val gateRight: String = "",
    )

    private var state = State()
    private var sliding = false
    private var tablet = context.isTablet

    private val tips = Tips()

    /** False while something else lies where the lower buttons are. */
    var hasButtons = true
        set(value) {
            field = value
            refresh()
        }

    // ---- top ----

    val close = iconButton(R.drawable.arcsite_reality_close, "Close", 44, SEE_THROUGH, 8f) {
        if (state.mode == Mode.POSTS) actions.close() else actions.leaveGate()
    }
    private val style = iconButton(R.drawable.arcsite_reality_style, "Fence style", 44, SEE_THROUGH, 8f) { actions.style() }
    private val finishText = label(context, "Finish", 17f, INK).apply {
        gravity = Gravity.CENTER
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO // The button says it.
    }
    private val finish = LinearLayout(context).apply {
        gravity = Gravity.CENTER
        minimumHeight = dp(44)
        setPadding(dp(16), 0, dp(16), 0)
        background = rounded(OPAQUE, 8f)
        contentDescription = "Finish"
        addView(finishText)
        addView(ImageView(context).apply {
            setImageResource(R.drawable.arcsite_reality_done)
            imageTintList = ColorStateList.valueOf(INK)
            scaleType = ImageView.ScaleType.CENTER
        }, LinearLayout.LayoutParams(dp(17), WRAP).apply { marginStart = dp(4) })
        onTap { actions.finish() }
    }
    private val title = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        for ((text, color) in listOf("ArcSite" to 0xBFFFFFFF.toInt(), "AR Fence" to Color.WHITE)) {
            addView(label(context, text, 13f, color, 600).apply {
                setShadowLayer(dp(3).toFloat(), 0f, dp(1).toFloat(), 0x73000000)
                gravity = Gravity.CENTER
                maxLines = 1
            })
        }
    }
    private val message = label(context, "", 17f, 0x96FFFFFF.toInt(), 500).apply {
        gravity = Gravity.CENTER
        background = rounded(0x66000000, 14f)
        minHeight = dp(52.3f)
        setPadding(dp(16), dp(16), dp(16), dp(16))
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_NONE // The distance changes all the time.
    }

    // ---- bottom, or right on a tablet ----

    private val undo = iconButton(R.drawable.arcsite_reality_undo, "Undo", 48) { actions.undo() }
    private val more = iconButton(R.drawable.arcsite_reality_more, "More", 48) { openMenu() }
    private val add = iconButton(R.drawable.arcsite_reality_add, "Add", 72, OPAQUE) {
        if (state.mode == Mode.POSTS) when (state.openPosts) {
            0 -> done(Tip.ADD_POST)
            1 -> done(Tip.ADD_ANOTHER_POST)
        }
        actions.add()
    }
    private val gate = iconButton(R.drawable.arcsite_reality_gate, "Gate", 48, enabled = Color.BLACK) {
        done(Tip.PLACE_GATE)
        actions.gate()
    }
    private val photo = iconButton(R.drawable.arcsite_reality_camera, "Take photo", 48) {
        done(Tip.TAKE_PHOTO)
        actions.photo()
    }
    private val buttons = LinearLayout(context)

    private val thumbnail = Thumbnail()
    private val buttonTip = TipView()
    private val photoTip = TipView()
    private val gatePanel = GatePanel()

    init {
        clipToPadding = false
        arrange()
        refresh()
    }

    /** Phones have the buttons in a row at the bottom, tablets in a column on the right with the photo button in the corner. */
    private fun arrange() {
        removeAllViews()
        buttons.removeAllViews()
        val top = if (tablet) 16 else 2
        addView(title, at(Gravity.TOP or Gravity.CENTER_HORIZONTAL, top = top))
        addView(message, at(Gravity.TOP or Gravity.CENTER_HORIZONTAL, top = if (tablet) 58 else 60))
        addView(close, at(Gravity.TOP or Gravity.START, 16, top, width = 44, height = 44))
        addView(style, at(Gravity.TOP or Gravity.START, 16, top + 60, width = 44, height = 44))
        finishText.minWidth = if (tablet) dp(104) else 0
        addView(finish, at(Gravity.TOP or Gravity.END, 16, top))
        buttons.orientation = if (tablet) LinearLayout.VERTICAL else LinearLayout.HORIZONTAL
        buttons.gravity = Gravity.CENTER
        if (tablet) {
            buttons.addView(Space(context), LinearLayout.LayoutParams(dp(48), dp(48)))
            for (button in listOf(more, add, gate, undo)) {
                val size = dp(if (button === add) 72 else 48)
                buttons.addView(button, LinearLayout.LayoutParams(size, size).apply { topMargin = dp(32) })
            }
            addView(buttons, at(Gravity.END or Gravity.CENTER_VERTICAL, 37))
            addView(photo, at(Gravity.END or Gravity.BOTTOM, 49, 55, width = 48, height = 48))
        } else {
            for (button in listOf(undo, more, add, gate, photo)) {
                if (button !== undo) buttons.addView(Space(context), LinearLayout.LayoutParams(0, 0, 1f))
                val size = dp(if (button === add) 72 else 48)
                buttons.addView(button, LinearLayout.LayoutParams(size, size))
            }
            addView(buttons, at(Gravity.BOTTOM, 24, width = MATCH))
        }
        addView(thumbnail, LayoutParams(dp(54), dp(36)))
        for (tip in listOf(buttonTip, photoTip)) {
            tip.arrow.setImageResource(if (tablet) R.drawable.arcsite_reality_tip_right else R.drawable.arcsite_reality_tip_down)
            addView(tip.text, LayoutParams(WRAP, WRAP))
            addView(tip.arrow, LayoutParams(WRAP, WRAP))
        }
        addView(gatePanel, at(Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL, bottom = if (tablet) 31 else 23, width = MATCH))
        gatePanel.arrange()
    }

    /** Margins and sizes in dp. [vertical] is the distance to the edge that [gravity] names. */
    private fun at(gravity: Int, side: Int = 0, vertical: Int = 0, top: Int = vertical, bottom: Int = vertical, width: Int = WRAP, height: Int = WRAP) =
        LayoutParams(if (width > 0) dp(width) else width, if (height > 0) dp(height) else height, gravity)
            .apply { setMargins(dp(side), dp(top), dp(side), dp(bottom)) }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (tablet == context.isTablet) return
        tablet = context.isTablet // A folding phone was opened or closed.
        arrange()
        refresh()
    }

    override fun onApplyWindowInsets(insets: WindowInsets): WindowInsets {
        val safe = insets.safeArea()
        setPadding(safe.left, safe.top, safe.right, safe.bottom)
        return insets
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        val width = MeasureSpec.getSize(widthSpec) - paddingLeft - paddingRight
        message.maxWidth = width - dp(2 * 72) // Free of the buttons on the left.
        gatePanel.layoutParams.width = minOf(width - dp(if (tablet) 128 else 32), dp(760)) + dp(2)
        super.onMeasure(widthSpec, heightSpec)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        buttonTip.place(if (state.openPosts == 2) gate else add, 8)
        photoTip.place(photo, 12)
        // Beside the photo button, or beside its tip.
        val next = if (photoTip.text.shown) frame(photoTip.text).apply { union(frame(photoTip.arrow)) } else frame(photo)
        val gap = dp(12)
        val (w, h) = thumbnail.measuredWidth to thumbnail.measuredHeight
        if (tablet) {
            val y = frame(photo).centerY() - h / 2
            thumbnail.layout(next.left - gap - w, y, next.left - gap, y + h)
        } else {
            val x = frame(photo).centerX() - w / 2
            thumbnail.layout(x, next.top - gap - h, x + w, next.top - gap)
        }
    }

    private fun frame(view: View) = Rect(0, 0, view.width, view.height).also { offsetDescendantRectToMyCoords(view, it) }

    // ---- state ----

    fun show(next: State) {
        if (next == state) return
        state = next
        refresh()
    }

    private fun refresh() {
        val posts = state.mode == Mode.POSTS
        val placing = posts && hasButtons
        close.shown = state.mode != Mode.ADJUST_GATE
        val closeName = if (posts) "Close" else "Back"
        if (close.contentDescription != closeName) {
            close.contentDescription = closeName
            close.setImageResource(if (posts) R.drawable.arcsite_reality_close else R.drawable.arcsite_reality_back)
        }
        style.shown = posts && state.hasStyles
        finish.shown = posts
        message.shown = state.message != null
        message.set(state.message.orEmpty())
        message.minWidth = if (posts) dp(104) else 0

        // Those that are not there keep their place, so that the add button stays in the middle.
        undo.offered = placing
        undo.isEnabled = state.canUndo
        more.offered = placing
        more.isEnabled = state.openPosts >= 2
        add.offered = placing || state.mode == Mode.PICK_GATE
        add.isEnabled = state.canAdd
        gate.offered = placing && state.hasGates
        gate.isEnabled = state.hasSections
        photo.offered = placing && state.hasPhotos
        thumbnail.shown = placing && state.photoCount > 0
        thumbnail.show(state.lastPhoto, state.photoCount)
        gatePanel.shown = state.mode == Mode.ADJUST_GATE
        if (gatePanel.shown) gatePanel.show(state)
        refreshTips(placing)
    }

    private fun refreshTips(placing: Boolean) {
        buttonTip.show(if (placing) tips.forButtons(state.openPosts, state.hasGates && state.hasSections) else null)
        photoTip.show(if (placing && state.hasPhotos) tips.forPhoto(state.openPosts) else null)
    }

    private fun done(tip: Tip) {
        tips.done(tip)
        refreshTips(state.mode == Mode.POSTS && hasButtons)
    }

    private fun openMenu() {
        val items = ArrayList<Button>()
        if (state.openPosts >= 2) items += Button("Start a New Fence Run") { actions.newRun() }
        if (state.openPosts >= 3) items += Button("Close Path") { actions.closePath() }
        Dialogs.sheet(context, null, null, *items.toTypedArray(), Button("Cancel", Role.CANCEL), anchor = more)
    }

    // ---- parts ----

    /** Like [shown], but the place stays empty. */
    private var View.offered: Boolean
        get() = visibility == View.VISIBLE
        set(value) { visibility = if (value) View.VISIBLE else View.INVISIBLE }

    /** Setting the same text again would lay the screen out again. */
    private fun TextView.set(next: String) {
        if (text.toString() != next) text = next
    }

    private fun iconButton(
        icon: Int, name: String, size: Int, color: Int = SEE_THROUGH, radius: Float = size / 2f, enabled: Int = 0x8C000000.toInt(), action: () -> Unit,
    ) = ImageView(context).apply {
        setImageResource(icon)
        scaleType = ImageView.ScaleType.CENTER
        imageTintList = ColorStateList(arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()), intArrayOf(0x26000000, enabled))
        background = rounded(color, radius)
        contentDescription = name
        onTap { action() }
    }

    /** One tip with its arrow. It points at a button from above, or from the left on a tablet. */
    private inner class TipView {
        val text: TextView = label(context, "", 13f, Color.WHITE).apply {
            maxLines = 1
            background = rounded(SHADE, 4f)
            setPadding(dp(8), dp(4), dp(8), dp(4))
            shown = false
        }
        val arrow = ImageView(context).apply {
            imageTintList = ColorStateList.valueOf(SHADE)
            shown = false
        }

        fun show(tip: Tip?) {
            text.shown = tip != null
            arrow.shown = tip != null
            tip?.let { text.set(it.text) }
        }

        fun place(button: View, gap: Int) {
            val target = frame(button)
            val (w, h) = text.measuredWidth to text.measuredHeight
            val (aw, ah) = arrow.measuredWidth to arrow.measuredHeight
            if (tablet) {
                val right = target.left - dp(gap)
                arrow.layout(right - aw, target.centerY() - ah / 2, right, target.centerY() - ah / 2 + ah)
                text.layout(arrow.left - w, target.centerY() - h / 2, arrow.left, target.centerY() - h / 2 + h)
            } else {
                val bottom = target.top - dp(gap)
                arrow.layout(target.centerX() - aw / 2, bottom - ah, target.centerX() - aw / 2 + aw, bottom)
                val x = minOf(target.centerX() - w / 2, width - paddingRight - dp(4) - w) // Large letters need the room.
                text.layout(x, arrow.top - h, x + w, arrow.top)
            }
        }
    }

    /** The last photo and how many there are. */
    private inner class Thumbnail : FrameLayout(context) {
        private var file: File? = null
        private val picture = ImageView(context).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = rounded(SHADE, 4f)
            outlineProvider = ViewOutlineProvider.BACKGROUND
            clipToOutline = true
        }
        private val count = label(context, "", 13f, Color.WHITE, 700).apply {
            gravity = Gravity.CENTER
            minWidth = dp(22)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            background = rounded(0x4D000000, 4f)
        }

        init {
            addView(picture)
            addView(View(context).apply {
                background = rounded(Color.TRANSPARENT, 4f).apply { setStroke(dp(1.5f), Color.WHITE) }
            })
            addView(count, LayoutParams(WRAP, dp(22), Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(4), dp(3)) })
            onTap { actions.openPhotos() }
        }

        fun show(next: File?, number: Int) {
            count.set("$number")
            contentDescription = if (number == 1) "1 photo" else "$number photos"
            if (next == file) return
            file = next
            picture.setImageDrawable(null)
            if (next == null) return
            thread {
                val bitmap = small(next)
                post { if (file == next) picture.setImageBitmap(bitmap) }
            }
        }

        private fun small(file: File): Bitmap? = try {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
                decoder.setTargetSampleSize((minOf(info.size.width, info.size.height) / dp(54)).coerceAtLeast(1))
            }
        } catch (e: IOException) {
            null
        }
    }

    /** Moves the gate along its section. */
    private inner class GatePanel : LinearLayout(context) {
        private val text = label(context, "Move the slider to adjust the position of the gate.", 15f, Color.WHITE).apply {
            gravity = Gravity.CENTER
            maxLines = 3 // With large letters.
        }
        private val slider = SeekBar(context).apply {
            max = STEPS
            contentDescription = "Position of the gate"
            progressDrawable = LayerDrawable(arrayOf(
                rounded(0x1A000000, 3f),
                ClipDrawable(rounded(BLUE, 3f), Gravity.START, ClipDrawable.HORIZONTAL),
            )).apply {
                setId(0, android.R.id.background)
                setId(1, android.R.id.progress)
            }
            maxHeight = dp(6)
            minHeight = dp(6)
            thumb = rounded(Color.WHITE, 12f).apply { setSize(dp(37), dp(24)) }
            thumbOffset = 0
            splitTrack = false
            background = null
            setPadding(0, 0, 0, 0)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(bar: SeekBar, value: Int, fromUser: Boolean) {
                    if (fromUser) actions.slideGate(value / STEPS.toFloat())
                }
                override fun onStartTrackingTouch(bar: SeekBar) { sliding = true }
                override fun onStopTrackingTouch(bar: SeekBar) { sliding = false }
            })
        }
        private val leftGap = distance()
        private val rightGap = distance().apply { gravity = Gravity.END }
        private val distances = LinearLayout(context).apply {
            addView(leftGap, LayoutParams(0, WRAP, 1f))
            addView(rightGap, LayoutParams(0, WRAP, 1f).apply { marginStart = dp(16) })
        }
        private val column = LinearLayout(context).apply {
            orientation = VERTICAL
            addView(text)
            addView(slider)
            addView(distances)
        }
        private val line = View(context).apply { setBackgroundColor(0x14FFFFFF) }
        private val ok = label(context, "OK", 17f, Color.WHITE).apply {
            gravity = Gravity.CENTER
            background = rounded(BLUE, 8f)
            onTap {
                tips.gateConfirmed()
                actions.confirmGate()
            }
        }

        init {
            gravity = Gravity.CENTER_VERTICAL
            isClickable = true
            setPadding(dp(1), dp(1), dp(1), dp(1)) // On iOS half of the border lies outside.
            addView(column)
            addView(line)
            addView(ok)
        }

        fun arrange() {
            background = rounded(0xB8000000.toInt(), if (tablet) 30f else 24f).apply { setStroke(dp(2), 0x73388AE8) }
            for (label in listOf(text, leftGap, rightGap)) label.textSize = if (tablet) 20f else 15f
            val gap = dp(if (tablet) 16 else 12)
            val side = dp(if (tablet) 48 else 20)
            val high = dp(if (tablet) 24 else 18)
            column.setPadding(0, high, 0, high)
            column.layoutParams = LayoutParams(0, WRAP, 1f)
            text.layoutParams = LayoutParams(MATCH, WRAP).apply { setMargins(dp(4), 0, dp(4), 0) }
            slider.layoutParams = LayoutParams(MATCH, dp(44)).apply { setMargins(side, gap, side, gap) }
            distances.layoutParams = LayoutParams(MATCH, WRAP).apply { setMargins(side, 0, side, 0) }
            line.layoutParams = LayoutParams(dp(1), dp(if (tablet) 140 else 112))
            ok.layoutParams = LayoutParams(dp(if (tablet) 128 else 96), dp(if (tablet) 52 else 44)).apply {
                val room = dp(if (tablet) 16 else 12)
                setMargins(room, 0, room, 0)
            }
        }

        fun show(state: State) {
            slider.isEnabled = state.gateSlides
            slider.thumb.alpha = if (state.gateSlides) 255 else 128
            if (!sliding) slider.progress = (state.gateFraction * STEPS).toInt()
            leftGap.set(state.gateLeft)
            rightGap.set(state.gateRight)
        }

        private fun distance() = label(context, "", 15f, Color.WHITE).apply {
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
    }

    private companion object {
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
        const val STEPS = 1000

        /** White over iOS's blurred background, without the blur. */
        const val SEE_THROUGH = 0x8AF1F1F1.toInt()
        const val OPAQUE = 0xFFF0F0F0.toInt()
        const val SHADE = 0x99000000.toInt()
        const val INK = 0xFF333333.toInt()
    }
}
