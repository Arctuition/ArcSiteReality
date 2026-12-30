package com.arcsite.reality.ar

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import android.widget.ImageView
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.ceil

/** Decodes pictures off the main thread, no larger than they are shown, and keeps the last ones. Main thread only. */
internal class PictureLoader(private val open: (String) -> InputStream) {
    private val main = Handler(Looper.getMainLooper())
    private val threads = Executors.newFixedThreadPool(2)
    private val cache = object : LruCache<String, Bitmap>(MAX_BYTES) {
        override fun sizeOf(key: String, value: Bitmap) = value.allocationByteCount
    }

    /** What each view should show; the user may have picked something else by the time a picture is there. */
    private val wanted = ConcurrentHashMap<ImageView, String>()

    /** The old picture stays until the new one is there. */
    fun show(view: ImageView, name: String?) {
        wanted.remove(view)
        if (name == null) return view.setImageDrawable(null)
        val width = view.width
        val height = view.height
        val key = "$name@$width×$height"
        cache.get(key)?.let { return view.setImageBitmap(it) }
        wanted[view] = key
        threads.execute {
            if (wanted[view] != key) return@execute
            val bitmap = decode(name, width, height)
            main.post {
                if (bitmap != null) cache.put(key, bitmap)
                if (wanted.remove(view, key)) view.setImageBitmap(bitmap)
            }
        }
    }

    private fun decode(name: String, width: Int, height: Int): Bitmap? = try {
        val bytes = open(name).use { it.readBytes() }
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) { decoder, info, _ ->
            val size = info.size
            val scale = maxOf(width / size.width.toFloat(), height / size.height.toFloat())
            if (scale < 1) decoder.setTargetSize(ceil(size.width * scale).toInt(), ceil(size.height * scale).toInt())
        }
    } catch (e: IOException) {
        null
    }

    fun close() {
        threads.shutdownNow()
        wanted.clear()
    }

    private companion object {
        /** Two or three sets of pictures on a phone. */
        const val MAX_BYTES = 24 * 1024 * 1024
    }
}

/** Filled with a picture; as high as [ratio] says, if there is one. */
@SuppressLint("ViewConstructor", "AppCompatCustomView")
internal class PictureView(context: Context, private val pictures: PictureLoader, private val ratio: Float? = null) : ImageView(context) {
    private var name: String? = null

    init {
        scaleType = ScaleType.CENTER_CROP
    }

    fun show(next: String?) {
        if (next == name) return
        name = next
        load()
    }

    private fun load() {
        if (width > 0) pictures.show(this, name)
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        val width = MeasureSpec.getSize(widthSpec)
        setMeasuredDimension(width, if (ratio == null) MeasureSpec.getSize(heightSpec) else (width / ratio).toInt())
    }

    override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) = load()
}
