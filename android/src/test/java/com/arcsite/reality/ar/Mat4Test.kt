package com.arcsite.reality.ar

import com.arcsite.reality.fence.Bounds
import com.arcsite.reality.fence.Vec3
import org.junit.Assert.assertEquals
import org.junit.Test

class Mat4Test {
    @Test
    fun wallReachesFromPostToPostAndRisesWithTheGround() {
        val panel = Bounds(Vec3(0f, 0.1f, 0.02f), Vec3(2f, 1.9f, 0.06f))
        val wall = Mat4.wall(Vec3(1f, 0f, 1f), Vec3(1f, 0.5f, 4f), panel)
        // The box's lower front corners: +z of the box is the fence's front, here towards -x.
        assertPoint(Vec3(0.94f, 0.1f, 1f), wall, Vec3(-0.5f, -0.5f, 0.5f))
        assertPoint(Vec3(0.94f, 0.6f, 4f), wall, Vec3(0.5f, -0.5f, 0.5f))
        assertPoint(Vec3(0.98f, 2.4f, 4f), wall, Vec3(0.5f, 0.5f, -0.5f))
    }

    private fun assertPoint(expected: Vec3, m: FloatArray, p: Vec3) {
        fun row(i: Int) = m[i] * p.x + m[4 + i] * p.y + m[8 + i] * p.z + m[12 + i]
        assertEquals(expected.x, row(0), 1e-5f)
        assertEquals(expected.y, row(1), 1e-5f)
        assertEquals(expected.z, row(2), 1e-5f)
    }
}
