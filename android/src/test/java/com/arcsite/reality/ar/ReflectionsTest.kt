package com.arcsite.reality.ar

import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ReflectionsTest {
    /** Rows as an image may have them, with room at their ends, and in a buffer that says nothing of its byte order. */
    @Test
    fun facesArePackedWithoutAlphaAndPadding() {
        val faces = List(6) { face ->
            ByteBuffer.allocateDirect(2 * 24).order(ByteOrder.nativeOrder()).apply {
                for (y in 0..1) for (x in 0..1) for (channel in 0..3) putShort(y * 24 + x * 8 + channel * 2, (face * 100 + y * 20 + x * 10 + channel).toShort())
            }.order(ByteOrder.BIG_ENDIAN)
        }
        val packed = Reflections.pack(faces, 2)
        val expected = List(6) { f -> List(2) { y -> List(2) { x -> List(3) { c -> f * 100 + y * 20 + x * 10 + c } } } }.flatten().flatten().flatten()
        assertEquals(expected, List(packed.remaining() / 2) { packed.getShort(it * 2).toInt() })
    }
}
