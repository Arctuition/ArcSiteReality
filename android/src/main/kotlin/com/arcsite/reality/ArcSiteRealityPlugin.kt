package com.arcsite.reality

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.res.AssetManager
import android.os.Handler
import android.os.Looper
import com.arcsite.reality.ar.ArFence
import com.arcsite.reality.ar.FenceStylist
import com.arcsite.reality.fence.BadKitException
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.FenceStyle
import com.arcsite.reality.fence.StyleChoice
import com.google.ar.core.ArCoreApk
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import kotlin.concurrent.thread

/**
 * Flutter side of ArcSiteReality. Channel "arcsite_reality":
 *   isFenceSupported() -> Boolean
 *   startFence({locationPhotos: Boolean, metric: Boolean, kitPath: String, styles: List, tuning: Boolean})
 *     -> null when cancelled, else {json: String, photos: [[String]]}
 *     errors: unsupported, busy, no_presenter, camera_denied, bad_kit, camera_unavailable
 *   and to Dart, while startFence runs: makeKit({styleId: String, color: String, heightFt: Int}) -> path of the new kit
 */
class ArcSiteRealityPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var flutterAssets: FlutterPlugin.FlutterAssets
    private var binding: ActivityPluginBinding? = null
    private val main = Handler(Looper.getMainLooper())

    /** The call that is waiting for the AR screen. Null again once answered, so no call is answered twice. */
    private var pending: MethodChannel.Result? = null

    /** The AR screen has been asked for, so its result will come through the activity. */
    private var launched = false

    /** The styles of the call that is waiting. */
    private var stylist: FlutterStylist? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        flutterAssets = binding.flutterAssets
        channel = MethodChannel(binding.binaryMessenger, "arcsite_reality").also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        answer { it.success(null) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) = when (call.method) {
        // Waits out ARCore's "still checking" state.
        "isFenceSupported" -> ArCoreApk.getInstance().checkAvailabilityAsync(context) { result.success(it.isSupported) }
        "startFence" -> startFence(call, result)
        else -> result.notImplemented()
    }

    private fun startFence(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "AR Fence is already open.", null)
        pending = result
        launched = false
        ArCoreApk.getInstance().checkAvailabilityAsync(context) { availability ->
            // When ARCore cannot tell, for example offline, the AR screen finds out and says so.
            if (availability == ArCoreApk.Availability.UNSUPPORTED_DEVICE_NOT_CAPABLE) {
                answer(result) { it.error(ArFence.UNSUPPORTED, "This device does not support AR.", null) }
            } else {
                checkKit(call, result)
            }
        }
    }

    /** Before the AR screen opens, so that a bad kit does not flash one up. */
    private fun checkKit(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("kitPath")
            ?: return answer(result) { it.error(ArFence.BAD_KIT, ArFence.NO_KIT, null) }
        thread {
            val problem = try {
                FenceKit.read(File(path))
                null
            } catch (e: BadKitException) {
                e.message
            }
            main.post {
                if (problem == null) open(call, path, result) else answer(result) { it.error(ArFence.BAD_KIT, problem, null) }
            }
        }
    }

    private fun open(call: MethodCall, kitPath: String, result: MethodChannel.Result) {
        if (pending !== result) return // The engine went away meanwhile.
        val activity = binding?.activity?.takeUnless { it.isFinishing || it.isDestroyed }
            ?: return answer(result) { it.error("no_presenter", "No activity to open AR Fence from.", null) }
        val styles = FenceStyle.list(call.argument("styles"))
        stylist = if (styles.isEmpty()) null else FlutterStylist(styles, channel, context.assets, flutterAssets)
        ArFence.stylist = stylist
        val intent = ArFence.intent(
            activity,
            kitPath = kitPath,
            locationPhotos = call.argument<Boolean>("locationPhotos") ?: false,
            metric = call.argument<Boolean>("metric") ?: false,
            tuning = call.argument<Boolean>("tuning") ?: false,
        )
        launched = true
        activity.startActivityForResult(intent, REQUEST_CODE)
    }

    /** Android hands the result to the activity even if that was made again meanwhile. */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val outcome = ArFence.outcome(resultCode, data)
        if (pending == null && outcome is ArFence.Outcome.Finished) {
            // The Flutter engine that asked is gone, and nobody else knows of these files.
            thread { outcome.photos.flatten().forEach { File(it).delete() } }
        }
        answer {
            when (outcome) {
                is ArFence.Outcome.Finished -> it.success(mapOf("json" to outcome.json, "photos" to outcome.photos))
                is ArFence.Outcome.Failed -> it.error(outcome.code, outcome.message, null)
                ArFence.Outcome.Cancelled -> it.success(null)
            }
        }
        return true
    }

    /** Only when [call] is still the one waiting, or whichever is without it. */
    private fun answer(call: MethodChannel.Result? = null, send: (MethodChannel.Result) -> Unit) {
        val waiting = pending ?: return
        if (call != null && call !== waiting) return
        pending = null
        stylist?.let {
            if (ArFence.stylist === it) ArFence.stylist = null
            it.close()
        }
        stylist = null
        send(waiting)
    }

    // ---- activity ----

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = detach()

    override fun onDetachedFromActivity() {
        val closed: Activity? = binding?.activity
        detach()
        // An activity that is closed for good gets no result any more; one that Android will make again does.
        if (launched && closed?.isFinishing == true) answer { it.success(null) }
    }

    private fun detach() {
        binding?.removeActivityResultListener(this)
        binding = null
    }

    private companion object {
        /** Any number will do that the app's other plugins do not use. */
        const val REQUEST_CODE = 0x4146
    }
}

/** Asks the Dart side for kits, and finds the pictures among the Flutter app's assets. */
internal class FlutterStylist(
    override val styles: List<FenceStyle>,
    private val channel: MethodChannel,
    private val assets: AssetManager,
    private val flutterAssets: FlutterPlugin.FlutterAssets,
) : FenceStylist {
    /** Dart never answers once its engine is gone. */
    private val waiting = LinkedHashSet<(Result<String>) -> Unit>()

    override fun makeKit(choice: StyleChoice, answer: (Result<String>) -> Unit) {
        waiting += answer
        fun send(result: Result<String>) {
            if (waiting.remove(answer)) answer(result)
        }
        val arguments = mapOf("styleId" to choice.styleId, "color" to choice.color, "heightFt" to choice.heightFt)
        channel.invokeMethod("makeKit", arguments, object : MethodChannel.Result {
            override fun success(result: Any?) = send(if (result is String) Result.success(result) else Result.failure(Exception()))
            override fun error(code: String, message: String?, details: Any?) = send(Result.failure(Exception(message)))
            override fun notImplemented() = send(Result.failure(Exception()))
        })
    }

    override fun openPicture(name: String) = assets.open(flutterAssets.getAssetFilePathByName(name))

    fun close() {
        val left = waiting.toList()
        waiting.clear()
        left.forEach { it(Result.failure(Exception())) }
    }
}
