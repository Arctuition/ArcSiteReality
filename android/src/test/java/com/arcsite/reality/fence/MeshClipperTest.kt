package com.arcsite.reality.fence

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.sqrt

class MeshClipperTest {
    // A unit square in XY made of two triangles; u follows x, v follows y.
    private val positions = floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 1f, 1f, 0f, 0f, 1f, 0f)
    private val normals = floatArrayOf(0f, 0f, 1f, 1f, 0f, 0f, 1f, 0f, 0f, 0f, 0f, 1f)
    private val uvs = floatArrayOf(0f, 0f, 1f, 0f, 1f, 1f, 0f, 1f)
    private val indices = intArrayOf(0, 1, 2, 0, 2, 3)

    private fun clip(clipX: Float) = MeshClipper.clip(positions, normals, uvs, indices, clipX)

    private fun signedArea(mesh: ClippedMesh): Float = mesh.indices.toList().chunked(3).sumOf { (a, b, c) ->
        val p = mesh.positions
        val area = (p[b * 3] - p[a * 3]) * (p[c * 3 + 1] - p[a * 3 + 1]) - (p[c * 3] - p[a * 3]) * (p[b * 3 + 1] - p[a * 3 + 1])
        area / 2.0
    }.toFloat()

    @Test
    fun keepsEverythingPastTheEdge() {
        val mesh = clip(2f)
        assertArrayEquals(IntArray(6) { it }, mesh.indices)
        assertArrayEquals(indices.flatMap { positions.slice(it * 3..it * 3 + 2) }.toFloatArray(), mesh.positions, 0f)
        assertArrayEquals(indices.flatMap { uvs.slice(it * 2..it * 2 + 1) }.toFloatArray(), mesh.uvs, 0f)
    }

    @Test
    fun removesEverythingBeforeTheEdge() {
        val mesh = clip(-1f)
        assertEquals(0, mesh.indices.size + mesh.positions.size + mesh.normals.size + mesh.uvs.size)
    }

    @Test
    fun cutKeepsAreaWindingAndAttributes() {
        for (clipX in listOf(0.1f, 0.25f, 0.5f, 0.9f)) {
            val mesh = clip(clipX)
            assertEquals(clipX, signedArea(mesh), 1e-5f)
            for (i in mesh.indices) {
                assertTrue(mesh.positions[i * 3] <= clipX + 1e-4f)
                assertEquals(mesh.positions[i * 3], mesh.uvs[i * 2], 1e-6f)
                assertEquals(mesh.positions[i * 3 + 1], mesh.uvs[i * 2 + 1], 1e-6f)
                val n = mesh.normals.slice(i * 3..i * 3 + 2)
                assertEquals(1f, sqrt(n.fold(0f) { sum, v -> sum + v * v }), 1e-5f)
            }
        }
    }

    @Test
    fun verticesWithinToleranceAreNotCut() {
        val mesh = clip(1f - 0.5e-4f)
        assertEquals(6, mesh.indices.size)
        assertEquals(1f, mesh.positions.max(), 0f)
    }

    @Test
    fun oppositeNormalsAtTheCutFallBackToTheStart() {
        val mesh = MeshClipper.clip(
            floatArrayOf(0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f, 0f),
            floatArrayOf(0f, 0f, 1f, 0f, 0f, -1f, 0f, 0f, 1f),
            FloatArray(6), intArrayOf(0, 1, 2), 0.5f,
        )
        assertTrue(mesh.normals.all { it.isFinite() })
        assertEquals(6, mesh.indices.size)
    }

    /** Seven turned boxes, whole and cut by the iOS side's ARFenceClipper. */
    @Test
    fun matchesSwift() {
        fun Json.floats(name: String) = list(name).map { (it as Double).toFloat() }.toFloatArray()
        val fixture = JsonParser(checkNotNull(javaClass.getResource("/fence/clip.json")).readText()).parse() as Json
        val whole = fixture.map("whole")
        val points = whole.floats("positions")
        for (cut in fixture.list("cuts").map { it as Json }) {
            val mesh = MeshClipper.clip(points, whole.floats("normals"), whole.floats("uvs"), IntArray(points.size / 3) { it }, cut.float("clipX"))
            assertArrayEquals(cut.floats("positions"), mesh.positions, 1e-4f)
            assertArrayEquals(cut.floats("normals"), mesh.normals, 1e-4f)
            assertArrayEquals(cut.floats("uvs"), mesh.uvs, 1e-4f)
        }
    }

    @Test
    fun missingAttributesGetDefaults() {
        val mesh = MeshClipper.clip(positions, FloatArray(0), FloatArray(0), indices, 0.5f)
        assertEquals(0.5f, signedArea(mesh), 1e-5f)
        assertTrue(mesh.uvs.all { it == 0f })
        assertTrue(mesh.normals.toList().chunked(3).all { it == listOf(0f, 1f, 0f) })
    }

    @Test
    fun growsPastTheFirstBuffer() {
        val many = IntArray(6 * 2000) { indices[it % 6] }
        val mesh = MeshClipper.clip(positions, normals, uvs, many, 0.5f)
        assertEquals(1000f, signedArea(mesh), 0.01f)
    }
}
