package com.arcsite.reality.fence

import kotlin.math.sqrt

// Same values as ARCommon in the iOS package.
internal const val FENCE_EPSILON = 1e-4f
internal const val NORMALIZATION_EPSILON = 1e-6f
internal const val LENGTH_SQUARED_EPSILON = 1e-8f

data class Vec3(val x: Float, val y: Float, val z: Float) {
    operator fun plus(other: Vec3) = Vec3(x + other.x, y + other.y, z + other.z)
    operator fun minus(other: Vec3) = Vec3(x - other.x, y - other.y, z - other.z)
    operator fun times(scale: Float) = Vec3(x * scale, y * scale, z * scale)
    fun dot(other: Vec3): Float = x * other.x + y * other.y + z * other.z
    fun length(): Float = sqrt(dot(this))
    fun lengthXZ(): Float = sqrt(x * x + z * z)
}

data class Bounds(val min: Vec3, val max: Vec3) {
    val size: Vec3 get() = max - min
    val center: Vec3 get() = (min + max) * 0.5f
}

data class StyleBounds(val panel: Bounds, val post: Bounds, val gate: Bounds)
