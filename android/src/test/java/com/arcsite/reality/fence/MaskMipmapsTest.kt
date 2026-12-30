package com.arcsite.reality.fence

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class MaskMipmapsTest {
    @Test
    fun wiresKeepTheirShareOfThePicture() {
        // One diamond of chain link, as in chain_link.png; the wire covers about a ninth of the picture.
        val size = 256
        val mask = ByteArray(size * size) { if (abs(abs(it % size - 128) + abs(it / size - 128) - 124) <= 7) -1 else 0 }
        val levels = MaskMipmaps.build(mask, size, 0.5f)
        assertEquals(listOf(256, 128, 64, 32, 16, 8).map { it * it }, levels.map { it.size })
        fun share(level: ByteArray) = level.count { (it.toInt() and 0xFF) >= 127 } / level.size.toFloat()
        for (level in levels.take(4)) assertEquals("${level.size} pixels", share(mask), share(level), 0.06f)
        // Few pixels, all alike: neither solid nor gone is all that can be asked.
        for (level in levels.drop(4)) assertTrue("${level.size} pixels: ${share(level)}", share(level) in 0.05f..0.5f)
    }
}
