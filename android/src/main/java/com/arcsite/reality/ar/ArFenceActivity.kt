package com.arcsite.reality.ar

import android.graphics.Bitmap
import android.view.View
import android.widget.FrameLayout
import com.arcsite.reality.fence.StyleChoice
import com.arcsite.reality.fence.StylePicker

/** The AR screen the app opens; see [ArFence.intent]. */
class ArFenceActivity : ArFenceScreen() {
    private lateinit var coaching: CoachingView
    private lateinit var controls: FenceControls
    private lateinit var panel: StylePanel
    private lateinit var photoPanel: PhotoPanel
    private lateinit var effect: PhotoEffect
    private lateinit var messages: MessageView
    private var tuningPanel: TuningPanel? = null
    private var picker: StylePicker? = null

    /** What the fence was last restyled with. */
    private var applied: StylePicker? = null

    /** Photos on their way to the gallery, so that a second tap does not save them twice. */
    private val saving = HashSet<String>()

    /** The ground has been seen, so the user knows how to find it. */
    private var started = false

    /** The latest [trouble] or [SEARCHING], and the same once it has lasted for half a second. */
    private var suspicion: String? = null
    private var warning: String? = null

    override fun createControls(): View {
        val screen = this
        coaching = CoachingView(this)
        controls = FenceControls(this, object : FenceControls.Actions {
            override fun close() = screen.discard(controls.close)
            override fun finish() = screen.done()
            override fun undo() = screen.undo()
            override fun photo() = screen.photo()
            override fun openPhotos() {
                photoPanel.show(photos)
                photoPanel.open()
            }
            override fun add() = screen.add()
            override fun gate() = screen.toggleGate()
            override fun style() = screen.openStyles()
            override fun leaveGate() = screen.leaveGate()
            override fun slideGate(fraction: Float) = screen.slideGate(fraction)
            override fun confirmGate() = screen.add()
            override fun newRun() = screen.newRun()
            override fun closePath() = screen.closePath()
        })
        panel = StylePanel(this, object : StylePanel.Actions {
            override fun confirm(choice: StyleChoice?, gate: Int) =
                screen.restyle(choice, gate) { done ->
                    if (done) {
                        applied = picker
                        panel.close()
                    } else {
                        panel.ready()
                    }
                }

            override fun dismissed() = screen.cancelRestyle()
            override fun openPicture(name: String) = screen.openPicture(name)
        })
        photoPanel = PhotoPanel(this, object : PhotoPanel.Actions {
            override fun delete(photo: PhotoPanel.Photo) {
                deletePhoto(photo.id)
                photoPanel.show(photos)
            }

            override fun save(photos: List<PhotoPanel.Photo>) = screen.save(photos)
            override fun share(photos: List<PhotoPanel.Photo>) = PhotoSharing.share(screen, photos.map { it.file })
        })
        tuningPanel = tuning?.let {
            TuningPanel(this, it, object : TuningPanel.Actions {
                override fun changed() = screen.tune()
                override fun opened(open: Boolean) { controls.hasButtons = !open }
            })
        }
        effect = PhotoEffect(this)
        messages = MessageView(this)
        coaching.show(true)
        return FrameLayout(this).apply {
            addView(coaching)
            addView(controls)
            tuningPanel?.let { addView(it) }
            addView(panel)
            addView(effect)
            addView(photoPanel)
            addView(messages)
        }
    }

    private fun openStyles() {
        val next = StylePicker(styles, styleChoice ?: return, applied)
        picker = next
        if (tuningPanel?.isOpen == true) tuningPanel?.open(false)
        panel.open(next, gateChoices.map { it.label }, gateChoice)
    }

    private fun save(all: List<PhotoPanel.Photo>) {
        val photos = all.filter { saving.add(it.id) }
        if (photos.isEmpty()) return
        savePhotos(photos) { saved ->
            saving -= photos.map { it.id }.toSet()
            val many = photos.size > 1
            toast(if (saved) (if (many) "Photos saved" else "Photo saved") else if (many) "Unable to save photos" else "Unable to save photo")
        }
    }

    override fun back() {
        when {
            photoPanel.close() -> Unit
            panel.isOpen -> panel.dismiss()
            tuningPanel?.isOpen == true -> tuningPanel?.open(false)
            stage == Stage.POSTS -> discard(controls.close)
            else -> super.back()
        }
    }

    override fun toast(text: String) = messages.show(text)
    override fun takingPhoto() = effect.flash()
    override fun photoTaken(picture: Bitmap) = effect.shrink(picture)

    override fun updateStatus(message: String, frameTimeNanos: Long) {
        val now = trouble ?: SEARCHING.takeIf { !cameraTracking }
        warning = now.takeIf { it == suspicion }
        suspicion = now
    }

    override fun updateControls() {
        started = started || reticle != null
        coaching.show(!started || warning == SEARCHING)
        tuningPanel?.let {
            it.show(look?.kit)
            if (stage != Stage.POSTS) it.visibility = View.GONE else if (look != null) it.visibility = View.VISIBLE
        }
        val photos = photos
        if (photoPanel.isOpen) photoPanel.show(photos) // One may come in after it was opened.
        // A screen reader would find the buttons behind the panel too.
        controls.importantForAccessibility =
            if (panel.isOpen || photoPanel.isOpen) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        val gaps = gateGaps
        controls.show(
            FenceControls.State(
                mode = when (stage) {
                    Stage.POSTS -> FenceControls.Mode.POSTS
                    Stage.PICK_GATE -> FenceControls.Mode.PICK_GATE
                    Stage.ADJUST_GATE -> FenceControls.Mode.ADJUST_GATE
                },
                message = warning?.takeIf { it != SEARCHING } ?: when (stage) {
                    Stage.POSTS -> aimLength?.takeIf { canAdd }?.let(::length)
                    Stage.PICK_GATE -> "Place the gate"
                    Stage.ADJUST_GATE -> null
                },
                canAdd = canAdd,
                canUndo = canUndo,
                openPosts = openPostCount,
                hasSections = document.runs.isNotEmpty(),
                hasStyles = styles.isNotEmpty(),
                hasGates = gateChoices.isNotEmpty(),
                hasPhotos = locationPhotos,
                photoCount = photos.size,
                lastPhoto = photos.lastOrNull()?.file,
                gateFraction = gateFraction,
                gateSlides = gateSlides,
                gateLeft = gaps?.first?.let(::length).orEmpty(),
                gateRight = gaps?.second?.let(::length).orEmpty(),
            ),
        )
    }

    private companion object {
        /** ARCore looks for its place without saying what is in its way, as at the start. */
        const val SEARCHING = ""
    }
}
