package com.arcsite.reality.ar

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TipsTest {
    private val seen = HashSet<Tip>()
    private val tips = Tips(seen)

    @Test
    fun followsThePostsOfTheOpenRun() {
        assertEquals(Tip.ADD_POST, tips.forButtons(0, canPlaceGate = false))
        assertEquals(Tip.ADD_ANOTHER_POST, tips.forButtons(1, canPlaceGate = false))
        assertNull(tips.forButtons(2, canPlaceGate = false))
        assertEquals(Tip.PLACE_GATE, tips.forButtons(2, canPlaceGate = true))
        assertNull(tips.forButtons(3, canPlaceGate = true))
    }

    @Test
    fun photoAfterThreePostsOrTheFirstGate() {
        assertNull(tips.forPhoto(2))
        assertEquals(Tip.TAKE_PHOTO, tips.forPhoto(3))
        tips.gateConfirmed()
        assertEquals(Tip.TAKE_PHOTO, tips.forPhoto(0))
        tips.done(Tip.TAKE_PHOTO)
        tips.gateConfirmed()
        assertNull(tips.forPhoto(3))
    }

    @Test
    fun staysUntilItIsDoneButOnOneScreenOnly() {
        repeat(2) { assertEquals(Tip.ADD_POST, tips.forButtons(0, canPlaceGate = false)) }
        assertNull(Tips(seen).forButtons(0, canPlaceGate = false))
        tips.done(Tip.ADD_POST)
        assertNull(tips.forButtons(0, canPlaceGate = false))
    }
}
