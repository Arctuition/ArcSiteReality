package com.arcsite.reality.ar

import android.app.Activity
import android.content.Context
import android.content.Intent
import com.arcsite.reality.fence.FenceStyle
import com.arcsite.reality.fence.StyleChoice
import org.json.JSONArray
import java.io.InputStream

/** What lets the AR screen change the style of the fence. */
interface FenceStylist {
    val styles: List<FenceStyle>

    /** Has the kit written and answers with its path, or with an exception whose message the user sees. Main thread. */
    fun makeKit(choice: StyleChoice, answer: (Result<String>) -> Unit)

    /** One of [com.arcsite.reality.fence.FenceColor.pictures]. Called on any thread. */
    fun openPicture(name: String): InputStream
}

/** Opens the AR screen and reads what it returns. */
object ArFence {
    /** Error codes, the same as on iOS. */
    const val UNSUPPORTED = "unsupported"
    const val CAMERA_DENIED = "camera_denied"
    const val BAD_KIT = "bad_kit"

    /** With [BAD_KIT]. */
    internal const val NO_KIT = "AR Fence needs a fence kit."

    /** Android only: the camera stopped working while the screen was open. */
    const val CAMERA_UNAVAILABLE = "camera_unavailable"

    /**
     * Set by whoever opens the AR screen, before that, and taken away when the screen has answered. Not in the intent, because
     * the styles may be too large for one, and the kits are made in this process anyway.
     */
    var stylist: FenceStylist? = null

    internal const val EXTRA_KIT = "arcsite_reality.kitPath"
    internal const val EXTRA_PHOTOS_ON = "arcsite_reality.locationPhotos"
    internal const val EXTRA_METRIC = "arcsite_reality.metric"
    internal const val EXTRA_TUNING = "arcsite_reality.tuning"
    private const val EXTRA_JSON = "arcsite_reality.json"
    private const val EXTRA_PHOTOS = "arcsite_reality.photos"
    private const val EXTRA_CODE = "arcsite_reality.code"
    private const val EXTRA_MESSAGE = "arcsite_reality.message"

    sealed interface Outcome {
        /** [photos] are JPEG files, one list per snapshot in [json]. The receiver owns them. */
        class Finished(val json: String, val photos: List<List<String>>) : Outcome
        class Failed(val code: String, val message: String) : Outcome
        data object Cancelled : Outcome
    }

    /**
     * For startActivityForResult. [kitPath] is the fence kit (docs/fence-kit.md) to draw. [tuning] shows the panel of
     * docs/look-tuning.md. [screen] can be a subclass of [ArFenceScreen] with another look.
     */
    fun intent(
        context: Context,
        kitPath: String,
        locationPhotos: Boolean = false,
        metric: Boolean = false,
        tuning: Boolean = false,
        screen: Class<out ArFenceScreen> = ArFenceActivity::class.java,
    ): Intent = Intent(context, screen)
        .putExtra(EXTRA_KIT, kitPath).putExtra(EXTRA_PHOTOS_ON, locationPhotos).putExtra(EXTRA_METRIC, metric)
        .putExtra(EXTRA_TUNING, tuning)

    fun outcome(resultCode: Int, data: Intent?): Outcome {
        val json = data?.getStringExtra(EXTRA_JSON)
        if (resultCode == Activity.RESULT_OK && json != null) {
            val photos = JSONArray(data.getStringExtra(EXTRA_PHOTOS) ?: "[]")
            return Outcome.Finished(json, List(photos.length()) { group ->
                photos.getJSONArray(group).let { paths -> List(paths.length()) { paths.getString(it) } }
            })
        }
        val code = data?.getStringExtra(EXTRA_CODE) ?: return Outcome.Cancelled
        return Outcome.Failed(code, data.getStringExtra(EXTRA_MESSAGE).orEmpty())
    }

    internal fun finished(json: String, photos: List<List<String>>): Intent =
        Intent().putExtra(EXTRA_JSON, json).putExtra(EXTRA_PHOTOS, JSONArray(photos.map { JSONArray(it) }).toString())

    internal fun failed(code: String, message: String): Intent =
        Intent().putExtra(EXTRA_CODE, code).putExtra(EXTRA_MESSAGE, message)
}
