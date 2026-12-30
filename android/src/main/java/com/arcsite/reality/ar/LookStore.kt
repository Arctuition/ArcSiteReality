package com.arcsite.reality.ar

import android.content.Context
import android.os.Build
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.LookTuning
import org.json.JSONObject

/** Keeps the changed values of a [LookTuning] on the device, for the next time. */
object LookStore {
    private fun file(context: Context) = context.getSharedPreferences("arcsite_reality.look", Context.MODE_PRIVATE)

    fun load(context: Context) = LookTuning().apply { load(file(context).all) }

    fun save(context: Context, tuning: LookTuning) = file(context).edit().run {
        clear()
        for ((key, value) in tuning.toMap()) if (value is Boolean) putBoolean(key, value) else putFloat(key, (value as Double).toFloat())
        apply()
    }

    /** What Copy puts on the clipboard. */
    fun json(tuning: LookTuning, kit: FenceKit?): String = JSONObject()
        .put("platform", "android").put("device", Build.MODEL)
        .put("style", kit?.styleId).put("color", kit?.color)
        .put("changed", JSONObject(tuning.toMap())).toString(2)
}
