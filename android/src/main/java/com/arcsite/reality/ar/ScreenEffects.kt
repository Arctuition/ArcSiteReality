package com.arcsite.reality.ar

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** A short message in the lower part of the screen, over everything else. */
@SuppressLint("ViewConstructor")
class MessageView(context: Context) : FrameLayout(context) {
    private val text = label(context, "", 15f, Color.WHITE).apply {
        gravity = Gravity.CENTER
        background = rounded(0xE61A1A1A.toInt(), 12f)
        setPadding(dp(16), dp(10), dp(16), dp(10))
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        alpha = 0f
    }

    init {
        addView(text, LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL))
    }

    override fun onApplyWindowInsets(insets: WindowInsets): WindowInsets {
        val safe = insets.safeArea()
        setPadding(safe.left + dp(24), 0, safe.right + dp(24), safe.bottom + dp(120))
        return insets
    }

    // Not a delay of the animation: that is none where the user has turned animations off.
    private val hide = Runnable { text.animate().alpha(0f).setDuration(300).start() }

    fun show(message: String) {
        text.text = message
        text.animate().alpha(1f).setDuration(200).start()
        removeCallbacks(hide)
        postDelayed(hide, 2200)
    }
}

/** What the user sees of taking a photo: a white flash, then the photo shrinks away into the corner of its button. */
@SuppressLint("ViewConstructor")
class PhotoEffect(context: Context) : FrameLayout(context) {
    private val picture = ImageView(context).apply {
        scaleType = ImageView.ScaleType.CENTER_CROP
        shown = false
    }
    private val white = View(context).apply {
        setBackgroundColor(Color.WHITE)
        alpha = 0f
    }

    init {
        addView(picture)
        addView(white)
    }

    fun flash() {
        white.animate().alpha(1f).setDuration(80).setInterpolator(DecelerateInterpolator()).withEndAction {
            white.animate().alpha(0f).setDuration(120).setInterpolator(AccelerateInterpolator()).start()
        }.start()
    }

    fun shrink(photo: Bitmap) {
        picture.animate().cancel()
        picture.setImageBitmap(photo)
        picture.scaleX = 1f
        picture.scaleY = 1f
        picture.alpha = 1f
        picture.pivotX = width.toFloat()
        picture.pivotY = height.toFloat()
        picture.shown = true
        picture.animate().scaleX(0.2f).scaleY(0.2f).alpha(0f).setStartDelay(250).setDuration(250)
            .setInterpolator(AccelerateDecelerateInterpolator()).withEndAction {
                picture.shown = false
                picture.setImageDrawable(null)
            }.start()
    }
}

/** Asks to move the phone while ARCore does not know yet where it is: a phone that swings to and fro over the ground. */
@SuppressLint("ViewConstructor")
class CoachingView(context: Context) : View(context) {
    private val density = resources.displayMetrics.density
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        color = Color.WHITE
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val words = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textAlign = Paint.Align.CENTER
        typeface = Typeface.create(Typeface.DEFAULT, 600, false)
        setShadowLayer(3 * density, 0f, density, 0x73000000)
    }
    private var showing = false
    private var swing = 0f // -1 to 1.
    private val motion = ValueAnimator.ofFloat(0f, 2 * PI.toFloat()).apply {
        duration = 3200
        repeatCount = ValueAnimator.INFINITE
        interpolator = null
        addUpdateListener {
            swing = sin(it.animatedValue as Float)
            invalidate()
        }
    }

    init {
        contentDescription = TEXT
        setBackgroundColor(0x40000000)
    }

    fun show(show: Boolean) {
        if (show == showing) return
        showing = show
        if (show) motion.start() else motion.cancel()
        if (show) shown = true
        animate().alpha(if (show) 1f else 0f).setDuration(300).withEndAction { if (!show) shown = false }.start()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        motion.cancel()
    }

    override fun onDraw(canvas: Canvas) {
        val middle = minOf(height / 2f, height - 260 * density) // Above the buttons on a phone on its side.
        canvas.save()
        canvas.translate(width / 2f, middle)
        canvas.scale(density, density)
        ground(canvas)
        phone(canvas)
        canvas.restore()
        words.textSize = 20 * resources.configuration.fontScale * density
        canvas.drawText(TEXT, width / 2f, middle + 78 * density + words.textSize, words)
    }

    /** Rings of dots that lie flat and fade outwards. */
    private fun ground(canvas: Canvas) {
        for (ring in 1..4) {
            fill.color = Color.argb(230 - ring * 42, 255, 255, 255)
            val count = ring * 8
            for (i in 0 until count) {
                val angle = 2 * PI.toFloat() * i / count
                canvas.drawCircle(cos(angle) * ring * 22, 44 + sin(angle) * ring * 7, 1.6f, fill)
            }
        }
    }

    private fun phone(canvas: Canvas) {
        canvas.save()
        canvas.translate(swing * 46, -18 + swing * swing * 7)
        canvas.rotate(swing * 14)
        val body = RectF(-19f, -38f, 19f, 38f)
        fill.color = 0x59000000
        canvas.drawRoundRect(body, 7f, 7f, fill)
        line.strokeWidth = 2.5f
        canvas.drawRoundRect(body, 7f, 7f, line)
        line.strokeWidth = 2f
        canvas.drawLine(-5f, -32f, 5f, -32f, line)
        canvas.restore()
    }

    private companion object {
        const val TEXT = "Move your phone to start"
    }
}
