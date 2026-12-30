package com.arcsite.reality.ar

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Space
import com.arcsite.reality.R
import com.arcsite.reality.ar.Dialogs.Role
import java.io.File
import kotlin.math.roundToInt

/** The photos that were taken: all of them on a sheet, and one of them large. It lies over everything else. */
@SuppressLint("ViewConstructor")
class PhotoPanel(context: Context, private val actions: Actions) : Panel(context) {
    data class Photo(val id: String, val file: File)

    interface Actions {
        /** The panel shows it until [show] is called without it. */
        fun delete(photo: Photo)
        fun save(photos: List<Photo>)
        fun share(photos: List<Photo>)
    }

    val isOpen get() = galleryOpen || enlarged.photo != null
    private var galleryOpen = false
    private var photos = emptyList<Photo>()
    private val pictures = PictureLoader { File(it).inputStream() }

    private val title = label(context, "Photo Gallery", 17f, INK, 600)
    private val header = FrameLayout(context).apply {
        addView(icon(R.drawable.arcsite_reality_panel_save, "Save all photos") { saveAll() }, LayoutParams(dp(TOUCH), dp(32), Gravity.START))
        addView(title, LayoutParams(WRAP, WRAP, Gravity.CENTER))
        addView(
            icon(R.drawable.arcsite_reality_panel_share, "Share all photos") { actions.share(photos) },
            LayoutParams(dp(TOUCH), dp(32), Gravity.END),
        )
    }
    private val grabber = View(context).apply { background = rounded(0x4D424242, 2.5f) }
    private val grid = Grid(context, dp(12)) { 2 }
    private val sheet = sheet(SHEET).apply {
        addView(grabber, LinearLayout.LayoutParams(dp(36), dp(5)).apply {
            gravity = Gravity.CENTER_HORIZONTAL
            setMargins(0, dp(8), 0, dp(12))
        })
        addView(header, LinearLayout.LayoutParams(MATCH, WRAP).apply { setMargins(dp(24), 0, dp(24), dp(6)) })
        addView(ScrollView(context).apply {
            isVerticalScrollBarEnabled = false
            addView(grid)
        }, LinearLayout.LayoutParams(MATCH, 0, 1f))
    }
    private val arrow = arrow(SHEET).apply { rotation = -90f }
    private val gallery = FrameLayout(context).apply {
        visibility = View.GONE
        accessibilityPaneTitle = "Photo Gallery"
        closesOnTap(::closeGallery)
        addView(sheet)
        addView(arrow)
    }
    private val enlarged = Enlarged()

    init {
        addView(gallery)
        addView(enlarged)
    }

    // ---- opening and closing ----

    fun show(photos: List<Photo>) {
        if (photos == this.photos) return
        this.photos = photos
        grid.removeAllViews()
        photos.forEach { grid.addView(Card(it)) }
        enlarged.show(photos.find { it.id == enlarged.photo?.id })
        if (photos.isEmpty()) closeGallery()
    }

    fun open() {
        if (photos.isEmpty()) return
        galleryOpen = true
        fade(gallery, true)
    }

    /** Only the enlarged photo when there is one. Whether there was anything to close. */
    fun close(): Boolean {
        if (!isOpen) return false
        if (enlarged.photo != null) enlarged.show(null) else closeGallery()
        return true
    }

    private fun closeGallery() {
        galleryOpen = false
        fade(gallery, false)
    }

    private fun enlarge(photo: Photo) {
        if (context.isTablet) closeGallery()
        enlarged.show(photo)
    }

    override fun dispatchTouchEvent(event: MotionEvent) = isOpen && super.dispatchTouchEvent(event)

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        pictures.close()
    }

    // ---- size ----

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        val width = MeasureSpec.getSize(widthSpec)
        val height = MeasureSpec.getSize(heightSpec)
        val free = height - safe.top - safe.bottom
        val tablet = context.isTablet
        gallery.setBackgroundColor(if (tablet) Color.TRANSPARENT else DIM)
        if (tablet) {
            // Above the thumbnail beside the photo button.
            val bottom = height - safe.bottom - dp(110)
            val sheetHeight = minOf(dp(520), bottom - safe.top)
            place(sheet, width - safe.right - dp(8 + 420), bottom - sheetHeight, dp(420), sheetHeight)
            place(
                arrow, width - safe.right - dp(136) - dp(ARROW) / 2, bottom + (dp(ARROW) - dp(ARROW_BASE)) / 2, dp(ARROW), dp(ARROW_BASE),
            )
        } else {
            val sheetHeight = (free * 0.6f).toInt() + safe.bottom
            place(sheet, safe.left, height - sheetHeight, width - safe.left - safe.right, sheetHeight)
        }
        shape(sheet, popover = tablet)
        arrow.shown = tablet
        grabber.shown = !tablet
        title.typeface = Typeface.create(Typeface.DEFAULT, if (tablet) 800 else 600, false)
        header.setPadding(0, if (tablet) dp(16) else 0, 0, 0)
        grid.setPadding(dp(24), dp(16), dp(24), if (tablet) dp(20) else dp(28) + safe.bottom)
        super.onMeasure(widthSpec, heightSpec)
    }

    // ---- what the buttons do ----

    private fun saveAll() = Dialogs.alert(
        context, "Save all photos?", "All photos will be saved to the Photos app on this device.",
        Dialogs.Button("Cancel", Role.CANCEL), Dialogs.Button("Save") { actions.save(photos) },
    )

    private fun askToDelete(photo: Photo, button: View) = Dialogs.sheet(
        context, "Delete this photo?", "It will be removed from the gallery and won't be exported.",
        Dialogs.Button("Delete", Role.DESTRUCTIVE) { delete(photo) }, Dialogs.Button("Cancel", Role.CANCEL),
        anchor = button,
    )

    private fun delete(photo: Photo) {
        if (enlarged.photo == photo) {
            val index = photos.indexOf(photo)
            enlarged.show(photos.getOrNull(index + 1) ?: photos.getOrNull(index - 1))
        }
        actions.delete(photo)
    }

    // ---- parts ----

    private fun icon(image: Int, text: String, action: (View) -> Unit) = icon(image, 24f, TOUCH, BLUE, text, action).apply {
        setPadding(dp(10), dp(4), dp(10), dp(4))
    }

    /** White, on a [color]ed disc of [box]. */
    private fun disc(image: Int, size: Float, box: Int, color: Int, text: String, action: (View) -> Unit) =
        icon(image, size, box, Color.WHITE, text, action).apply { background = round(color) }

    private inner class Card(photo: Photo) : FrameLayout(context) {
        init {
            contentDescription = "Photo"
            background = rounded(Color.WHITE, 12f)
            clipToOutline = true
            foreground = GradientDrawable().apply {
                cornerRadius = dp(12).toFloat()
                setStroke(dp(1), 0x1A000000)
            }
            addView(PictureView(context, pictures).apply { show(photo.file.path) })
            fun add(button: ImageView, gravity: Int) =
                addView(button, LayoutParams(dp(30), dp(30), gravity).apply { setMargins(dp(8), dp(8), dp(8), dp(8)) })
            add(disc(R.drawable.arcsite_reality_panel_share, 19.8f, 30, SHADE, "Share") { actions.share(listOf(photo)) }, Gravity.TOP or Gravity.END)
            add(disc(R.drawable.arcsite_reality_panel_save, 19.8f, 30, SHADE, "Save") { actions.save(listOf(photo)) }, Gravity.BOTTOM or Gravity.END)
            add(disc(R.drawable.arcsite_reality_panel_trash, 16.8f, 30, RED, "Delete") { askToDelete(photo, it) }, Gravity.BOTTOM or Gravity.START)
            setOnClickListener { enlarge(photo) }
        }

        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            val height = (MeasureSpec.getSize(widthSpec) / 1.33f).roundToInt()
            super.onMeasure(widthSpec, MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY))
        }
    }

    /** One photo as large as the screen, with buttons to go to the others. */
    private inner class Enlarged : FrameLayout(context) {
        var photo: Photo? = null
            private set
        private var ratio = 1f

        private val picture = PictureView(context, pictures)
        private val previous = page("Previous photo", -1).apply { scaleX = -1f }
        private val next = page("Next photo", 1)
        private val frame = FrameLayout(context).apply {
            background = rounded(Color.BLACK, 14f)
            clipToOutline = true
            isClickable = true // Only a tap beside the photo closes it.
            addView(picture)
            fun add(button: View, gravity: Int, x: Int, y: Int) =
                addView(button, LayoutParams(WRAP, WRAP, gravity).apply { setMargins(dp(x), dp(y), dp(x), dp(y)) })
            add(previous, Gravity.CENTER_VERTICAL or Gravity.START, 18, 0)
            add(next, Gravity.CENTER_VERTICAL or Gravity.END, 18, 0)
            add(disc(R.drawable.arcsite_reality_panel_close, 24f, TOUCH, 0xD98E8E93.toInt(), "Close") { show(null) }, Gravity.TOP or Gravity.END, 16, 16)
            add(LinearLayout(context).apply {
                fun gap() = addView(Space(context), LinearLayout.LayoutParams(dp(20), 0, 1f)) // Less on a narrow photo.
                addView(disc(R.drawable.arcsite_reality_panel_trash, 24f, TOUCH, RED, "Delete") { button -> photo?.let { askToDelete(it, button) } })
                gap()
                addView(disc(R.drawable.arcsite_reality_panel_save, 28.2f, TOUCH, DARK, "Save") { photo?.let { actions.save(listOf(it)) } })
                gap()
                addView(disc(R.drawable.arcsite_reality_panel_share, 28.2f, TOUCH, DARK, "Share") { photo?.let { actions.share(listOf(it)) } })
            }, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL, 0, 18)
        }

        init {
            visibility = GONE
            accessibilityPaneTitle = "Photo"
            setBackgroundColor(0xD1000000.toInt())
            closesOnTap { show(null) }
            addView(frame, LayoutParams(WRAP, WRAP, Gravity.CENTER))
        }

        /** Null closes it. */
        fun show(photo: Photo?) {
            this.photo = photo
            shown = photo != null
            if (photo == null) return
            val index = photos.indexOf(photo)
            for ((button, usable) in listOf(previous to (index > 0), next to (index < photos.size - 1))) {
                button.shown = photos.size > 1
                button.isEnabled = usable
                button.imageAlpha = if (usable) 255 else 71
                button.background.alpha = if (usable) 255 else 142
            }
            val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(photo.file.path, size)
            ratio = if (size.outHeight > 0) size.outWidth / size.outHeight.toFloat() else 1f
            picture.show(photo.file.path)
            requestLayout()
        }

        private fun page(text: String, step: Int) = disc(R.drawable.arcsite_reality_panel_next, 24f, TOUCH, SHADE, text) {
            show(photos[photos.indexOf(photo) + step])
        }

        override fun onMeasure(widthSpec: Int, heightSpec: Int) {
            val width = MeasureSpec.getSize(widthSpec) - 2 * dp(if (context.isTablet) 48 else 12)
            val height = MeasureSpec.getSize(heightSpec) - 2 * dp(if (context.isTablet) 24 else 12)
            val fitted = minOf(width, (height * ratio).roundToInt())
            size(frame, fitted, (fitted / ratio).roundToInt())
            super.onMeasure(widthSpec, heightSpec)
        }
    }

    private companion object {
        const val SHEET = 0xFFF0F5F2.toInt()
        const val SHADE = 0x73000000
        const val DARK = 0x80000000.toInt()
        const val RED = 0xD9FF383C.toInt()
    }
}
