package com.arcsite.reality.ar

import com.arcsite.reality.fence.Bounds
import com.arcsite.reality.fence.Vec3
import kotlin.math.sqrt

/** Column-major 4x4 matrices. */
object Mat4 {
    fun identity() = floatArrayOf(1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)

    fun columns(x: Vec3, y: Vec3, z: Vec3, t: Vec3) = floatArrayOf(
        x.x, x.y, x.z, 0f, y.x, y.y, y.z, 0f, z.x, z.y, z.z, 0f, t.x, t.y, t.z, 1f,
    )

    /** A unit box (-0.5..0.5) stretched from [a] to [b]. */
    fun beam(a: Vec3, b: Vec3, thickness: Float): FloatArray {
        val x = b - a
        val dir = x * (1f / x.length().coerceAtLeast(1e-6f))
        val up = if (kotlin.math.abs(dir.y) > 0.99f) Vec3(1f, 0f, 0f) else Vec3(0f, 1f, 0f)
        val z = normalize(cross(dir, up))
        val y = cross(z, dir)
        return columns(x, y * thickness, z * thickness, (a + b) * 0.5f)
    }

    /** A unit box stretched along the ground from [a] to [b], upright and as high, deep and far off the line as [panel]. */
    fun wall(a: Vec3, b: Vec3, panel: Bounds): FloatArray {
        val x = b - a
        val across = normalize(Vec3(-x.z, 0f, x.x))
        return columns(
            x, Vec3(0f, panel.size.y, 0f), across * panel.size.z,
            (a + b) * 0.5f + Vec3(0f, panel.center.y, 0f) + across * panel.center.z,
        )
    }

    fun lookAt(eye: Vec3, target: Vec3): FloatArray {
        val z = normalize(eye - target)
        val x = normalize(cross(Vec3(0f, 1f, 0f), z))
        return columns(x, cross(z, x), z, eye)
    }

    fun cross(a: Vec3, b: Vec3) = Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)

    fun normalize(v: Vec3): Vec3 {
        val l = sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
        return v * (1f / l.coerceAtLeast(1e-6f))
    }
}
