package com.arcsite.reality.demo

import android.content.Context
import android.os.Build
import android.os.Debug
import com.arcsite.reality.fence.Vec3
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * One JSON object per line, for judging accuracy, anchors and stability afterwards.
 * Pull with: adb pull /sdcard/Android/data/com.arcsite.reality.demo/files/logs
 */
class SessionLog(context: Context) {
    val file = File(
        context.getExternalFilesDir("logs"),
        SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date()) + ".jsonl",
    )
    private val writer = file.bufferedWriter()
    private val start = System.nanoTime()

    init {
        write("start", "model" to "${Build.MANUFACTURER} ${Build.MODEL}", "android" to Build.VERSION.SDK_INT)
    }

    fun write(event: String, vararg fields: Pair<String, Any?>) {
        val line = JSONObject().put("t", (System.nanoTime() - start) / 1_000_000).put("event", event)
        for ((key, value) in fields) line.put(key, json(value))
        writer.appendLine(line.toString())
        writer.flush()
    }

    fun close() = writer.close()

    private fun json(value: Any?): Any? = when (value) {
        null -> JSONObject.NULL
        is Vec3 -> JSONArray(listOf(value.x.toDouble(), value.y.toDouble(), value.z.toDouble()))
        is Float -> if (value.isFinite()) value.toDouble() else JSONObject.NULL
        is Map<*, *> -> JSONObject().also { o -> value.forEach { (k, v) -> o.put(k.toString(), json(v)) } }
        is List<*> -> JSONArray(value.map(::json))
        else -> value
    }

    companion object {
        fun openFiles() = File("/proc/self/fd").list()?.size ?: -1
        fun nativeHeapMb() = Debug.getNativeHeapAllocatedSize() / 1_048_576
    }
}
