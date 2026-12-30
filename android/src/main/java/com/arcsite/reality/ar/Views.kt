package com.arcsite.reality.ar

import android.animation.ObjectAnimator
import android.animation.StateListAnimator
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.View
import android.view.Window
import android.view.WindowInsets
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.TextView
import kotlin.math.roundToInt

// What the AR screen's views have in common. Sizes are the iOS points, 1 to 1.

internal const val BLUE = 0xFF388AE8.toInt()

internal fun View.dp(value: Float) = (value * resources.displayMetrics.density).roundToInt()
internal fun View.dp(value: Int) = dp(value.toFloat())

internal fun View.rounded(color: Int, radius: Float) = GradientDrawable().apply {
    setColor(color)
    cornerRadius = radius * resources.displayMetrics.density
}

/** [weight] 500 is iOS's medium, 600 its semibold. */
internal fun label(context: Context, text: String, size: Float, color: Int, weight: Int = 400) = TextView(context).apply {
    this.text = text
    textSize = size
    setTextColor(color)
    includeFontPadding = false
    if (weight != 400) typeface = Typeface.create(Typeface.DEFAULT, weight, false)
}

/** The iPad's layout, as iOS chooses it by the device and not by the window. */
internal val Context.isTablet get() = resources.configuration.smallestScreenWidthDp >= 600

internal var View.shown: Boolean
    get() = visibility == View.VISIBLE
    set(value) { visibility = if (value) View.VISIBLE else View.GONE }

/** What the system's bars and the camera cut off. */
internal fun WindowInsets.safeArea(): Rect {
    if (Build.VERSION.SDK_INT >= 30) {
        val safe = getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
        return Rect(safe.left, safe.top, safe.right, safe.bottom)
    }
    @Suppress("DEPRECATION") // The only way before Android 11.
    return Rect(systemWindowInsetLeft, systemWindowInsetTop, systemWindowInsetRight, systemWindowInsetBottom)
}

/** The camera picture lies behind the system's bars. As on iOS a phone on its side has no status bar; call it again after a turn. */
@Suppress("DEPRECATION")
internal fun Window.drawBehindBars() {
    addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS) // Or a dialog gets black bars.
    val onSide = context.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE && !context.isTablet
    setFlags(if (onSide) WindowManager.LayoutParams.FLAG_FULLSCREEN else 0, WindowManager.LayoutParams.FLAG_FULLSCREEN)
    statusBarColor = Color.TRANSPARENT
    navigationBarColor = Color.TRANSPARENT
    attributes = attributes.apply {
        layoutInDisplayCutoutMode =
            if (Build.VERSION.SDK_INT >= 30) WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            else WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
    }
    if (Build.VERSION.SDK_INT >= 30) {
        setDecorFitsSystemWindows(false)
    } else {
        decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
    }
}

/** A button that gets fainter while it is pressed, as on iOS. */
internal fun View.onTap(action: (View) -> Unit) {
    stateListAnimator = StateListAnimator().apply {
        addState(intArrayOf(android.R.attr.state_pressed), ObjectAnimator.ofFloat(null, View.ALPHA, 0.3f).setDuration(0))
        addState(intArrayOf(), ObjectAnimator.ofFloat(null, View.ALPHA, 1f).setDuration(200))
    }
    accessibilityDelegate = AsButton
    setOnClickListener(action)
}

/** For what lies behind a panel or a sheet: a tap beside that closes it. */
internal fun View.closesOnTap(close: () -> Unit) {
    contentDescription = "Close"
    setOnClickListener { close() }
}

/** Tells a screen reader that a text or a picture is a button. */
internal object AsButton : View.AccessibilityDelegate() {
    override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(host, info)
        info.className = Button::class.java.name
    }
}
