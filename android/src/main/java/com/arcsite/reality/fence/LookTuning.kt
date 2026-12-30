package com.arcsite.reality.fence

import java.util.EnumMap
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/** What the development panel can change, with the look the app ships with as the default. See docs/look-tuning.md. */
enum class LookValue(
    val key: String,
    val label: String,
    val section: Section,
    val default: Float,
    val max: Float = 1f,
    val min: Float = 0f,
    val step: Float = 0.05f,
    /** Follows the number when it is shown, or stands before it if it is a times sign; null for a switch, which is 0 or 1. */
    val unit: String? = "",
) {
    ENVIRONMENT_LIGHT("environmentLight", "Environment light", Section.LIGHT, 1f, 4f, unit = "×"),
    SUN("sun", "Sun", Section.LIGHT, 1f, unit = null),
    SUN_STRENGTH("sunStrength", "Sun strength", Section.LIGHT, 1f, 4f, unit = "×"),
    SUN_FOLLOWS_CAMERA("sunFollowsCamera", "Sun direction from AR", Section.LIGHT, 1f, unit = null),
    SUN_HEADING("sunHeading", "Sun heading", Section.LIGHT, 45f, 360f, step = 1f, unit = "°"),
    SUN_HEIGHT("sunHeight", "Sun height", Section.LIGHT, 50f, 90f, 5f, 1f, "°"),
    ENVIRONMENT_TEXTURING("environmentTexturing", "Reflections from the camera", Section.LIGHT, 0f, unit = null),

    FENCE_SHADOW("fenceShadow", "Shadow on the fence", Section.SHADOW, 1f, unit = null),
    GROUND_SHADOW("groundShadow", "Shadow on the ground", Section.SHADOW, 1f, unit = null),
    GROUND_SHADOW_STRENGTH("groundShadowStrength", "Ground shadow strength", Section.SHADOW, 0.45f),
    AMBIENT_OCCLUSION("ambientOcclusion", "Dark corners (SSAO)", Section.SHADOW, 0f, 2f),

    COLOR_BRIGHTNESS("colorBrightness", "Colour brightness", Section.MATERIAL, 1f, 1.6f, 0.4f, unit = "×"),
    METAL("metal", "Metal", Section.MATERIAL, 1f, 1.5f, unit = "×"),
    ROUGHNESS("roughness", "Roughness", Section.MATERIAL, 0f, 0.6f, -0.6f),

    BOARD_EDGES("boardEdges", "Dark board edges", Section.DETAIL, 0f),
    BOARD_EDGE_WIDTH("boardEdgeWidth", "Edge width", Section.DETAIL, 12f, 30f, 2f, 1f, " mm"),
    WOOD_GRAIN("woodGrain", "Wood grain", Section.DETAIL, 0f);

    enum class Section(val title: String) { LIGHT("Light"), SHADOW("Shadow"), MATERIAL("Material"), DETAIL("Detail") }

    val isSwitch get() = unit == null

    /** The nearest value the panel can show. */
    fun fit(value: Float): Float = ((value / step).roundToInt() * step * 100).roundToInt().div(100f).coerceIn(min, max)

    fun text(value: Float): String {
        if (unit == null) return if (value > 0f) "On" else "Off"
        val number = if (step >= 1f) "${value.roundToInt()}" else "%.2f".format(java.util.Locale.US, value)
        return if (unit == "×") unit + number else (if (min < 0f && value > 0f) "+" else "") + number + unit
    }
}

/** The values that differ from their defaults. */
class LookTuning {
    private val changed = EnumMap<LookValue, Float>(LookValue::class.java)

    operator fun get(value: LookValue): Float = changed[value] ?: value.default
    fun isOn(value: LookValue) = this[value] > 0f

    operator fun set(value: LookValue, to: Float) {
        val fitted = value.fit(to)
        if (fitted == value.default) changed.remove(value) else changed[value] = fitted
    }

    fun isChanged(value: LookValue) = value in changed
    val isDefault get() = changed.isEmpty()
    fun reset(value: LookValue) { changed.remove(value) }
    fun resetAll() = changed.clear()

    /** By key, a Boolean for a switch and a Double for the rest: for storing and for the clipboard. */
    fun toMap(): Map<String, Any> = changed.entries.associate { (value, now) ->
        value.key to if (value.isSwitch) now > 0f else now.toString().toDouble()
    }

    /** Unknown keys and wrong types are left out, numbers out of range are clamped. */
    fun load(stored: Map<String, *>) {
        resetAll()
        for (value in LookValue.entries) when (val found = stored[value.key]) {
            is Boolean -> if (value.isSwitch) this[value] = if (found) 1f else 0f
            is Number -> if (!value.isSwitch && found.toFloat().isFinite()) this[value] = found.toFloat().coerceIn(value.min, value.max)
        }
    }

    /** Why changing [value] would show nothing on [kit] now, or null. */
    fun hint(value: LookValue, kit: FenceKit): String? = when (value) {
        LookValue.SUN_STRENGTH, LookValue.SUN_FOLLOWS_CAMERA, LookValue.FENCE_SHADOW, LookValue.GROUND_SHADOW -> "Needs the sun".unless(isOn(LookValue.SUN))
        LookValue.SUN_HEADING, LookValue.SUN_HEIGHT ->
            "Needs the sun".unless(isOn(LookValue.SUN)) ?: "Direction is from AR".unless(!isOn(LookValue.SUN_FOLLOWS_CAMERA))
        LookValue.GROUND_SHADOW_STRENGTH ->
            "Needs the sun".unless(isOn(LookValue.SUN)) ?: "Needs the shadow".unless(isOn(LookValue.GROUND_SHADOW))
        LookValue.METAL -> "Metal styles only".unless(kit.panel.parts.any { kit.materials[it.material].metallic > 0f })
        LookValue.BOARD_EDGES -> "Style has no boards".unless(BoardDetail.hasBoards(kit))
        LookValue.BOARD_EDGE_WIDTH ->
            "Style has no boards".unless(BoardDetail.hasBoards(kit)) ?: "Needs dark edges".unless(isOn(LookValue.BOARD_EDGES))
        LookValue.WOOD_GRAIN -> "Wood styles only".unless(BoardDetail.hasGrain(kit))
        else -> null
    }

    private fun String.unless(fine: Boolean) = takeUnless { fine }

    /** Towards the sun the user has set: heading 0 is -Z, where the camera looked when AR started, and 90 is +X. */
    fun sunDirection(): Vec3 {
        val heading = this[LookValue.SUN_HEADING] * PI.toFloat() / 180
        val height = this[LookValue.SUN_HEIGHT] * PI.toFloat() / 180
        return Vec3(sin(heading) * cos(height), sin(height), -cos(heading) * cos(height))
    }
}
