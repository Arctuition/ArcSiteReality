package com.arcsite.reality.fence

/**
 * Smaller copies of a cut-out mask. Plain averaging takes thin wires below the cut-off, and a chain link fence would vanish a few
 * metres away; so every level is scaled until as much of it passes the cut-off as in the full picture. That is measured as it is drawn,
 * between the pixels too: a diagonal wire one pixel wide is weakest there and would fall apart into dots.
 */
object MaskMipmaps {
    /** Below this the pattern is gone, and what is left would be either solid or empty. */
    private const val SMALLEST = 8
    private const val STEPS = 4

    /** [alpha] is [size] x [size], a power of two. Returns the levels, the full one first. */
    fun build(alpha: ByteArray, size: Int, cutoff: Float): List<ByteArray> {
        require(size > 0 && size and (size - 1) == 0 && alpha.size == size * size) { "not a square mask of a power of two" }
        val coverage = alpha.count { (it.toInt() and 0xFF) / 255f >= cutoff }.toFloat() / alpha.size
        val levels = mutableListOf(alpha)
        var average = FloatArray(alpha.size) { (alpha[it].toInt() and 0xFF) / 255f }
        var width = size
        while (width > SMALLEST) {
            average = halve(average, width)
            width /= 2
            val scale = scaleFor(between(average, width), coverage, cutoff)
            levels += ByteArray(average.size) { ((average[it] * scale).coerceIn(0f, 1f) * 255f + 0.5f).toInt().toByte() }
        }
        return levels
    }

    private fun halve(from: FloatArray, width: Int) = FloatArray(from.size / 4) { i ->
        val at = i / (width / 2) * 2 * width + i % (width / 2) * 2
        (from[at] + from[at + 1] + from[at + width] + from[at + width + 1]) / 4
    }

    /** The values at a quarter of a pixel apart, where the picture repeats. */
    private fun between(from: FloatArray, width: Int) = FloatArray(from.size * STEPS * STEPS) { i ->
        val x = i % (width * STEPS)
        val y = i / (width * STEPS)
        val fx = (x % STEPS) / STEPS.toFloat()
        val fy = (y % STEPS) / STEPS.toFloat()
        fun at(x: Int, y: Int) = from[y % width * width + x % width]
        val left = x / STEPS
        val top = y / STEPS
        (at(left, top) * (1 - fx) + at(left + 1, top) * fx) * (1 - fy) + (at(left, top + 1) * (1 - fx) + at(left + 1, top + 1) * fx) * fy
    }

    private fun coverage(alpha: FloatArray, scale: Float, cutoff: Float) = alpha.count { it * scale >= cutoff }.toFloat() / alpha.size

    private fun scaleFor(alpha: FloatArray, target: Float, cutoff: Float): Float {
        var low = 0f
        var high = 16f
        repeat(16) {
            val middle = (low + high) / 2
            if (coverage(alpha, middle, cutoff) < target) low = middle else high = middle
        }
        return high
    }
}
