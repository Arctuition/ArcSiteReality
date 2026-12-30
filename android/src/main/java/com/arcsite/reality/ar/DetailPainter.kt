package com.arcsite.reality.ar

import android.os.Handler
import android.os.Looper
import com.arcsite.reality.fence.BoardDetail
import com.arcsite.reality.fence.FenceKit
import kotlin.concurrent.thread

/**
 * Paints a kit's [BoardDetail] off the main thread and hands it to [show] on it. While it paints, only the newest wish waits,
 * so the fence keeps up with a slider without a queue. Main thread only.
 */
class DetailPainter(kit: FenceKit, private val show: (BoardDetail, BoardDetail.Picture) -> Unit) {
    private val main = Handler(Looper.getMainLooper())
    private val detail by lazy { BoardDetail(kit) }
    private var wanted: BoardDetail.Look? = null
    private var busy = false
    private var closed = false

    /** Null for none: then nothing is shown any more, not even what is being painted. */
    fun paint(look: BoardDetail.Look?) {
        if (look == wanted) return
        wanted = look
        if (!busy) next()
    }

    private fun next() {
        val look = wanted ?: return
        busy = true
        thread {
            val picture = detail.paint(look)
            main.post {
                busy = false
                if (closed) return@post
                if (wanted != null) show(detail, picture)
                if (wanted != look) next()
            }
        }
    }

    fun close() {
        closed = true
    }
}
