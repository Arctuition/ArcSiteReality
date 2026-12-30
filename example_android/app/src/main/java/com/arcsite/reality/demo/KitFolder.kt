package com.arcsite.reality.demo

import android.os.Handler
import android.os.Looper
import com.arcsite.reality.ar.FenceStylist
import com.arcsite.reality.fence.BadKitException
import com.arcsite.reality.fence.FenceColor
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.FenceStyle
import com.arcsite.reality.fence.KitMaterial
import com.arcsite.reality.fence.StyleChoice
import com.arcsite.reality.fence.choice
import java.io.File
import java.io.InputStream
import kotlin.math.pow
import kotlin.math.roundToInt

/** Stands in for the app and its engine: offers the kits of [MainActivity.kitFiles], and the pictures of the same names in files/pictures. */
class KitFolder(files: List<File>, private val pictures: File?) : FenceStylist {
    private val kits: Map<StyleChoice, File>
    override val styles: List<FenceStyle>

    init {
        val read = files.mapNotNull { file ->
            try {
                file to FenceKit.read(file)
            } catch (e: BadKitException) {
                null
            }
        }
        kits = read.associate { (file, kit) -> kit.choice to file }
        styles = read.groupBy { (_, kit) -> kit.styleId }.map { (id, ofStyle) ->
            val heights = ofStyle.map { (_, kit) -> kit.choice.heightFt }.distinct().sorted()
            val colors = ofStyle.groupBy { (_, kit) -> kit.color }.map { (color, ofColor) ->
                val names = ofColor.associate { (file, kit) -> kit.choice.heightFt to "$id/${file.nameWithoutExtension}.webp" }
                FenceColor(color, swatch(ofColor.first().second.materials.first()), heights.map { names[it].orEmpty() })
            }
            FenceStyle(id, id.split('-').joinToString(" ") { it.replaceFirstChar(Char::uppercase) }, heights, if (6 in heights) 6 else heights.last(), colors)
        }
    }

    /** The kit has linear light. */
    private fun swatch(material: KitMaterial) = material.baseColor.fold(0xFF) { rgb, linear ->
        (rgb shl 8) or (255 * linear.pow(1 / 2.2f)).roundToInt()
    }

    override fun makeKit(choice: StyleChoice, answer: (Result<String>) -> Unit) {
        // About as long as it takes to see that the panel waits.
        Handler(Looper.getMainLooper()).postDelayed({
            answer(kits[choice]?.let { Result.success(it.path) } ?: Result.failure(Exception("There is no kit for ${choice.color}, ${choice.heightFt} ft.")))
        }, 300)
    }

    override fun openPicture(name: String): InputStream = File(pictures, name).inputStream()
}
