package com.arcsite.reality.demo

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import com.arcsite.reality.ar.ArFence
import java.io.File
import kotlin.concurrent.thread

/** Starts AR Fence and shows what comes back, like example_ios. */
class MainActivity : Activity() {
    private lateinit var output: TextView
    private lateinit var kits: Spinner
    private lateinit var files: List<File>

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val pad = (16 * resources.displayMetrics.density).toInt()
        output = TextView(this).apply { setTextIsSelectable(true) }
        files = kitFiles(this)
        kits = Spinner(this).apply {
            adapter = ArrayAdapter(context, android.R.layout.simple_spinner_dropdown_item, files.map { it.name })
        }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            setPadding(pad, pad, pad, pad)
            addView(kits)
            fun button(label: String, action: () -> Unit) = addView(Button(context).apply {
                text = label
                setOnClickListener { action() }
            })
            button("Start AR Fence") {
                startActivityForResult(ArFence.intent(context, kit(), locationPhotos = true, screen = FieldTestActivity::class.java), 1)
            }
            button("Start AR Fence as the app shows it") {
                val kit = kit()
                thread {
                    val folder = kitFolder(context)
                    runOnUiThread {
                        ArFence.stylist = folder
                        startActivityForResult(ArFence.intent(context, kit, locationPhotos = true), 1)
                    }
                }
            }
            button("3D preview (no AR)") {
                startActivity(Intent(context, PreviewActivity::class.java).putExtra("kit", kit()).putExtra("controls", "POSTS"))
            }
            addView(ScrollView(context).apply { addView(output) })
        })
        showLastResult("Last result")
    }

    private fun kit(): String = files[kits.selectedItemPosition].path

    @Deprecated("Enough for a demo without androidx")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        ArFence.stylist = null
        when (val outcome = ArFence.outcome(resultCode, data)) {
            is ArFence.Outcome.Finished -> {
                resultFile(this).writeText(outcome.json)
                // This demo has no use for the photos.
                thread { outcome.photos.flatten().forEach { File(it).delete() } }
                showLastResult("Finished")
            }
            is ArFence.Outcome.Failed -> output.text = "${outcome.code}: ${outcome.message}"
            ArFence.Outcome.Cancelled -> output.text = "Cancelled"
        }
    }

    private fun showLastResult(title: String) {
        val file = resultFile(this)
        if (file.exists()) output.text = "$title\n${file.path}\n\n${file.readText()}"
    }

    companion object {
        fun resultFile(activity: Activity) = File(activity.getExternalFilesDir(null), "ar_fence.json")

        /** Reads every kit, which takes a second or two. */
        fun kitFolder(context: Context) = KitFolder(kitFiles(context), context.getExternalFilesDir("pictures"))

        /** Fence kits copied to files/kits (see the README), then the sample, so that there is always one. */
        fun kitFiles(context: Context): List<File> {
            val copied = context.getExternalFilesDir("kits")?.listFiles { file -> file.extension == "kit" }?.sorted().orEmpty()
            return (copied + sampleKit(context)).distinctBy { it.name }
        }

        private const val SAMPLE = "cl-res--black--4ft.kit"
        private var sample: File? = null

        /** Out of the app's assets, because a kit is given as a file. Again at every start, for after an update. */
        @Synchronized
        private fun sampleKit(context: Context): File = sample ?: File(context.filesDir, SAMPLE).also { file ->
            context.assets.open(SAMPLE).use { from -> file.outputStream().use(from::copyTo) }
            sample = file
        }
    }
}
