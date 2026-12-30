package com.arcsite.reality.ar

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.opengl.Matrix
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Choreographer
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.Toast
import android.window.OnBackInvokedDispatcher
import com.arcsite.reality.fence.BadKitException
import com.arcsite.reality.fence.FenceCore
import com.arcsite.reality.fence.FenceCore.GateFit
import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePatch
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.SegmentKey
import com.arcsite.reality.fence.FenceExporter
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.FenceLayout
import com.arcsite.reality.fence.FenceOutput
import com.arcsite.reality.fence.FenceStyle
import com.arcsite.reality.fence.GateRefit
import com.arcsite.reality.fence.KitChange
import com.arcsite.reality.fence.LookTuning
import com.arcsite.reality.fence.LookValue
import com.arcsite.reality.fence.Part
import com.arcsite.reality.fence.Piece
import com.arcsite.reality.fence.SegmentHit
import com.arcsite.reality.fence.StyleChoice
import com.arcsite.reality.fence.choice
import com.arcsite.reality.fence.Vec3
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Coordinates2d
import com.google.ar.core.DepthPoint
import com.google.ar.core.Frame
import com.google.ar.core.HitResult
import com.google.ar.core.LightEstimate
import com.google.ar.core.Plane
import com.google.ar.core.Pose
import com.google.ar.core.Session
import com.google.ar.core.TrackingFailureReason
import com.google.ar.core.TrackingState
import com.google.ar.core.exceptions.CameraNotAvailableException
import com.google.ar.core.exceptions.UnavailableUserDeclinedInstallationException
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

/**
 * The AR screen without its buttons: place posts, get a fence, add gates, take photos, return the JSON.
 * [ArFenceActivity] is the look the app shows; example_android has its own for field tests.
 */
abstract class ArFenceScreen : Activity(), Choreographer.FrameCallback {
    protected enum class Stage { POSTS, PICK_GATE, ADJUST_GATE }

    /** A gate the user can choose. [width] is between its posts, in metres. */
    protected class GateChoice(val leaf: GateLeaf, val width: Float, val label: String)

    /** Where a screen point meets the ground, and how ARCore knows. */
    protected class GroundHit internal constructor(internal val result: HitResult, val source: String) {
        val position = result.hitPose.position()
        val distance get() = result.distance
    }

    /** The panel or gate of the fence that the camera aims at, which a new gate takes the place of. */
    private class GateTarget(val piece: Piece, val spec: GateSpec)

    private lateinit var surface: SurfaceView
    private lateinit var gl: SharedGl
    private lateinit var renderer: FenceRenderer
    private val main = Handler(Looper.getMainLooper())
    private val files = Executors.newSingleThreadExecutor()

    private var session: Session? = null
    private var installRequested = false
    private var cameraTextures = IntArray(0)
    private var width = 0
    private var height = 0
    private var geometryDirty = true
    private var rotation = -1
    private var imageUvs: FloatArray? = null
    private var lastTimestamp = 0L
    private var frameCount = 0L

    // The fence is the list of what the user did; undo drops the last entry.
    private val operations = ArrayList<Operation>()
    private val anchors = PostAnchors()
    private val held = HashMap<String, PostAnchor>() // By operation id.
    private val heldPhotos = HashMap<String, HeldPose>() // By operation id.
    protected var document = FenceCore.Document()
        private set
    private var layout: FenceLayout? = null
    protected var stage = Stage.POSTS
        private set

    /** Null while the kit is loading. */
    protected var look: KitLook? = null
        private set
    private var stylist: FenceStylist? = null
    private val kitChange = KitChange(::makeKit, ::readKit)
    protected var gateChoices = emptyList<GateChoice>()
        private set
    protected var gateChoice = 0
        private set
    protected var anchorMode = AnchorMode.NEAR
        private set
    private var fenceDirty = true
    private var builtPositions = emptyMap<String, Vec3>()
    private var lastBuild = 0L

    protected var reticle: GroundHit? = null
        private set
    private var pieces = emptyList<Piece>() // As drawn.
    private var gateTarget: GateTarget? = null
    private var adjustingGate: String? = null
    private var draggedPost: String? = null
    private var dragStart = 0f to 0f
    private var dragOffset = 0f to 0f // From the finger to the foot of the post.
    private var dragPoint: Pair<Float, Float>? = null // Null until the finger has moved.
    private var dragHit: GroundHit? = null
    private var takingPhoto = false
    @Volatile private var photoFolder: File? = null
    private val delivered = HashSet<File>()
    private val viewProjection = FloatArray(16)
    private var cameraPose: Pose? = null
    private var latestFrame: Frame? = null

    private var pausedAt = 0L
    protected var cameraTracking = false
        private set

    /** The camera and every anchor behind the drawn fence are tracking, so positions can be trusted. */
    protected var found = false
        private set

    /** Some anchor of a post is not tracking yet, in any mode. New posts could be hung on it wrongly. */
    private var settling = false
    private var lastTick = 0L

    // ---- for the look ----

    protected abstract fun createControls(): View

    /** Something that the buttons depend on has changed. Called often, at most once a frame. */
    protected abstract fun updateControls()

    /** Twice a second while the camera runs. [message] tells the user what to do next, or what is wrong: [trouble]. */
    protected abstract fun updateStatus(message: String, frameTimeNanos: Long)

    /** For field tests; the app keeps no log. */
    protected open fun log(event: String, vararg fields: Pair<String, Any?>) = Unit
    protected open val isLogging: Boolean get() = false
    protected open fun onFrameDrawn() = Unit

    /** The button for a photo was pressed; [photoTaken] follows if there is one. */
    protected open fun takingPhoto() = Unit
    protected open fun photoTaken(picture: Bitmap) = Unit

    protected open fun length(meters: Float): String =
        if (metric) "%.2f m".format(meters)
        else (meters / 0.0254f).roundToInt().let { inches -> "${inches / 12}' ${inches % 12}\"" }

    protected open val postsLostMessage = "Some posts are lost for good. Undo them."

    protected val locationPhotos get() = intent.getBooleanExtra(ArFence.EXTRA_PHOTOS_ON, false)

    /** What the development panel changes; null without that panel. */
    protected val tuning: LookTuning? by lazy {
        if (intent.getBooleanExtra(ArFence.EXTRA_TUNING, false)) LookStore.load(this) else null
    }
    private val metric get() = intent.getBooleanExtra(ArFence.EXTRA_METRIC, false)

    /** Of the fence as it is now, so also after a restyle. */
    private var kitPath
        get() = intent.getStringExtra(ArFence.EXTRA_KIT)
        set(value) { intent.putExtra(ArFence.EXTRA_KIT, value) }

    /** What the fence can be changed to with [restyle]; empty until the kit has been read. */
    protected val styles: List<FenceStyle> get() = if (look != null) stylist?.styles.orEmpty() else emptyList()
    protected val styleChoice: StyleChoice? get() = look?.kit?.choice
    protected var canAdd = false
        private set
    protected val canUndo get() = operations.isNotEmpty()

    /** In the order they were taken. */
    protected val photos: List<PhotoPanel.Photo>
        get() = operations.filterIsInstance<Operation.TakePhoto>().map { PhotoPanel.Photo(it.id, photoFile(it.photoId)) }

    /** Posts in the run being placed. */
    protected val openPostCount get() = openRun().size

    /** False while the gate being placed is wider than its section. */
    protected val gateFits: Boolean
        get() {
            val spec = currentGate()?.spec ?: return true
            return layout?.gateFit(document, spec) != GateFit.TOO_SHORT
        }

    /** False when it fills its section, so that there is nothing to slide. */
    protected val gateSlides: Boolean
        get() = currentGate()?.let { layout?.gateFit(document, it.spec) } == GateFit.FITS

    /** Where the gate being placed stands between its bounds, 0 to 1 from the left as the user sees it. */
    protected val gateFraction: Float
        get() {
            val spec = currentGate()?.spec ?: return 0f
            val range = layout?.gateRange(document, spec) ?: return 0f
            val center = gateCenter(spec) ?: return 0f
            return fromLeft(((center - range.start) / (range.endInclusive - range.start)).coerceIn(0f, 1f), spec)
        }

    /** From the gate being placed to the posts on the left and right as the user sees them. */
    protected val gateGaps: Pair<Float, Float>?
        get() {
            val spec = currentGate()?.spec ?: return null
            val center = gateCenter(spec) ?: return null
            val before = (center - spec.gateWidth / 2).coerceAtLeast(0f)
            val after = ((runLength(spec) ?: return null) - center - spec.gateWidth / 2).coerceAtLeast(0f)
            return if (isSeenFromBehind(spec)) after to before else before to after
        }

    // ---- screen ----

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Made again after the system had destroyed it: the anchors went with the AR session, so this counts as cancelled.
        if (savedInstanceState != null) return finish()
        val kit = kitPath ?: return fail(ArFence.BAD_KIT, ArFence.NO_KIT)
        stylist = ArFence.stylist
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.drawBehindBars()
        gl = SharedGl()
        surface = SurfaceView(this)
        renderer = FenceRenderer(this, surface, gl.context) { w, h ->
            width = w
            height = h
            geometryDirty = true
        }
        // Several textures, because Filament draws on its own thread while ARCore fills the next one.
        cameraTextures = IntArray(4)
        gl.use {
            GLES30.glGenTextures(cameraTextures.size, cameraTextures, 0)
            for (id in cameraTextures) GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, id)
            GLES30.glFinish()
        }
        renderer.setCameraTextures(cameraTextures)
        tuning?.let(renderer::tune)
        setContentView(FrameLayout(this).apply {
            addView(surface)
            addView(createControls())
        })
        listenForDrag()
        listenForBack()
        loadKit(kit)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        window.drawBehindBars()
    }

    private fun loadKit(path: String) = readKit(path) { result ->
        result.onSuccess { showKit(KitLook(it), GateLeaf.SINGLE, GATE_WIDTH) }
            .onFailure { fail(ArFence.BAD_KIT, it.message.orEmpty()) }
    }

    private fun readKit(path: String, done: (Result<FenceKit>) -> Unit) = files.execute {
        val result = try {
            Result.success(FenceKit.read(File(path)))
        } catch (e: BadKitException) {
            Result.failure(e)
        }
        main.post { if (!isDestroyed) done(result) }
    }

    /** New gates get the kit's width nearest to [width]. */
    private fun showKit(look: KitLook, leaf: GateLeaf, width: Float) {
        val kit = look.kit
        this.look = look
        val mixed = kit.gates.map { it.leaf }.distinct().size > 1
        gateChoices = kit.gates.map {
            val feet = if (it.widthFt % 1f == 0f) "${it.widthFt.toInt()} ft" else "${it.widthFt} ft"
            GateChoice(it.leaf, it.width, if (mixed) "$feet ${it.leaf.outputName}" else feet)
        }
        gateChoice = kit.gateIndex(leaf, width).coerceAtLeast(0)
        updateLayout()
    }

    private fun listenForBack() {
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, ::back)
        }
    }

    @Deprecated("Still what Android calls when the app has not turned on predictive back")
    override fun onBackPressed() = back()

    protected open fun back() = if (stage == Stage.POSTS) discard() else leaveGate()

    protected open fun toast(text: String) = Toast.makeText(this, text, Toast.LENGTH_SHORT).show()

    // ---- life cycle ----

    override fun onResume() {
        super.onResume()
        if (isFinishing) return
        if (session == null && !startSession()) return
        try {
            session?.resume()
        } catch (e: CameraNotAvailableException) {
            return fail(ArFence.CAMERA_UNAVAILABLE, "The camera is not available. Another app may be using it.")
        }
        geometryDirty = true
        if (pausedAt != 0L) {
            log("resume", "awayMs" to (System.nanoTime() - pausedAt) / 1_000_000)
        }
        Choreographer.getInstance().removeFrameCallback(this)
        Choreographer.getInstance().postFrameCallback(this)
    }

    /** False while something else has to happen first; onResume runs again after it. */
    private fun startSession(): Boolean {
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
            return false
        }
        try {
            if (ArCoreApk.getInstance().requestInstall(this, !installRequested) == ArCoreApk.InstallStatus.INSTALL_REQUESTED) {
                installRequested = true
                return false
            }
            val session = Session(this)
            val depth = session.isDepthModeSupported(Config.DepthMode.AUTOMATIC)
            session.configure(Config(session).apply {
                planeFindingMode = Config.PlaneFindingMode.HORIZONTAL
                updateMode = Config.UpdateMode.LATEST_CAMERA_IMAGE
                lightEstimationMode = Config.LightEstimationMode.ENVIRONMENTAL_HDR
                focusMode = Config.FocusMode.AUTO
                depthMode = if (depth) Config.DepthMode.AUTOMATIC else Config.DepthMode.DISABLED
            })
            session.setCameraTextureNames(cameraTextures)
            log("session", "depth" to depth)
            this.session = session
            return true
        } catch (e: Exception) {
            // ARCore throws many kinds here: declined, too old, unsupported device.
            log("noSession", "error" to e.toString())
            fail(
                ArFence.UNSUPPORTED,
                if (e is UnavailableUserDeclinedInstallationException) "AR Fence needs Google Play Services for AR."
                else "AR is not available on this device (${e.javaClass.simpleName}).",
            )
            return false
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        // No result at all means that the question was interrupted; onResume asks again.
        if (results.firstOrNull() == PackageManager.PERMISSION_DENIED) fail(ArFence.CAMERA_DENIED, "Camera access is off for this app.")
    }

    private fun fail(code: String, message: String) {
        if (isFinishing) return
        log("failed", "code" to code, "message" to message)
        setResult(RESULT_CANCELED, ArFence.failed(code, message))
        finish()
    }

    override fun onPause() {
        super.onPause()
        Choreographer.getInstance().removeFrameCallback(this)
        if (session != null) {
            logPosts("pause")
            pausedAt = System.nanoTime()
            session?.pause()
        }
        endDrag(commit = false)
        cameraTracking = false
        found = false
        latestFrame = null
        reticle = null
        gateTarget = null
    }

    override fun onDestroy() {
        super.onDestroy()
        if (!::renderer.isInitialized) {
            files.shutdown()
            return
        }
        kitChange.cancel()
        main.removeCallbacksAndMessages(null)
        renderer.destroy()
        // Closing takes seconds. The textures it writes to have to outlive it.
        val closing = session
        session = null
        thread {
            closing?.close()
            Handler(Looper.getMainLooper()).post(gl::destroy)
        }
        files.execute(::deleteUnusedPhotos) // After what is still being written or saved.
        files.shutdown()
    }

    // ---- frame ----

    override fun doFrame(frameTimeNanos: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        val session = session ?: return
        if (!renderer.isReady || width == 0) return
        // Before Android 12, turning from one landscape to the other changes nothing but this.
        val turned = surface.display.rotation
        if (geometryDirty || turned != rotation) {
            session.setDisplayGeometry(turned, width, height)
            rotation = turned
            geometryDirty = false
            imageUvs = null
        }
        val frame = try {
            gl.use { session.update().also { GLES30.glFlush() } } // The flush makes the image visible to Filament's context.
        } catch (e: CameraNotAvailableException) {
            return fail(ArFence.CAMERA_UNAVAILABLE, "The camera stopped. Another app may be using it.")
        }
        latestFrame = frame
        // The camera is slower than the display; a frame seen before needs no redraw.
        if (frame.timestamp == 0L || frame.timestamp == lastTimestamp) return
        lastTimestamp = frame.timestamp
        frameCount++

        val newUvs = if (imageUvs == null || frame.hasDisplayGeometryChanged()) imageUvs(frame).also { imageUvs = it } else null
        renderer.showCameraImage(frame.cameraTextureName, newUvs)

        val camera = frame.camera
        val tracking = camera.trackingState == TrackingState.TRACKING
        val pose = camera.displayOrientedPose
        cameraPose = pose
        val projection = FloatArray(16).also { camera.getProjectionMatrix(it, 0, NEAR, FAR) }
        val model = FloatArray(16).also { pose.toMatrix(it, 0) }
        renderer.setCamera(model, projection, NEAR.toDouble(), FAR.toDouble())
        val viewMatrix = FloatArray(16).also { camera.getViewMatrix(it, 0) }
        Matrix.multiplyMM(viewProjection, 0, projection, 0, viewMatrix, 0)

        updateFound(tracking, camera.trackingFailureReason)
        // Anything else would show the fence in a wrong place, so it is hidden instead.
        renderer.fenceVisible = found
        if (tracking && frameCount % 10 == 0L) updateLight(frame)
        if (found) {
            followFinger(frame)
            updateFence(frameTimeNanos)
            updateAim(frame, pose)
        } else {
            reticle = null
            gateTarget = null
            dragHit = null
            canAdd = stage == Stage.ADJUST_GATE
        }
        renderer.setOverlays(if (!found) emptyList() else if (takingPhoto) boxes() else overlays(pose) + boxes())
        if (renderer.draw(frameTimeNanos)) onFrameDrawn()
        updateControls()
        if (frameTimeNanos - lastTick >= 500_000_000L) {
            lastTick = frameTimeNanos
            updateStatus(message(), frameTimeNanos)
        }
    }

    private fun updateFound(tracking: Boolean, reason: TrackingFailureReason) {
        if (tracking != cameraTracking) {
            cameraTracking = tracking
            log("camera", "tracking" to tracking, "reason" to reason.name)
        }
        settling = livePosts().values.any { post -> AnchorMode.entries.any { post.state(it) == TrackingState.PAUSED } }
        val now = tracking && livePosts().values.all { it.state(anchorMode) == TrackingState.TRACKING }
        if (now == found) return
        found = now
        if (operations.isNotEmpty()) logPosts(if (now) "recovered" else "lost")
    }

    private fun imageUvs(frame: Frame): FloatArray {
        val corners = FenceRenderer.FULL_SCREEN_TRIANGLE
        // From clip space (y up) to view coordinates (y down).
        val view = FloatArray(6) { i -> if (i % 2 == 0) (corners[i] + 1) / 2 else (1 - corners[i]) / 2 }
        return FloatArray(6).also {
            frame.transformCoordinates2d(Coordinates2d.VIEW_NORMALIZED, view, Coordinates2d.TEXTURE_NORMALIZED, it)
        }
    }

    private fun updateLight(frame: Frame) {
        val light = frame.lightEstimate
        if (light.state != LightEstimate.State.VALID) return
        renderer.setLight(
            light.environmentalHdrMainLightDirection.toVec3(),
            light.environmentalHdrMainLightIntensity,
            light.environmentalHdrAmbientSphericalHarmonics,
        )
        if (tuning?.isOn(LookValue.ENVIRONMENT_TEXTURING) == true) updateReflections(light)
    }

    private fun updateReflections(light: LightEstimate) {
        val faces = try {
            light.acquireEnvironmentalHdrCubeMap()
        } catch (e: Exception) { // None to give right now. The next light asks again.
            return log("noReflections", "error" to e.toString())
        }
        try {
            val size = faces[0].width
            renderer.setReflections(Reflections.pack(faces.map { it.planes[0].buffer }, size), size)
        } finally {
            faces.forEach { it.close() } // ARCore has only a few to give.
        }
    }

    /** After every change of [tuning]. */
    protected fun tune() {
        val tuning = tuning ?: return
        renderer.tune(tuning)
        LookStore.save(this, tuning)
    }

    // ---- aiming ----

    /** The best ground under a screen point: seen plane, then its extension, then depth. */
    private fun groundHit(frame: Frame, x: Float, y: Float): GroundHit? {
        var extended: GroundHit? = null
        var depth: GroundHit? = null
        for (hit in frame.hitTest(x, y)) {
            val trackable = hit.trackable
            if (trackable is Plane) {
                if (trackable.type != Plane.Type.HORIZONTAL_UPWARD_FACING) continue
                if (trackable.isPoseInPolygon(hit.hitPose)) return GroundHit(hit, "plane")
                if (extended == null) extended = GroundHit(hit, "extended plane")
            } else if (trackable is DepthPoint && depth == null && hit.hitPose.yAxis[1] > 0.7f) {
                depth = GroundHit(hit, "depth")
            }
        }
        return extended ?: depth
    }

    private fun followFinger(frame: Frame) {
        val (x, y) = dragPoint ?: return
        dragHit = groundHit(frame, x, y) ?: return
        fenceDirty = true
    }

    /** After [updateFence], because it marks one of the pieces drawn there. */
    private fun updateAim(frame: Frame, pose: Pose) {
        val layout = layout ?: return
        val eye = pose.position()
        val direction = pose.zAxis.toVec3() * -1f
        reticle = if (stage != Stage.POSTS || draggedPost != null) null else {
            groundHit(frame, width / 2f, height / 2f)?.takeUnless { layout.hides(document, it.position, eye, direction) }
        }
        gateTarget = if (stage == Stage.PICK_GATE) layout.pickSegment(document, eye, direction)?.let(::gateTarget) else null
        renderer.highlight = gateTarget?.piece ?: draggedPost?.let { post -> pieces.firstOrNull { it.postId == post } }
        canAdd = when (stage) {
            Stage.POSTS -> !settling && reticle?.let { layout.canPlacePost(document, it.position) } == true
            Stage.PICK_GATE -> gateTarget?.let { layout.gateFit(document, it.spec) != GateFit.TOO_SHORT } == true
            Stage.ADJUST_GATE -> true
        }
    }

    /** The middle of the screen is on the fence, in front of the ground at [ground]. */
    private fun FenceLayout.hides(document: FenceCore.Document, ground: Vec3, eye: Vec3, direction: Vec3): Boolean {
        val reach = (ground - eye).lengthXZ()
        val level = Vec3(direction.x, 0f, direction.z)
        val steepness = level.length()
        if (steepness < 1e-3f) return false // Straight down.
        val section = pickSegment(document, eye, direction)
        if (section != null && section.distance * steepness < reach) return true
        return document.posts.values.any { post ->
            val to = post.position - eye
            val along = to.dot(level) / steepness
            val beside = abs(to.x * level.z - to.z * level.x) / steepness
            val height = eye.y + direction.y * along / steepness - post.position.y
            along > 0 && along < reach && beside < minimumPostSpacing / 4 && height in 0f..panelHeight
        }
    }

    private fun overlays(pose: Pose): List<Overlay> {
        val hit = reticle ?: return emptyList()
        val distance = (hit.position - pose.position()).length()
        val color = if (hit.source == "plane" && distance <= FAR_HIT) WHITE else AMBER
        val mark = Mat4.identity().also { m -> hit.position.let { m[12] = it.x; m[13] = it.y; m[14] = it.z } }
        val last = openRun().lastOrNull()?.let { document.posts[it] }?.takeIf { canAdd }
        // As thin as on iOS, but never less than about two pixels.
        val line = last?.let { Overlay(Mat4.beam(it.position, hit.position, maxOf(0.003f, distance * 0.001f)), color) }
        return listOfNotNull(Overlay(mark, color, Overlay.Shape.AIM), line)
    }

    /** Sections next to the dragged post, and beside the gate being placed, are plain boxes until that is done. */
    private fun boxes(): List<Overlay> {
        val kit = look?.kit ?: return emptyList()
        val color = renderer.lit(kit.materials[kit.panel.parts[0].material].baseColor, 0.75f)
        fun box(from: Vec3, to: Vec3) =
            if ((to - from).lengthXZ() < 0.001f) null else Overlay(Mat4.wall(from, to, kit.panel.bounds), color)
        return boxedSections().flatMap { key ->
            val a = document.posts[key.startPostId]?.position ?: return@flatMap emptyList()
            val b = document.posts[key.endPostId]?.position ?: return@flatMap emptyList()
            val spec = currentGate()?.spec ?: return@flatMap listOfNotNull(box(a, b))
            if (!gateSlides) return@flatMap emptyList()
            val center = gateCenter(spec) ?: return@flatMap emptyList()
            fun at(along: Float) = a + (b - a) * (along / (b - a).lengthXZ())
            listOfNotNull(box(a, at(center - spec.gateWidth / 2)), box(at(center + spec.gateWidth / 2), b))
        }
    }

    private fun boxedSections(): List<SegmentKey> =
        draggedPost?.let(document::segmentKeysTouching) ?: listOfNotNull(currentGate()?.spec?.segmentKey)

    // ---- fence ----

    /** Ids of the posts placed since the last run ended. */
    private fun openRun(): List<String> {
        val run = ArrayList<String>()
        for (op in operations) when (op) {
            is Operation.PlacePost -> run += op.id
            is Operation.ClosePath, is Operation.StartNewRun -> run.clear()
            else -> Unit
        }
        return run
    }

    /** What holds each current post: its last move, or else its placing. Undone and replaced ones are left out. */
    private fun livePosts(): Map<String, PostAnchor> {
        val live = HashMap<String, PostAnchor>()
        for (op in operations) when (op) {
            is Operation.PlacePost -> live[op.id] = held.getValue(op.id)
            is Operation.MovePost -> if (op.postId in live) live[op.postId] = held.getValue(op.id)
            else -> Unit
        }
        return live
    }

    /** Null, with a message, when new anchors cannot be trusted or made now. */
    private fun <T> anchoring(make: () -> T): T? {
        if (!found || settling) {
            toast(if (found) SETTLING else FINDING)
            return null
        }
        return try {
            make()
        } catch (e: RuntimeException) {
            // Tracking was lost since the last frame, or there are too many anchors.
            log("anchorFailed", "message" to "${e.javaClass.simpleName} ${e.message.orEmpty()}")
            toast("That did not work. Try again.")
            null
        }
    }

    /** The operations with every post where its anchor is now. */
    private fun liveOperations(mode: AnchorMode): List<Operation> {
        val live = operations.mapTo(ArrayList<Operation>()) { op ->
            when (op) {
                is Operation.PlacePost -> op.copy(position = held.getValue(op.id).position(mode))
                is Operation.MovePost -> op.copy(to = held.getValue(op.id).position(mode))
                is Operation.TakePhoto -> op.copy(cameraPose = FloatArray(16).also { heldPhotos.getValue(op.id).pose(mode).toMatrix(it, 0) })
                else -> op
            }
        }
        val dragged = draggedPost
        val hit = dragHit
        if (dragged != null && hit != null) live += Operation.MovePost("drag", dragged, hit.position)
        return live
    }

    private fun updateLayout() {
        layout = look?.layout
        updateControls()
        fenceDirty = true
    }

    private fun updateFence(now: Long) {
        document = FenceCore.fold(liveOperations(anchorMode))
        val positions = document.posts.mapValues { it.value.position }
        // ARCore nudges anchors all the time; rebuilding for less than this would only cost frames.
        val shifted = positions.any { (id, p) -> builtPositions[id]?.let { (it - p).length() > 0.003f } ?: true }
        if (!fenceDirty && !(shifted && now - lastBuild > 100_000_000L)) return
        fenceDirty = false
        lastBuild = now
        builtPositions = positions
        val layout = layout ?: return
        val look = look ?: return
        val ground = document.runs.map { run -> run.map(positions::getValue) }
        val boxed = boxedSections()
        pieces = layout.pieces(document, openRun()).filter { it.key !in boxed || (it.part == Part.GATE && draggedPost == null) }
        renderer.setFence(look, pieces, ground)
    }

    private fun newId() = UUID.randomUUID().toString()

    private fun record(op: Operation) {
        operations += op
        fenceDirty = true
        document = FenceCore.fold(liveOperations(anchorMode))
    }

    /** The main button: a post, a gate, or done with the gate. */
    protected fun add() {
        when (stage) {
            Stage.POSTS -> {
                // Aimed again, because ARCore refuses hits from an earlier frame.
                val hit = latestFrame?.let { groundHit(it, width / 2f, height / 2f) } ?: return
                if (layout?.canPlacePost(document, hit.position) != true) return
                placePost(hit)
            }
            Stage.PICK_GATE -> gateTarget?.let(::placeGate)
            Stage.ADJUST_GATE -> {
                if (!gateFits) return toast("This fence section is shorter than the gate.")
                // The one it took the place of is gone for good, so that undo does not bring it back.
                val spec = currentGate()?.spec
                removeGates { it.id != adjustingGate && it.spec.segmentKey == spec?.segmentKey }
                setStage(Stage.POSTS)
            }
        }
    }

    private fun removeGates(which: (Operation.PlaceGate) -> Boolean) {
        val ids = operations.filterIsInstance<Operation.PlaceGate>().filter(which).map { it.id }
        operations.removeAll { it.id in ids || (it is Operation.SetGateConfig && it.gateId in ids) }
        fenceDirty = true
    }

    private fun placePost(hit: GroundHit) {
        val post = anchoring { anchors.hold(hit.result.createAnchor()) } ?: return
        val id = newId()
        held[id] = post
        record(Operation.PlacePost(id, hit.position))
        logHit("post", id, hit)
    }

    private fun logHit(event: String, post: String, hit: GroundHit) = log(
        event, "post" to post, "source" to hit.source, "position" to hit.position,
        "distance" to hit.result.distance, "camera" to cameraPose?.position(),
    )

    protected fun undo() {
        if (draggedPost != null) return // By another finger.
        if (stage != Stage.POSTS) setStage(Stage.POSTS)
        if (operations.isEmpty()) return
        heldPhotos.remove(operations.removeAt(operations.lastIndex).id)
        fenceDirty = true
    }

    protected fun newRun() {
        if (openRun().size < 2) return toast("Place at least 2 posts first")
        record(Operation.StartNewRun(newId()))
    }

    protected fun closePath() {
        val run = openRun()
        if (run.size < 3) return toast("Place at least 3 posts first")
        record(Operation.ClosePath(newId(), run.first()))
    }

    // ---- gates ----

    private fun setStage(next: Stage) {
        stage = next
        if (next != Stage.ADJUST_GATE) adjustingGate = null
        fenceDirty = true
        updateControls()
    }

    protected fun toggleGate() = setStage(if (stage == Stage.POSTS) Stage.PICK_GATE else Stage.POSTS)

    /** Away from the gate: one that is still being placed is taken back. */
    protected fun leaveGate() {
        adjustingGate?.let { gate -> removeGates { it.id == gate } }
        setStage(Stage.POSTS)
    }

    /** A gate goes to the middle of the panel aimed at; on a gate it stays where that one is. */
    private fun gateTarget(hit: SegmentHit): GateTarget? {
        val choice = gateChoices.getOrNull(gateChoice) ?: return null
        val piece = pieces.firstOrNull {
            it.key == hit.key && it.part != Part.POST && hit.alongRunXZ in it.alongStart..it.alongStart + it.length
        } ?: return null
        val placement = document.gateOn(hit.key)?.spec?.placement?.takeIf { piece.part == Part.GATE }
            ?: GatePlacement.from(piece.alongStart + piece.length / 2, choice.width, hit.runLengthXZ, 1e-4f)
        return GateTarget(piece, GateSpec(hit.key.startPostId, hit.key.endPostId, placement, choice.width, choice.leaf))
    }

    private fun placeGate(target: GateTarget) {
        val id = newId()
        record(Operation.PlaceGate(id, target.spec))
        adjustingGate = id
        setStage(Stage.ADJUST_GATE)
    }

    protected fun chooseGate(index: Int) {
        gateChoice = index
        val choice = gateChoices[index]
        if (adjustingGate != null) patchGate(GatePatch(gateWidth = choice.width, leaf = choice.leaf))
        updateControls()
    }

    private fun runLength(spec: GateSpec): Float? {
        val a = document.posts[spec.startPostId]?.position ?: return null
        val b = document.posts[spec.endPostId]?.position ?: return null
        return (b - a).lengthXZ()
    }

    /** Along its section, as it is drawn. */
    private fun gateCenter(spec: GateSpec): Float? {
        val center = layout?.gateCenter(document, FenceCore.Gate("", spec)) ?: return null
        val start = document.posts[spec.startPostId]?.position ?: return null
        return (center - start).lengthXZ()
    }

    /** The section starts on the user's right. */
    private fun isSeenFromBehind(spec: GateSpec): Boolean {
        val a = document.posts[spec.startPostId]?.position ?: return false
        val b = document.posts[spec.endPostId]?.position ?: return false
        return (cameraPose ?: return false).xAxis.toVec3().dot(b - a) < 0
    }

    private fun fromLeft(fraction: Float, spec: GateSpec) = if (isSeenFromBehind(spec)) 1 - fraction else fraction

    private fun currentGate() = document.gates.firstOrNull { it.id == adjustingGate }

    /** [fraction] is like [gateFraction]. It changes the gate itself, so undo takes back the gate and its place at once. */
    protected fun slideGate(fraction: Float) {
        if (!found || !gateSlides) return
        val gate = currentGate() ?: return
        val range = layout?.gateRange(document, gate.spec) ?: return
        val length = runLength(gate.spec) ?: return
        val center = range.start + (range.endInclusive - range.start) * fromLeft(fraction, gate.spec)
        val placement = GatePlacement.from(center, gate.spec.gateWidth, length, 1e-4f)
        operations.replaceAll { if (it is Operation.PlaceGate && it.id == gate.id) it.copy(spec = it.spec.copy(placement = placement)) else it }
        document = FenceCore.fold(liveOperations(anchorMode))
        fenceDirty = true
    }

    protected fun flipHinge() {
        val spec = currentGate()?.spec ?: return
        patchGate(GatePatch(hingeFlipped = !spec.hingeFlipped))
    }

    protected fun flipSwing() {
        val spec = currentGate()?.spec ?: return
        patchGate(GatePatch(facingFlipped = !spec.facingFlipped))
    }

    private fun patchGate(patch: GatePatch) {
        record(Operation.SetGateConfig(newId(), adjustingGate ?: return, patch))
    }

    // ---- restyling ----

    /**
     * Gives the whole fence another style, colour and height, and every gate the width of gateChoices[[gate]] if that is another
     * one than before. Posts, facings, photos and undo stay. [done] says whether it was applied; after [cancelRestyle] it is not
     * called any more.
     */
    protected fun restyle(choice: StyleChoice?, gate: Int, done: (Boolean) -> Unit) {
        val now = look ?: return done(false)
        val width = gateChoices.getOrNull(gate).takeIf { gate != gateChoice }
        if (choice == null || choice == styleChoice) return if (width == null) done(true) else refit(now, null, width, done)
        kitChange.start(choice) { result ->
            if (isFinishing || isDestroyed) return@start
            result.onSuccess { refit(KitLook(it.kit), it.path, width, done) }.onFailure {
                log("restyleFailed", "message" to it.toString())
                // What a broken kit says is for the log.
                toast(it.message.takeUnless { _ -> it is BadKitException } ?: "The fence style could not be changed.")
                done(false)
            }
        }
    }

    protected fun cancelRestyle() = kitChange.cancel()

    /** Of a card in the style panel. Called on any thread. */
    protected fun openPicture(name: String): InputStream = stylist?.openPicture(name) ?: throw FileNotFoundException(name)

    private fun makeKit(choice: StyleChoice, answer: (Result<String>) -> Unit) {
        val maker = stylist
        // Whoever opened this screen may be gone.
        if (maker == null || maker !== ArFence.stylist) answer(Result.failure(Exception())) else maker.makeKit(choice, answer)
    }

    /** Asks first when gates will be lost. */
    private fun refit(next: KitLook, path: String?, width: GateChoice?, done: (Boolean) -> Unit) {
        endDrag(commit = false) // Gates are checked on the posts as they stay.
        fun plan(): GateRefit {
            val kit = next.kit
            val all = width?.let { kit.gates.getOrNull(kit.gateIndex(it.leaf, it.width)) }
            return GateRefit.plan(operations, FenceCore.fold(liveOperations(anchorMode)), next.layout, all)
        }
        fun apply() {
            val refitted = plan().operations // Again, because a photo may have come in behind the dialog.
            operations.clear()
            operations += refitted
            if (path != null) kitPath = path
            val gate = width ?: gateChoices.getOrNull(gateChoice)
            showKit(next, gate?.leaf ?: GateLeaf.SINGLE, gate?.width ?: GATE_WIDTH)
            document = FenceCore.fold(liveOperations(anchorMode))
            if (if (stage == Stage.ADJUST_GATE) currentGate() == null else gateChoices.isEmpty()) setStage(Stage.POSTS)
            log("restyle", "style" to next.kit.styleId, "color" to next.kit.color, "heightFt" to next.kit.heightFt)
            done(true)
        }
        if (plan().removed == 0) return apply()
        if (next.kit.gates.isEmpty()) Questions.restyleWithoutGates(this, { done(false) }, ::apply)
        else Questions.restyleTooWide(this, { done(false) }, ::apply)
    }

    // ---- moving a post ----

    /** A post is picked up by a press of 0.3 s, which is shorter than the system's long press. */
    private fun listenForDrag() {
        val pickUp = Runnable { pickUp(dragStart.first, dragStart.second) }
        @Suppress("ClickableViewAccessibility")
        surface.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    dragStart = event.x to event.y
                    main.postDelayed(pickUp, 300)
                }
                MotionEvent.ACTION_MOVE -> {
                    if (draggedPost == null && hasMoved(event.x, event.y)) main.removeCallbacks(pickUp)
                    drag(event.x, event.y)
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                    main.removeCallbacks(pickUp)
                    endDrag(commit = event.actionMasked == MotionEvent.ACTION_UP)
                }
            }
            true
        }
    }

    private fun hasMoved(x: Float, y: Float) =
        hypot(x - dragStart.first, y - dragStart.second) > ViewConfiguration.get(this).scaledTouchSlop

    private fun pickUp(x: Float, y: Float) {
        if (stage != Stage.POSTS || takingPhoto || !found) return
        val post = postAt(x, y) ?: return
        // The post may be grabbed by its middle, but it is the foot that moves over the ground.
        val foot = document.posts[post]?.let { project(it.position) } ?: return
        draggedPost = post
        dragOffset = foot.first - x to foot.second - y
        fenceDirty = true
        surface.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
    }

    private fun drag(x: Float, y: Float) {
        if (draggedPost == null || (dragPoint == null && !hasMoved(x, y))) return
        dragPoint = x + dragOffset.first to y + dragOffset.second
    }

    /** Puts the post down. Where it cannot go it returns without a word, as on iOS. */
    private fun endDrag(commit: Boolean) {
        val post = draggedPost ?: return
        val point = dragPoint.takeIf { commit }
        dragPoint = null
        val hit = point?.let { (x, y) -> latestFrame?.let { groundHit(it, x, y) } }
        if (hit == null || layout?.canPlacePost(document, hit.position, post) != true) return dropDrag()
        val anchor = anchoring { anchors.hold(hit.result.createAnchor()) } ?: return dropDrag()
        dragHit = hit // It stays there behind the question.
        val moved = FenceCore.fold(liveOperations(anchorMode))
        val tooWide = moved.gates.filter { gate ->
            (gate.spec.startPostId == post || gate.spec.endPostId == post) && layout?.gateFit(moved, gate.spec) == GateFit.TOO_SHORT
        }.map { it.id }
        fun move() {
            dropDrag()
            removeGates { it.id in tooWide }
            val id = newId()
            held[id] = anchor
            record(Operation.MovePost(id, post, hit.position))
            logHit("move", post, hit)
        }
        if (tooWide.isEmpty()) move() else Questions.moveTooClose(this, ::dropDrag, ::move)
    }

    private fun dropDrag() {
        draggedPost = null
        dragPoint = null
        dragHit = null
        fenceDirty = true
    }

    /** The placed post whose middle or foot is drawn nearest to a screen point. */
    private fun postAt(x: Float, y: Float): String? {
        val reach = 48 * resources.displayMetrics.density
        fun distance(p: Vec3) = project(p)?.let { (sx, sy) -> hypot(sx - x, sy - y) } ?: Float.MAX_VALUE
        val middle = Vec3(0f, (layout?.panelHeight ?: 0f) / 2, 0f)
        return document.posts.values
            .map { it.id to minOf(distance(it.position), distance(it.position + middle)) }
            .filter { it.second < reach }.minByOrNull { it.second }?.first
    }

    private fun project(p: Vec3): Pair<Float, Float>? {
        val clip = FloatArray(4)
        Matrix.multiplyMV(clip, 0, viewProjection, 0, floatArrayOf(p.x, p.y, p.z, 1f), 0)
        if (clip[3] <= 0f) return null
        return (clip[0] / clip[3] + 1) / 2 * width to (1 - clip[1] / clip[3]) / 2 * height
    }

    // ---- options ----

    protected fun nextAnchorMode() {
        anchorMode = AnchorMode.entries[(anchorMode.ordinal + 1) % AnchorMode.entries.size]
        logPosts("mode")
        updateLayout()
    }

    /** Three rows of ten panels in front of the user, for frame rate and heat. */
    protected fun stressTest() {
        val session = session ?: return
        val hit = reticle ?: return toast("Aim at the ground first")
        val points = List(6) { hit.position + Vec3((it % 2 - 0.5f) * 10 * PANEL_WIDTH, 0f, -(it / 2) * 2f) }
        // All anchors first, so that a failure leaves nothing half built.
        val posts = anchoring {
            points.map { session.createAnchor(Pose.makeTranslation(it.x, it.y, it.z)) }.map(anchors::hold)
        } ?: return
        if (openRun().size >= 2) record(Operation.StartNewRun(newId()))
        posts.forEachIndexed { i, post ->
            val id = newId()
            held[id] = post
            record(Operation.PlacePost(id, points[i]))
            if (i % 2 == 1) record(Operation.StartNewRun(newId()))
        }
        log("stress")
    }

    // ---- photo ----

    protected fun photo() {
        if (takingPhoto || !renderer.isReady) return
        if (!found) return toast("Wait until the fence is back in place")
        takingPhoto = true
        takingPhoto()
        // A few frames later the reticle and lines are off the screen.
        main.postDelayed({
            val pose = cameraPose?.takeIf { renderer.isReady }?.let(::holdPose)
            if (pose == null) {
                takingPhoto = false
                return@postDelayed
            }
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            PixelCopy.request(surface, bitmap, { result ->
                if (isDestroyed) return@request
                val photoId = newId()
                if (result != PixelCopy.SUCCESS) return@request photoDone(photoId, pose, "copy $result")
                photoTaken(bitmap)
                files.execute {
                    val error = save(bitmap, photoId)
                    main.post { if (!isDestroyed) photoDone(photoId, pose, error) }
                }
            }, main)
        }, 150)
    }

    private fun photoDone(photoId: String, pose: HeldPose, error: String?) {
        takingPhoto = false
        if (error == null) {
            val id = newId()
            heldPhotos[id] = pose
            record(Operation.TakePhoto(id, photoId, FloatArray(16)))
        }
        log("photo", "saved" to (error == null), "error" to error)
        if (error != null) toast("Unable to save photo")
    }

    protected fun deletePhoto(id: String) {
        operations.removeAll { it.id == id }
        heldPhotos.remove(id)
    }

    /** Into the device's gallery; [done] hears whether that worked. */
    protected fun savePhotos(photos: List<PhotoPanel.Photo>, done: (Boolean) -> Unit) = files.execute {
        val saved = PhotoSharing.save(this, photos.map { it.file })
        main.post { if (!isDestroyed) done(saved) }
    }

    /** All but those that went to the caller, who owns them. */
    private fun deleteUnusedPhotos() {
        val folder = photoFolder ?: return
        folder.listFiles().orEmpty().filter { it !in delivered }.forEach { it.delete() }
        folder.delete() // Stays when there is something in it.
    }

    /** Hangs the photo's viewpoint on what the nearest post hangs on, so both follow the same corrections. */
    private fun holdPose(pose: Pose): HeldPose? = anchoring {
        val nearest = livePosts().values.filter { post -> AnchorMode.entries.all { post.state(it) == TrackingState.TRACKING } }
            .minByOrNull { (it.position(anchorMode) - pose.position()).length() }
        val own = if (nearest == null) checkNotNull(session).createAnchor(pose) else null
        HeldPose(pose) { mode -> own ?: nearest!!.anchor(mode).anchor }
    }

    private fun photoFile(photoId: String) = File(photoFolder, "$photoId.jpg")

    /** Into the folder whose files go back to the caller. Returns what went wrong. */
    private fun save(bitmap: Bitmap, photoId: String): String? = try {
        val folder = photoFolder ?: File(cacheDir, "arcsite_reality/${newId()}").also { photoFolder = it }
        folder.mkdirs()
        photoFile(photoId).outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        null
    } catch (e: IOException) {
        e.toString()
    }

    // ---- finish ----

    /** The fence as it is this moment, or null with a message when it cannot be exported. */
    private fun finalDocument(): FenceCore.Document? {
        if (takingPhoto) {
            toast("Saving the photo. Try again in a moment.")
            return null
        }
        if (livePosts().values.any { it.state(anchorMode) == TrackingState.STOPPED }) {
            toast(postsLostMessage)
            return null
        }
        if (!found && livePosts().isNotEmpty()) {
            toast("Some posts have lost their place. Point at the fence and try again.")
            return null
        }
        // A photo may hang on a post that was undone or moved since.
        val photos = operations.filterIsInstance<Operation.TakePhoto>().associate { it.id to heldPhotos.getValue(it.id).state(anchorMode) }
        if (photos.values.any { it == TrackingState.PAUSED }) {
            toast("A photo's position is not back yet. Point at the fence and try again.")
            return null
        }
        val lost = photos.filterValues { it == TrackingState.STOPPED }.keys
        if (lost.isNotEmpty()) toast("${lost.size} photo positions are lost and will be left out")
        return FenceCore.fold(liveOperations(anchorMode).filter { it.id !in lost })
    }

    protected fun done() {
        finalDocument() ?: return
        // Checked again: tracking may have been lost behind the dialog.
        fun confirm() = Questions.finish(this) { finalDocument()?.let(::export) }
        if (openRun().size == 1) Questions.finishWithSinglePost(this, ::confirm) else confirm()
    }

    private fun export(document: FenceCore.Document) {
        val output = FenceExporter.export(document, layout ?: return, look?.fenceStyle ?: return)
        val photos = output.snapshots.map { snapshot -> snapshot.photoIds.map { photoFile(it).path } }
        photos.flatten().mapTo(delivered, ::File)
        deliver(output, ArFence.finished(output.regularized().toJson(), photos))
    }

    /** Hands [result] to whoever opened the screen, and closes it. */
    protected open fun deliver(output: FenceOutput, result: Intent) {
        logPosts("finish")
        setResult(RESULT_OK, result)
        finish()
    }

    /** Closes without a result; asks first when there is something to lose, pointing at [button]. */
    protected fun discard(button: View? = null) = if (operations.isEmpty()) finish() else Questions.discard(this, button, ::finish)

    // ---- figures ----

    /** Where each kind of anchor says every post is, to compare them with a tape measure. */
    protected fun logPosts(event: String) {
        if (!isLogging) return
        val live = livePosts()
        val modes = AnchorMode.entries.associate { mode ->
            mode.name to FenceCore.fold(liveOperations(mode)).let { doc ->
                mapOf(
                    "posts" to doc.posts.mapValues { it.value.position },
                    // Which anchor each post hangs on: the same name in two modes means the same measurement.
                    "hangsOn" to live.mapValues { it.value.anchor(mode).name },
                    "states" to live.mapValues { it.value.state(mode).name },
                    "lengths" to doc.runs.map { run ->
                        run.zipWithNext { a, b -> (doc.posts.getValue(b).position - doc.posts.getValue(a).position).length() }
                    },
                )
            }
        }
        log(event, "drawn" to anchorMode.name, "cameraTracking" to cameraTracking, "found" to found, "anchors" to modes)
    }

    /** Why the fence cannot be seen or changed now, if the user can do something about it. */
    protected val trouble: String?
        get() = when {
            !cameraTracking -> latestFrame?.let { hint(it.camera.trackingFailureReason) }
            !found && livePosts().values.any { it.state(anchorMode) == TrackingState.STOPPED } -> postsLostMessage
            !found -> FINDING
            settling && stage == Stage.POSTS -> SETTLING
            else -> null
        }

    private fun message(): String {
        val hit = reticle
        return trouble ?: when {
            !cameraTracking -> "Starting AR. Move the phone slowly."
            stage == Stage.PICK_GATE -> "Aim at the fence where the gate goes"
            stage == Stage.ADJUST_GATE -> if (gateFits) "Slide the gate into place" else "This fence section is shorter than the gate"
            hit == null -> "Move the phone slowly and point at the ground"
            hit.result.distance > FAR_HIT -> "Far away: walk closer for a better position"
            else -> "Aim at the ground where a post goes"
        }
    }

    /** From the last post of the open run to where the camera aims. */
    protected val aimLength: Float?
        get() {
            val hit = reticle ?: return null
            val last = openRun().lastOrNull()?.let { document.posts[it] }?.position ?: return null
            return (hit.position - last).length()
        }

    protected val sectionLengths: List<Float>
        get() = document.runs.flatMap { run ->
            run.zipWithNext { a, b -> (document.posts.getValue(b).position - document.posts.getValue(a).position).length() }
        }

    private fun hint(reason: TrackingFailureReason) = when (reason) {
        TrackingFailureReason.INSUFFICIENT_LIGHT -> "Too dark"
        TrackingFailureReason.EXCESSIVE_MOTION -> "Move slower"
        TrackingFailureReason.INSUFFICIENT_FEATURES -> "Point at something with more detail"
        TrackingFailureReason.CAMERA_UNAVAILABLE -> "Another app is using the camera"
        else -> null
    }

    protected companion object {
        private const val FINDING = "Finding the fence again. Point at where you placed it."
        private const val SETTLING = "Some anchors are not back yet. Point at the posts placed before."
        const val NEAR = 0.05f
        const val FAR = 100f
        const val PANEL_WIDTH = 1.8288f // 6 ft
        const val GATE_WIDTH = 1.2192f // 4 ft
        /** Beyond this a hit is shown as doubtful, never blocked. To be set from the field test. */
        const val FAR_HIT = 5f
        val WHITE = floatArrayOf(1f, 1f, 1f, 1f)
        val AMBER = floatArrayOf(1f, 0.55f, 0f, 1f)
    }
}
