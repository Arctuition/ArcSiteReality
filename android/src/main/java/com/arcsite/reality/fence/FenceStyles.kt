package com.arcsite.reality.fence

import kotlin.math.roundToInt

/** [swatch] is ARGB. [pictures] has one for each of the style's heights, in the same order. */
class FenceColor(val name: String, val swatch: Int, val pictures: List<String>)

/** A style the user can change to inside AR, as lib/arcsite_reality.dart sends it. The default colour comes first. */
class FenceStyle(val id: String, val name: String, val heightsFt: List<Int>, val defaultHeightFt: Int, val colors: List<FenceColor>) {
    fun color(name: String): FenceColor = colors.firstOrNull { it.name == name } ?: colors.first()
    fun height(feet: Int): Int = if (feet in heightsFt) feet else defaultHeightFt

    companion object {
        /** From the channel's "styles". Leaves out what cannot be offered. */
        fun list(value: Any?): List<FenceStyle> = (value as? List<*>).orEmpty().mapNotNull(::style)

        private fun style(value: Any?): FenceStyle? {
            val map = value as? Map<*, *> ?: return null
            val id = map["id"] as? String ?: return null
            val heights = (map["heightsFt"] as? List<*>).orEmpty().mapNotNull { (it as? Number)?.toInt() }
            val colors = (map["colors"] as? List<*>).orEmpty().mapNotNull(::color)
            if (heights.isEmpty() || colors.isEmpty()) return null
            val height = (map["defaultHeightFt"] as? Number)?.toInt()?.takeIf { it in heights } ?: heights.first()
            return FenceStyle(id, map["name"] as? String ?: id, heights, height, colors)
        }

        private fun color(value: Any?): FenceColor? {
            val map = value as? Map<*, *> ?: return null
            val rgb = (map["swatch"] as? String)?.removePrefix("#")?.toIntOrNull(16) ?: 0x808080
            return FenceColor(map["name"] as? String ?: return null, rgb or OPAQUE, (map["pictures"] as? List<*>).orEmpty().map { it as? String ?: "" })
        }

        private const val OPAQUE = 0xFF shl 24
    }
}

data class StyleChoice(val styleId: String, val color: String, val heightFt: Int)

val FenceKit.choice get() = StyleChoice(styleId, color, heightFt.roundToInt())

/**
 * What the user picks from [styles], starting from the fence as it is. Another style keeps the picked colour and height where it
 * offers them and has its defaults otherwise; what was picked comes back with a style that offers it again. That goes on after a
 * restyle when [last] is the picker it came from.
 */
class StylePicker(val styles: List<FenceStyle>, current: StyleChoice, last: StylePicker? = null) {
    private var color = current.color
    private var heightFt = current.heightFt

    /** Null while the fence has a style that is not among [styles]. */
    var style = styles.firstOrNull { it.id == current.styleId }
        private set
    val choice: StyleChoice? get() = style?.let(::choice)

    init {
        if (last?.choice == current) {
            color = last.color
            heightFt = last.heightFt
        }
    }

    /** What picking [style] would give. */
    fun choice(style: FenceStyle) = StyleChoice(style.id, style.color(color).name, style.height(heightFt))

    /** For the card of [style]; null when there is none. */
    fun picture(style: FenceStyle): String? = choice(style).let {
        style.color(it.color).pictures.getOrNull(style.heightsFt.indexOf(it.heightFt))?.takeIf(String::isNotEmpty)
    }

    fun pickStyle(style: FenceStyle) { this.style = style }
    fun pickColor(name: String) { color = name }
    fun pickHeight(feet: Int) { heightFt = feet }
}

class MadeKit(val path: String, val kit: FenceKit)

/**
 * Has a kit made and read, one at a time: after another [start] or a [cancel], what still comes for the one before is ignored.
 * [make] and [read] answer on the thread that calls this, the main one.
 */
class KitChange(
    private val make: (StyleChoice, (Result<String>) -> Unit) -> Unit,
    private val read: (String, (Result<FenceKit>) -> Unit) -> Unit,
) {
    private var current: Any? = null
    val isBusy get() = current != null

    fun start(choice: StyleChoice, done: (Result<MadeKit>) -> Unit) {
        val mine = Any()
        current = mine
        fun finish(result: Result<MadeKit>) {
            current = null
            done(result)
        }
        make(choice) { made ->
            if (current !== mine) return@make
            val path = made.getOrElse { return@make finish(Result.failure(it)) }
            read(path) { kit -> if (current === mine) finish(kit.map { MadeKit(path, it) }) }
        }
    }

    fun cancel() {
        current = null
    }
}
