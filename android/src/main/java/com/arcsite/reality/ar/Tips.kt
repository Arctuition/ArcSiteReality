package com.arcsite.reality.ar

internal enum class Tip(val text: String) {
    ADD_POST("Add a Post"),
    ADD_ANOTHER_POST("Add a Corner or End Post"),
    PLACE_GATE("Place a Gate"),
    TAKE_PHOTO("Take Photo"),
}

/** When the tips of the AR screen show. Each appears on one screen only, until the app starts again: [seen] is for all screens. */
internal class Tips(private val seen: MutableSet<Tip> = seenByApp) {
    /** Not to be shown any more on this screen. */
    private val done = seen.toMutableSet()
    private var hasGate = false

    /** For the add button, or with two posts for the gate button. */
    fun forButtons(openPosts: Int, canPlaceGate: Boolean) = when (openPosts) {
        0 -> show(Tip.ADD_POST)
        1 -> show(Tip.ADD_ANOTHER_POST)
        2 -> if (canPlaceGate) show(Tip.PLACE_GATE) else null
        else -> null
    }

    fun forPhoto(openPosts: Int) = if (openPosts >= 3 || hasGate) show(Tip.TAKE_PHOTO) else null

    private fun show(tip: Tip) = tip.takeIf { it !in done }?.also { seen += it }

    /** The user has done what the tip says. */
    fun done(tip: Tip) {
        done += tip
        seen += tip
    }

    fun gateConfirmed() {
        hasGate = true
    }

    private companion object {
        val seenByApp = HashSet<Tip>()
    }
}
