package com.arcsite.reality.demo

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import com.arcsite.reality.ar.ArFenceScreen
import com.arcsite.reality.fence.FenceOutput

/** The AR screen with plain buttons, figures and a log, to judge accuracy, anchors and stability. */
class FieldTestActivity : ArFenceScreen() {
    private lateinit var log: SessionLog
    private var fps = 0
    private var fpsStart = 0L
    private var fpsFrames = 0

    private lateinit var status: TextView
    private lateinit var addButton: Button
    private lateinit var gateButton: Button
    private lateinit var flipButton: Button
    private lateinit var widthButton: Button
    private lateinit var modeButton: Button
    private lateinit var styleButton: Button
    private lateinit var slider: SeekBar

    override fun onCreate(savedInstanceState: Bundle?) {
        log = SessionLog(this)
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        super.onDestroy()
        log.close()
    }

    override fun createControls(): View {
        val density = resources.displayMetrics.density
        fun button(label: String, action: () -> Unit) = Button(this).apply {
            text = label
            textSize = 12f
            minWidth = 0
            minimumWidth = 0
            setOnClickListener { action() }
        }
        fun row(vararg views: View) = LinearLayout(this).apply {
            gravity = Gravity.CENTER
            views.forEach { addView(it, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)) }
        }
        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            setBackgroundColor(0x99000000.toInt())
            textSize = 12f
            val pad = (8 * density).toInt()
            setPadding(pad, pad, pad, pad)
        }
        addButton = button("+", ::add).apply { textSize = 24f }
        gateButton = button("Gate", ::toggleGate)
        flipButton = button("Flip gate", ::flipHinge)
        widthButton = button("") { chooseGate((gateChoice + 1) % gateChoices.size) }
        modeButton = button("", ::nextAnchorMode)
        styleButton = button("") {}.apply { isEnabled = false } // Only says what is drawn.
        slider = SeekBar(this).apply {
            max = 1000
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(bar: SeekBar, value: Int, fromUser: Boolean) {
                    if (fromUser) slideGate(value / 1000f)
                }
                override fun onStartTrackingTouch(bar: SeekBar) = Unit
                override fun onStopTrackingTouch(bar: SeekBar) = Unit
            })
        }
        return LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            addView(status)
            addView(View(context), LinearLayout.LayoutParams(1, 0, 1f))
            addView(slider)
            addView(row(flipButton, widthButton))
            addView(row(button("Undo", ::undo), addButton, gateButton))
            addView(row(button("New run", ::newRun), button("Close path", ::closePath), button("Photo", ::photo)))
            addView(row(styleButton, modeButton))
            addView(row(button("30 panels", ::stressTest), button("Discard", ::finish), button("Finish", ::done)))
        }
    }

    override fun updateControls() {
        val adjusting = stage == Stage.ADJUST_GATE
        addButton.isEnabled = canAdd
        addButton.set(if (adjusting) "OK" else "+")
        gateButton.set(if (stage == Stage.POSTS) "Gate" else "Posts")
        gateButton.isEnabled = gateChoices.isNotEmpty()
        slider.visibility = if (adjusting) View.VISIBLE else View.GONE
        if (!slider.isPressed) slider.progress = (gateFraction * 1000).toInt()
        flipButton.visibility = slider.visibility
        widthButton.visibility = if (adjusting && gateChoices.size > 1) View.VISIBLE else View.GONE
        widthButton.set(gateChoices.getOrNull(gateChoice)?.label.orEmpty())
        styleButton.set(look?.kit?.styleId.orEmpty())
        modeButton.set("Anchor: ${anchorMode.label}")
    }

    private fun Button.set(label: String) {
        if (text.toString() != label) text = label
    }

    // ---- figures ----

    override val isLogging get() = true
    override val postsLostMessage = "Some posts are lost for good. Undo them or change the anchor mode."

    override fun log(event: String, vararg fields: Pair<String, Any?>) =
        if (event == "resume") log.write(event, *fields, "openFiles" to SessionLog.openFiles()) else log.write(event, *fields)

    override fun length(meters: Float) = "%.2f m (%.1f ft)".format(meters, meters / 0.3048f)

    override fun onFrameDrawn() {
        fpsFrames++
    }

    override fun updateStatus(message: String, frameTimeNanos: Long) {
        fps = (fpsFrames * 1e9 / (frameTimeNanos - fpsStart).coerceAtLeast(1)).toInt()
        fpsStart = frameTimeNanos
        fpsFrames = 0
        val second = frameTimeNanos / 1_000_000_000L
        if (cameraTracking && second % 2 == 0L && document.posts.isNotEmpty()) logPosts("sample")
        if (second % 10 == 0L) {
            log.write("stats", "fps" to fps, "openFiles" to SessionLog.openFiles(), "nativeMb" to SessionLog.nativeHeapMb())
        }
        val lines = arrayListOf(message)
        reticle?.takeIf { stage == Stage.POSTS }?.let { hit ->
            lines += "${hit.source}, ${"%.1f".format(hit.distance)} m away" +
                aimLength?.let { "  |  ${length(it)} from last post" }.orEmpty()
        }
        if (sectionLengths.isNotEmpty()) lines += "Sections: " + sectionLengths.takeLast(6).joinToString { length(it) }
        lines += "$fps fps, ${SessionLog.openFiles()} files, ${SessionLog.nativeHeapMb()} MB"
        status.text = lines.joinToString("\n")
    }

    override fun deliver(output: FenceOutput, result: Intent) {
        super.deliver(output, result)
        log.write("output", "raw" to output.toJson(), "regularized" to output.regularized().toJson())
    }
}
