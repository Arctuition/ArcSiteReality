package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.SegmentKey
import com.arcsite.reality.fence.FenceCore.SegmentOverride
import com.arcsite.reality.fence.FenceCore.fold
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.sqrt

class FenceLayoutTest {
    private fun box(x: Float, y: Float, z: Float) = Bounds(Vec3(-x / 2, -y / 2, -z / 2), Vec3(x / 2, y / 2, z / 2))
    private val layout = FenceLayout(StyleBounds(box(1.8f, 0.9f, 0.08f), box(0.12f, 1f, 0.1f), box(0.9f, 0.9f, 0.08f)), 1.8f, 1.8f)

    private fun post(id: String, x: Float, y: Float = 0f, z: Float = 0f) = Operation.PlacePost(id, Vec3(x, y, z))
    private fun gate(placement: GatePlacement, width: Float = 1f) = Operation.PlaceGate("g", GateSpec("a", "b", placement, width))
    private val key = SegmentKey("a", "b")

    @Test
    fun loneOpenPostIsDrawnOnce() {
        val alone = layout.pieces(fold(listOf(post("a", 1f))), listOf("a"))
        assertEquals(listOf(Part.POST to "a"), alone.map { it.part to it.postId })
        val pair = layout.pieces(fold(listOf(post("a", 0f), post("b", 1f))), listOf("a", "b"))
        assertEquals(listOf(Part.POST, Part.POST, Part.PANEL), pair.map { it.part })
        assertTrue(layout.pieces(FenceCore.Document(), emptyList()).isEmpty())
    }

    @Test
    fun runTowardsMinusXStaysUpright() {
        val pieces = layout.pieces(fold(listOf(post("a", 0f), post("b", -3f))), emptyList())
        for (piece in pieces) {
            assertTrue(piece.transform[5] > 0)
            assertTrue(piece.transform[0] < 0)
        }
    }

    @Test
    fun stackedPostsDrawNoSegment() {
        val document = fold(listOf(post("a", 0f), post("b", 0f, 1f), gate(GatePlacement.FlushStart)))
        val pieces = layout.pieces(document, emptyList())
        assertEquals(2, pieces.size)
        assertTrue(pieces.all { piece -> piece.transform.all { it.isFinite() } })
        assertNull(layout.gateCenter(document, document.gates[0]))
    }

    @Test
    fun mirroringReversesTheDeterminant() {
        fun determinantSign(hinge: Boolean, facing: Boolean): Boolean {
            val spec = GateSpec("a", "b", GatePlacement.OffsetFromStart(2f), 1f, facingFlipped = facing, hingeFlipped = hinge)
            val document = fold(listOf(post("a", 0f), post("b", 4f, 0.5f, 2f), Operation.PlaceGate("g", spec)))
            val t = layout.pieces(document, emptyList()).single { it.part == Part.GATE }.transform
            return t[5] * (t[0] * t[10] - t[8] * t[2]) > 0
        }
        assertTrue(determinantSign(hinge = false, facing = false))
        assertFalse(determinantSign(hinge = true, facing = false))
        assertFalse(determinantSign(hinge = false, facing = true))
        assertTrue(determinantSign(hinge = true, facing = true))
    }

    @Test
    fun gateCenterAndRange() {
        val document = fold(listOf(post("a", 0f), post("b", 4f, 1f), gate(GatePlacement.FlushEnd)))
        val center = checkNotNull(layout.gateCenter(document, document.gates[0]))
        assertEquals(3.5f, center.x, 1e-5f)
        assertEquals(0.875f, center.y, 1e-5f)
        assertEquals(0.5f..3.5f, layout.gateRange(document, document.gates[0].spec))
        val tight = layout.gateRange(document, document.gates[0].spec.copy(gateWidth = 6f))
        assertTrue(tight.start < tight.endInclusive)
    }

    @Test
    fun postSpacing() {
        val document = fold(listOf(post("a", 0f), post("b", 4f)))
        assertEquals(0.24f, layout.minimumPostSpacing, 1e-6f)
        assertFalse(layout.canPlacePost(document, Vec3(0.2f, 5f, 0f)))
        assertTrue(layout.canPlacePost(document, Vec3(0.25f, 0f, 0f)))
        assertTrue(layout.canPlacePost(document, Vec3(0.1f, 0f, 0f), ignoringPostId = "a"))
        assertFalse(layout.canPlacePost(document, Vec3(3.9f, 0f, 0f), ignoringPostId = "a"))
        assertTrue(layout.canPlacePost(FenceCore.Document(), Vec3(0f, 0f, 0f)))
    }

    @Test
    fun picksTheNearestSegment() {
        val document = fold(listOf(
            post("a", 0f), post("b", 4f), Operation.StartNewRun("r"), post("c", 0f, 0f, -2f), post("d", 4f, 0f, -2f),
        ))
        val hit = checkNotNull(layout.pickSegment(document, Vec3(1f, 1f, 3f), Vec3(0f, 0f, -5f)))
        assertEquals(key, hit.key)
        assertEquals(1f, hit.alongRunXZ, 1e-5f)
        assertEquals(4f, hit.runLengthXZ, 1e-5f)
        assertEquals(3f, hit.distance, 1e-5f)
        // From behind, the other run is the near one.
        assertEquals(SegmentKey("c", "d"), layout.pickSegment(document, Vec3(1f, 1f, -5f), Vec3(0f, 0f, 1f))?.key)
        assertNull(layout.pickSegment(document, Vec3(1f, 1f, 3f), Vec3(0f, 0f, 1f)))
        assertNull(layout.pickSegment(document, Vec3(5f, 1f, 3f), Vec3(0f, 0f, -1f)))
        assertNull(layout.pickSegment(document, Vec3(1f, 1.9f, 3f), Vec3(0f, 0f, -1f)))
        assertNull(layout.pickSegment(document, Vec3(1f, 1f, 3f), Vec3(0f, 0f, 0f)))
    }

    @Test
    fun pickingFollowsTheSlopeAndTheHeightOverride() {
        val slope = listOf(post("a", 0f), post("b", 4f, 2f))
        val toward = Vec3(0f, 0f, -1f)
        val document = fold(slope)
        assertNull(layout.pickSegment(document, Vec3(3f, 1f, 3f), toward))
        val hit = checkNotNull(layout.pickSegment(document, Vec3(3f, 3f, 3f), toward))
        assertEquals(3f, hit.alongRunXZ, 1e-5f)
        // A slanted ray reports its real length.
        val slanted = checkNotNull(layout.pickSegment(document, Vec3(3f, 4f, 1f), Vec3(0f, -1f, -1f)))
        assertEquals(sqrt(2f), slanted.distance, 1e-5f)
        val low = fold(slope + Operation.SetSegmentOverride("o", key, SegmentOverride(panelHeight = 1f)))
        assertNull(layout.pickSegment(low, Vec3(3f, 3f, 3f), toward))
        assertNotNull(layout.pickSegment(low, Vec3(3f, 2f, 3f), toward))
    }
}
