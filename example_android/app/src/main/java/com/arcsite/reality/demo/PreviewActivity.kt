package com.arcsite.reality.demo

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Choreographer
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.window.OnBackInvokedDispatcher
import com.arcsite.reality.ar.CoachingView
import com.arcsite.reality.ar.FenceControls
import com.arcsite.reality.ar.FenceRenderer
import com.arcsite.reality.ar.KitLook
import com.arcsite.reality.ar.Mat4
import com.arcsite.reality.ar.MessageView
import com.arcsite.reality.ar.Overlay
import com.arcsite.reality.ar.PhotoEffect
import com.arcsite.reality.ar.PhotoPanel
import com.arcsite.reality.ar.PhotoSharing
import com.arcsite.reality.ar.Questions
import com.arcsite.reality.ar.SharedGl
import com.arcsite.reality.ar.StylePanel
import com.arcsite.reality.ar.TuningPanel
import com.arcsite.reality.fence.FenceCore
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.GateRefit
import com.arcsite.reality.fence.KitChange
import com.arcsite.reality.fence.LookTuning
import com.arcsite.reality.fence.Piece
import com.arcsite.reality.fence.StyleChoice
import com.arcsite.reality.fence.StylePicker
import com.arcsite.reality.fence.Vec3
import com.arcsite.reality.fence.choice
import java.io.File
import kotlin.concurrent.thread
import kotlin.math.cos
import kotlin.math.sin

/**
 * The renderer without ARCore, so it also runs on an emulator: a level and a sloped run, a corner, cut last panels,
 * a gate and a mirrored gate. Drag to turn; tap to change the distance. From a rooted emulator:
 *
 *   adb shell am start -n com.arcsite.reality.demo/.PreviewActivity --es kit PATH --es at gate --ef yaw 0.2 --ef distance 4
 *
 * With --es controls POSTS, PICK_GATE or ADJUST_GATE it has the app's buttons, which go through the same steps as in AR but leave
 * the fence as it is; Style changes it to the other kits on the start screen. What else can be shown then:
 *
 *   --ei posts 3 --ei photos 4          posts in the open run, and photos: the first of files/photos
 *   --ez tuning true                    the panel for the look
 *   --ez aim true                       the mark, and the line from the last post
 *   --ez drag true                      a post being moved
 *   --es message TEXT --es toast TEXT   the box above, and the one that goes away again
 *   --ez coaching true
 *   --es ask QUESTION                   discard, finish, single, noGates, tooWide or tooClose
 *   --es picture PATH                   a picture in place of the fence
 */
class PreviewActivity : Activity(), Choreographer.FrameCallback {
    private lateinit var renderer: FenceRenderer
    private lateinit var gl: SharedGl
    private var yaw = 0.5f
    private var pitch = 0.35f
    private var distance = 13f
    private var target = Vec3(0.5f, 0.9f, 0f)
    private var aspect = 1.0
    private var last = 0f to 0f
    private var moved = false

    private var look: KitLook? = null
    private var operations = emptyList<Operation>()
    private var gate = 0
    private var buildMs = 0L
    private var overlays = emptyList<Overlay>()
    private var stylist: KitFolder? = null
    private lateinit var surface: SurfaceView
    private lateinit var controls: FenceControls
    private lateinit var panel: StylePanel
    private lateinit var photoPanel: PhotoPanel
    private lateinit var effect: PhotoEffect
    private lateinit var messages: MessageView
    private var state = FenceControls.State()
    private var photos = emptyList<PhotoPanel.Photo>()
    private var pieces = emptyList<Piece>()
    private val main = Handler(Looper.getMainLooper())
    private val kitChange = KitChange({ choice, answer -> stylist!!.makeKit(choice, answer) }, ::readKit)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        yaw = intent.getFloatExtra("yaw", yaw)
        pitch = intent.getFloatExtra("pitch", pitch)
        distance = intent.getFloatExtra("distance", distance)
        surface = SurfaceView(this)
        gl = SharedGl() // As in AR, where ARCore needs one.
        renderer = FenceRenderer(this, surface, gl.context) { w, h -> aspect = w.toDouble() / h }
        controls = controls()
        panel = StylePanel(this, object : StylePanel.Actions {
            override fun confirm(choice: StyleChoice?, gate: Int) = restyle(choice, gate)
            override fun dismissed() = kitChange.cancel()
            override fun openPicture(name: String) = stylist!!.openPicture(name)
        })
        photoPanel = PhotoPanel(this, object : PhotoPanel.Actions {
            override fun delete(photo: PhotoPanel.Photo) = showPhotos(photos - photo)
            override fun save(photos: List<PhotoPanel.Photo>) {
                thread {
                    val saved = PhotoSharing.save(this@PreviewActivity, photos.map { it.file })
                    main.post { messages.show(if (saved) "Photo saved" else "Unable to save photo") }
                }
            }
            override fun share(photos: List<PhotoPanel.Photo>) = PhotoSharing.share(this@PreviewActivity, photos.map { it.file })
        })
        effect = PhotoEffect(this)
        messages = MessageView(this)
        val picture = intent.getStringExtra("picture")
        setContentView(FrameLayout(this).apply {
            addView(surface)
            if (picture != null) addView(ImageView(context).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                setImageBitmap(BitmapFactory.decodeFile(picture))
            })
            if (!intent.hasExtra("controls")) return@apply
            if (intent.getBooleanExtra("coaching", false)) addView(CoachingView(context).apply { show(true) })
            addView(controls)
            if (intent.getBooleanExtra("tuning", false)) tuningPanel().let {
                addView(it)
                main.post { it.show(kit) }
            }
            addView(panel)
            addView(effect)
            addView(photoPanel)
            addView(messages)
        })
        if (Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, ::back)
        }
        val kit = intent.getStringExtra("kit")?.let(::File) ?: MainActivity.kitFiles(this).first()
        layOut(KitLook(FenceKit.read(kit)))
        if (intent.hasExtra("controls")) showControls()
        if (intent.hasExtra("controls")) thread {
            val folder = MainActivity.kitFolder(this)
            main.post {
                stylist = folder
                update { copy(hasStyles = true) }
                if (intent.getBooleanExtra("panel", false)) openStyles()
                restyleOften(intent.getIntExtra("restyles", 0))
            }
        }
        // To open and close it many times from a script.
        val closeAfter = intent.getIntExtra("closeAfter", 0)
        if (closeAfter > 0) main.postDelayed(::finish, closeAfter.toLong())
    }

    private fun layOut(look: KitLook) {
        val straight = intent.getFloatExtra("run", 0f) // One level run of this length and no gate, for how panels end.
        if (straight > 0) {
            val posts = listOf(Vec3(0f, 0f, 0f), Vec3(straight, 0f, 0f))
            operations = posts.mapIndexed { i, p -> Operation.PlacePost("$i", p) }
            show(look)
            target = Vec3(if (intent.getStringExtra("at") == "end") straight else straight / 2, 0.9f, 0f)
            return
        }
        val posts = listOf(Vec3(-5.5f, 0f, 1f), Vec3(1f, 0f, 1f), Vec3(5f, 1f, -1f), Vec3(5f, 1f, -4.2f))
        gate = intent.getIntExtra("gate", 0)
        val gate = look.kit.gates.getOrNull(gate)
        val width = gate?.width ?: 1.2192f
        operations = posts.mapIndexed { i, p -> Operation.PlacePost("$i", p) } + listOf(
            Operation.PlaceGate("a", GateSpec("0", "1", GatePlacement.OffsetFromStart(4.2f), width)),
            Operation.PlaceGate("b", GateSpec("2", "3", GatePlacement.FlushEnd, width, hingeFlipped = true, facingFlipped = true)),
        ).filter { gate != null }
        show(look)
        when (intent.getStringExtra("at")) {
            "start" -> target = Vec3(-5f, 0.7f, 1f)
            "gate" -> target = Vec3(-1.3f, 0.8f, 1f)
            "corner" -> target = Vec3(1f, 0.8f, 1f)
            "slope" -> target = Vec3(3f, 1.3f, 0f)
            "end" -> target = Vec3(5f, 1.8f, -3.8f)
        }
    }

    private fun show(look: KitLook) {
        this.look = look
        val document = FenceCore.fold(operations)
        val ground = document.runs.map { run -> run.map { document.posts.getValue(it).position } }
        val start = System.nanoTime()
        val kit = look.kit.takeIf { intent.getBooleanExtra("drag", false) }
        val moving = if (kit == null) emptyList() else document.segmentKeysTouching("1")
        pieces = look.layout.pieces(document, emptyList()).filter { it.key == null || it.key !in moving }
        renderer.setFence(look, pieces, ground)
        renderer.highlight = pieces.find { it.postId == "1" }.takeIf { kit != null }
        overlays = moving.map { key ->
            val color = renderer.lit(kit!!.materials[kit.panel.parts[0].material].baseColor, 0.75f)
            Overlay(Mat4.wall(document.posts.getValue(key.startPostId).position, document.posts.getValue(key.endPostId).position, kit.panel.bounds), color)
        } + if (intent.getBooleanExtra("aim", false)) aim() else emptyList()
        buildMs = (System.nanoTime() - start) / 1_000_000
    }

    /** On the ground in front of the first run, in the middle of the screen. */
    private fun aim(): List<Overlay> {
        val white = floatArrayOf(1f, 1f, 1f, 1f)
        val at = Vec3(0.5f, 0f, 3f).also { target = it }
        val mark = Mat4.identity().also { it[12] = at.x; it[13] = at.y; it[14] = at.z }
        return listOf(Overlay(mark, white, Overlay.Shape.AIM), Overlay(Mat4.beam(Vec3(-2f, 0f, 3f), at, 0.001f * distance), white))
    }

    // ---- restyling, as in ArFenceScreen ----

    private val kit get() = look?.kit

    private fun openStyles() {
        val kit = kit ?: return
        panel.open(StylePicker(stylist?.styles ?: return, kit.choice), gateLabels(kit), gate)
    }

    private fun gateLabels(kit: FenceKit) = kit.gates.map { "${it.widthFt.toInt()} ft" }

    private fun restyle(choice: StyleChoice?, gate: Int) {
        val width = kit?.gates?.getOrNull(gate)?.takeIf { gate != this.gate }
        this.gate = gate
        fun apply(look: KitLook) {
            val all = width?.let { look.kit.gates.getOrNull(look.kit.gateIndex(it.leaf, it.width)) }
            operations = GateRefit.plan(operations, FenceCore.fold(operations), look.layout, all).operations
            show(look)
            panel.close()
        }
        if (choice == null || choice == kit?.choice) return apply(look ?: return)
        kitChange.start(choice) { result ->
            result.onSuccess { apply(KitLook(it.kit)) }.onFailure {
                messages.show(it.message.orEmpty())
                panel.ready()
            }
        }
    }

    private fun readKit(path: String, done: (Result<FenceKit>) -> Unit) {
        thread {
            val result = runCatching { FenceKit.read(File(path)) }
            main.post { if (!isDestroyed) done(result) }
        }
    }

    /** To see from a script what many restyles leave in memory. */
    private fun restyleOften(times: Int) {
        val styles = stylist?.styles.orEmpty()
        fun next(count: Int) {
            Log.i("restyle", "$count of $times: ${kit?.choice}, built in $buildMs ms, native ${SessionLog.nativeHeapMb()} MB, ${SessionLog.openFiles()} files")
            if (count == times || isDestroyed) return
            val style = styles[count % styles.size]
            restyle(StylePicker(styles, StyleChoice(style.id, "", 0)).choice, gate)
            main.postDelayed({ next(count + 1) }, 1500)
        }
        if (times > 0 && styles.isNotEmpty()) next(0)
    }

    private fun back() = when {
        photoPanel.close() -> Unit
        panel.isOpen -> panel.dismiss()
        state.mode != FenceControls.Mode.POSTS -> update { copy(mode = FenceControls.Mode.POSTS) }
        else -> finish()
    }

    @Deprecated("Still what Android calls before 13")
    override fun onBackPressed() = back()

    // ---- buttons ----

    private fun controls() = FenceControls(this, object : FenceControls.Actions {
        override fun close() = Questions.discard(this@PreviewActivity, controls.close, ::finish)
        override fun finish() = Questions.finish(this@PreviewActivity, this@PreviewActivity::finish)
        override fun undo() = update { copy(openPosts = openPosts - 1) }
        override fun photo() = takePhoto()
        override fun openPhotos() = photoPanel.open()
        override fun add() = update {
            if (mode == FenceControls.Mode.POSTS) copy(openPosts = openPosts + 1) else copy(mode = FenceControls.Mode.ADJUST_GATE)
        }
        override fun gate() = update { copy(mode = FenceControls.Mode.PICK_GATE) }
        override fun style() = openStyles()
        override fun leaveGate() = update { copy(mode = FenceControls.Mode.POSTS) }
        override fun slideGate(fraction: Float) = update { copy(gateFraction = fraction) }
        override fun confirmGate() = leaveGate()
        override fun newRun() = update { copy(openPosts = 0) }
        override fun closePath() = update { copy(openPosts = 0) }
    })

    /** What follows from the rest of the state is worked out here. */
    private fun update(change: FenceControls.State.() -> FenceControls.State) {
        val next = state.change()
        val left = next.gateFraction * 10
        state = next.copy(
            message = intent.getStringExtra("message") ?: when (next.mode) {
                FenceControls.Mode.POSTS -> if (next.openPosts > 0) "6' 7\"" else null
                FenceControls.Mode.PICK_GATE -> "Place the gate"
                FenceControls.Mode.ADJUST_GATE -> null
            },
            canUndo = next.openPosts > 0,
            hasSections = next.openPosts >= 2,
            gateLeft = "${left.toInt()}' 0\"",
            gateRight = "${10 - left.toInt()}' 0\"",
        )
        controls.show(state)
    }

    private fun showControls() {
        update {
            copy(
                mode = FenceControls.Mode.valueOf(intent.getStringExtra("controls")!!), canAdd = true, hasGates = true, hasPhotos = true,
                openPosts = intent.getIntExtra("posts", 3), gateFraction = 0.25f,
            )
        }
        val files = File(getExternalFilesDir(null), "photos").listFiles().orEmpty().sorted()
        showPhotos(files.take(intent.getIntExtra("photos", 0)).map { PhotoPanel.Photo(it.name, it) })
        intent.getStringExtra("toast")?.let { text -> main.postDelayed({ messages.show(text) }, 1000) }
        intent.getStringExtra("ask")?.let { question -> controls.post { ask(question) } }
    }

    private fun ask(question: String) = when (question) {
        "discard" -> Questions.discard(this, controls.close) {}
        "finish" -> Questions.finish(this) {}
        "single" -> Questions.finishWithSinglePost(this) {}
        "noGates" -> Questions.restyleWithoutGates(this, {}, {})
        "tooWide" -> Questions.restyleTooWide(this, {}, {})
        else -> Questions.moveTooClose(this, {}, {})
    }

    private fun tuningPanel() = LookTuning().let { tuning ->
        TuningPanel(this, tuning, object : TuningPanel.Actions {
            override fun changed() = renderer.tune(tuning)
            override fun opened(open: Boolean) { controls.hasButtons = !open }
        })
    }

    private fun showPhotos(next: List<PhotoPanel.Photo>) {
        photos = next
        photoPanel.show(next)
        update { copy(photoCount = next.size, lastPhoto = next.lastOrNull()?.file) }
    }

    private fun takePhoto() {
        effect.flash()
        val bitmap = Bitmap.createBitmap(surface.width, surface.height, Bitmap.Config.ARGB_8888)
        PixelCopy.request(surface, bitmap, {
            effect.shrink(bitmap)
            val file = File(cacheDir, "preview_${System.nanoTime()}.jpg")
            file.outputStream().use { out -> bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out) }
            showPhotos(photos + PhotoPanel.Photo(file.name, file))
        }, main)
    }

    @Suppress("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.action) {
            MotionEvent.ACTION_DOWN -> moved = false
            MotionEvent.ACTION_MOVE -> {
                yaw -= (event.x - last.first) * 0.005f
                pitch = (pitch + (event.y - last.second) * 0.005f).coerceIn(0.02f, 1.5f)
                moved = true
            }
            MotionEvent.ACTION_UP -> if (!moved) distance = if (distance > 4f) 3f else 13f
        }
        last = event.x to event.y
        return true
    }

    override fun onResume() {
        super.onResume()
        Choreographer.getInstance().postFrameCallback(this)
    }

    override fun onPause() {
        Choreographer.getInstance().removeFrameCallback(this)
        super.onPause()
    }

    override fun onDestroy() {
        kitChange.cancel()
        renderer.destroy()
        gl.destroy()
        super.onDestroy()
    }

    override fun doFrame(frameTimeNanos: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        val eye = target + Vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
        renderer.setPerspective(Mat4.lookAt(eye, target), 55.0, aspect, 0.05, 100.0)
        renderer.setOverlays(overlays)
        renderer.draw(frameTimeNanos)
    }
}
