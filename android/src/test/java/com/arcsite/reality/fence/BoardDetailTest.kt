package com.arcsite.reality.fence

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** The fixture's panel is a board of 2 m by 45 cm below a piece of wire. */
class BoardDetailTest {
    private fun kit(change: KitFixture.() -> Unit = {}) = FenceKit.parse(KitFixture().apply(change).bytes())

    /** Linear grey under a point of [mesh], which lies in the plane of its first triangle. */
    private fun BoardDetail.Picture.at(detail: BoardDetail, uvs: FloatArray, positions: FloatArray, x: Float, y: Float): Float {
        // The fixture's corners 0, 1 and 3 are at the lower left, lower right and upper left.
        val across = (x - positions[0]) / (positions[3] - positions[0])
        val up = (y - positions[1]) / (positions[10] - positions[1])
        val u = uvs[0] + across * (uvs[2] - uvs[0]) + up * (uvs[6] - uvs[0])
        val v = uvs[1] + across * (uvs[3] - uvs[1]) + up * (uvs[7] - uvs[1])
        val pixel = (v * detail.height).toInt() * detail.width + (u * detail.width).toInt()
        return (pixels[pixel].toInt() and 0xFF) / 255f
    }

    @Test
    fun edgesAreDarkAndTheMiddleIsNot() {
        val kit = kit()
        val board = kit.panel.parts[0]
        val detail = BoardDetail(kit)
        val uvs = checkNotNull(detail.uvs(board))
        val picture = detail.paint(BoardDetail.Look(edges = 1f, edgeWidthMm = 12f, grain = 0f))
        fun at(x: Float, y: Float) = picture.at(detail, uvs, board.positions, x, y)
        assertEquals(1f, at(1f, 0.25f), 0f)
        assertEquals(1f, at(0.02f, 0.25f), 0f) // 20 mm from the end.
        for ((x, y) in listOf(0.001f to 0.25f, 1.999f to 0.25f, 1f to 0.051f, 1f to 0.499f)) assertTrue("$x $y", at(x, y) < 0.35f)
        // Wider edges reach further.
        val wide = detail.paint(BoardDetail.Look(1f, 30f, 0f))
        assertTrue(wide.at(detail, uvs, board.positions, 0.02f, 0.25f) < 0.95f)
    }

    @Test
    fun brightnessStaysTheSameOnAverage() {
        val kit = kit()
        val board = kit.panel.parts[0]
        val detail = BoardDetail(kit)
        val uvs = checkNotNull(detail.uvs(board))
        for (look in listOf(BoardDetail.Look(1f, 30f, 0f), BoardDetail.Look(0f, 12f, 1f), BoardDetail.Look(0.5f, 12f, 0.5f))) {
            val picture = detail.paint(look)
            var sum = 0f
            for (i in 0 until 200) for (k in 0 until 100) {
                sum += picture.at(detail, uvs, board.positions, 2f * (i + 0.5f) / 200, 0.05f + 0.45f * (k + 0.5f) / 100)
            }
            // The posts and gates have edges and tones of their own.
            assertEquals("$look", 1f, sum / 20000 * picture.brightness, 0.08f)
        }
        assertEquals(1f, detail.paint(BoardDetail.Look(0f, 12f, 0f)).brightness, 1e-6f)
    }

    @Test
    fun wireAndMetalKeepTheirOwn() {
        val kit = kit()
        val detail = BoardDetail(kit)
        assertNotNull(detail.uvs(kit.panel.parts[0]))
        assertNull(detail.uvs(kit.panel.parts[1]))
        val metal = kit { json.getJSONArray("materials").getJSONObject(0).put("metallic", 0.65) }
        assertFalse(BoardDetail.hasBoards(metal))
        assertNull(BoardDetail(metal).uvs(metal.panel.parts[0]))
    }

    @Test
    fun onlyWoodHasGrain() {
        val vinyl = kit { json.put("material", "vinyl") }
        assertTrue(BoardDetail.hasBoards(vinyl))
        assertFalse(BoardDetail.hasGrain(vinyl))
        val wood = BoardDetail(kit()).paint(BoardDetail.Look(0f, 12f, 1f)).pixels.toSet()
        assertTrue(wood.size > 50)
        assertEquals(1, BoardDetail(vinyl).paint(BoardDetail.Look(0f, 12f, 1f)).pixels.toSet().size)
    }

    @Test
    fun everyFaceLiesInItsOwnPlaceAndAtTheRightSize() {
        val kit = kit {
            val two: JSONObject = quad(0, 0f, 0.1f, 0f, 1f, 0f)
            json.put("panel", piece(two, quad(0, 0.1f, 0.2f, 0f, 1f, 0f), quad(0, 0f, 0.7f, 0f, 0.1f, 0f)))
        }
        val detail = BoardDetail(kit)
        for ((part, size) in kit.panel.parts zip listOf(0.1f to 1f, 0.1f to 1f, 0.1f to 0.7f)) {
            val uvs = checkNotNull(detail.uvs(part))
            assertTrue(uvs.all { it in 0f..1f })
            // The long side always runs along v, where the grain runs.
            val (u, v) = List(2) { axis -> uvs.filterIndexed { i, _ -> i % 2 == axis }.let { it.max() - it.min() } }
            assertEquals(size.first / size.second * 2.5f, u * detail.width / (v * detail.height), 0.01f)
        }
    }

    @Test
    fun aCutPanelKeepsItsPicture() {
        val kit = kit()
        val board = kit.panel.parts[0]
        val uvs = checkNotNull(BoardDetail(kit).uvs(board))
        val cut = MeshClipper.clip(board.positions, board.normals, uvs, board.indices, 0.8f)
        val perMetre = (uvs[2] - uvs[0]) / 2f to (uvs[3] - uvs[1]) / 2f
        for (i in 0 until cut.positions.size / 3) {
            val x = cut.positions[i * 3]
            val y = (cut.positions[i * 3 + 1] - 0.05f) / 0.45f
            assertTrue(abs(uvs[0] + x * perMetre.first + y * (uvs[6] - uvs[0]) - cut.uvs[i * 2]) < 1e-4f)
            assertTrue(abs(uvs[1] + x * perMetre.second + y * (uvs[7] - uvs[1]) - cut.uvs[i * 2 + 1]) < 1e-4f)
        }
    }
}
