package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.fold
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.roundToInt

/** The fixture's sections are 2 m, its posts 10 cm. */
class KitLayoutTest {
    private val kit = FenceKit.parse(KitFixture().bytes())
    private val layout = FenceLayout(kit)

    private fun post(id: String, x: Float, y: Float = 0f, z: Float = 0f) = Operation.PlacePost(id, Vec3(x, y, z))
    private fun gate(placement: GatePlacement, width: Float = 1f, hinge: Boolean = false, facing: Boolean = false) =
        Operation.PlaceGate("g", GateSpec("a", "b", placement, width, GateLeaf.SINGLE, facing, hinge))
    private fun pieces(vararg operations: Operation) = layout.pieces(fold(operations.toList()), emptyList())
    private fun List<Piece>.of(part: Part) = filter { it.part == part }.sortedBy { it.alongStart }

    private fun Piece.at(x: Float, y: Float, z: Float) = transform.let { t ->
        Vec3(
            t[0] * x + t[4] * y + t[8] * z + t[12],
            t[1] * x + t[5] * y + t[9] * z + t[13],
            t[2] * x + t[6] * y + t[10] * z + t[14],
        )
    }

    private fun same(expected: Vec3, actual: Vec3) = assertTrue("expected $expected but was $actual", (expected - actual).length() < 1e-4f)

    @Test
    fun panelsKeepTheirSizeAndPlace() {
        val all = pieces(post("a", 1f), post("b", 6f))
        val panels = all.of(Part.PANEL)
        assertEquals(listOf(0f, 2f, 4f), panels.map { it.alongStart })
        assertEquals(listOf(null, null, 1f), panels.map { it.clipX })
        // 10 cm in front of the posts and 5 cm off the ground, as in the kit.
        same(Vec3(3f, 0.05f, 0.1f), panels[1].at(0f, 0.05f, 0.1f))
        same(Vec3(5f, 1f, 0.1f), panels[1].at(2f, 1f, 0.1f))
        assertEquals(listOf(PostRole.LINE, PostRole.LINE), all.filter { it.part == Part.POST && it.key != null }.map { it.role })
    }

    @Test
    fun frontIsLeftOfTheWayTheRunGoes() {
        // Toward -z, the front (+z of the kit) is at +x.
        same(Vec3(0.1f, 0f, 0f), pieces(post("a", 0f), post("b", 0f, 0f, -4f)).of(Part.PANEL)[0].at(0f, 0f, 0.1f))
    }

    @Test
    fun slopeIsAShear() {
        val panel = pieces(post("a", 0f), post("b", 4f, 1f)).of(Part.PANEL)[1]
        same(Vec3(2f, 0.55f, 0.1f), panel.at(0f, 0.05f, 0.1f))
        same(Vec3(4f, 2f, 0.1f), panel.at(2f, 1f, 0.1f))
        val gates = listOf(false, true).map { hinge ->
            pieces(post("a", 0f), post("b", 4f, 1f), gate(GatePlacement.OffsetFromStart(2f), hinge = hinge)).of(Part.GATE).single()
        }
        same(Vec3(1.5f, 0.375f, 0f), gates[0].at(0f, 0f, 0f))
        same(Vec3(2.5f, 0.625f, 0f), gates[0].at(1f, 0f, 0f))
        same("mirrored", Vec3(2.5f, 0.625f, 0f), gates[1].at(0f, 0f, 0f))
        same("mirrored", Vec3(1.5f, 0.375f, 0f), gates[1].at(1f, 0f, 0f))
    }

    private fun same(name: String, expected: Vec3, actual: Vec3) = assertTrue("$name: expected $expected but was $actual", (expected - actual).length() < 1e-4f)

    @Test
    fun everyPostHasItsRoleAndFacesTheFence() {
        val posts = pieces(post("a", 0f), post("b", 4f), post("c", 4f, 0f, 3f)).filter { it.postId != null }.associateBy { it.postId }
        assertEquals(PostRole.END, posts.getValue("a").role)
        assertEquals(PostRole.CORNER, posts.getValue("b").role)
        assertEquals(PostRole.END, posts.getValue("c").role)
        same(Vec3(0.05f, 0f, 0f), posts.getValue("a").at(0.05f, 0f, 0f))
        // The far end's +x points back along the run, and its front stays on the fence's front.
        same(Vec3(4f, 0f, 2.95f), posts.getValue("c").at(0.05f, 0f, 0f))
        same(Vec3(3.9f, 0f, 3f), posts.getValue("c").at(0f, 0f, 0.1f))
        same(pieces(post("b", 4f), post("c", 4f, 0f, 3f)).of(Part.PANEL)[0].at(0f, 0f, 0.1f), Vec3(3.9f, 0f, 0f))

        val closed = pieces(post("a", 0f), post("b", 4f), post("c", 4f, 0f, 3f), Operation.ClosePath("x", "a"))
        assertTrue(closed.filter { it.postId != null }.all { it.role == PostRole.CORNER })
        assertEquals(PostRole.END, pieces(post("a", 0f)).single().role)
    }

    @Test
    fun gatesKeepTheirWidthBetweenGatePosts() {
        val all = pieces(post("a", 0f), post("b", 6f), gate(GatePlacement.OffsetFromStart(3.2f), 1.5f))
        val gate = all.of(Part.GATE).single()
        assertEquals("the kit's gate of that width", 0, gate.gateIndex)
        same(Vec3(2.45f, 0f, 0f), gate.at(0f, 0f, 0f))
        same(Vec3(2.55f, 0f, 0f), gate.at(0.1f, 0f, 0f))
        val gatePosts = all.filter { it.role == PostRole.GATE }
        assertEquals(listOf(2.45f, 3.95f), gatePosts.map { it.alongStart }.sorted())
        // Their +x, where a tension bar would stand, is on the fence and not in the gate.
        assertEquals(listOf(-1f, 1f), gatePosts.sortedBy { it.alongStart }.map { it.transform[0] })
        assertTrue(gatePosts.all { it.clipX == null })
        // 2.05 m are left after the gate: too little for a line post 5 cm before the end.
        assertEquals(listOf(0f, 2f, 3.95f, 4.975f), all.of(Part.PANEL).map { it.alongStart })
    }

    @Test
    fun aGateAtTheEndTurnsTheEndPostIntoAGatePost() {
        fun roles(vararg operations: Operation) = pieces(*operations).filter { it.postId != null }.map { it.postId to it.role }
        assertEquals(listOf("a" to PostRole.GATE, "b" to PostRole.END), roles(post("a", 0f), post("b", 4f), gate(GatePlacement.FlushStart)))
        assertEquals(listOf("a" to PostRole.END, "b" to PostRole.GATE), roles(post("a", 0f), post("b", 4f), gate(GatePlacement.FlushEnd)))
        assertEquals(listOf("a" to PostRole.GATE, "b" to PostRole.GATE), roles(post("a", 0f), post("b", 1f), gate(GatePlacement.FlushStart)))
        assertEquals(
            "at a corner too",
            listOf("a" to PostRole.END, "b" to PostRole.GATE, "c" to PostRole.END),
            roles(post("a", 0f), post("b", 4f), post("c", 4f, 0f, 4f), gate(GatePlacement.FlushEnd)),
        )
    }

    @Test
    fun aGatePostHasItsBackToTheGate() {
        val ell = arrayOf(post("a", 0f), post("b", 4f), post("c", 4f, 0f, 4f))
        fun posts(vararg operations: Operation) = pieces(*operations).filter { it.postId != null }.associateBy { it.postId }
        // The gate ends at the corner, so the fence is on the way to c.
        same(Vec3(4f, 0f, 0.05f), posts(*ell, gate(GatePlacement.FlushEnd)).getValue("b").at(0.05f, 0f, 0f))
        // The gate starts there, so the fence is on the way back to a.
        val after = Operation.PlaceGate("g", GateSpec("b", "c", GatePlacement.FlushStart, 1f))
        same(Vec3(3.95f, 0f, 0f), posts(*ell, after).getValue("b").at(0.05f, 0f, 0f))
    }

    @Test
    fun aPostWithoutFenceBesideItLosesItsFittings() {
        val fixture = KitFixture()
        val post = fixture.piece(fixture.quad(0, -0.05f, 0.05f, 0f, 1.1f, 0f), fixture.quad(0, 0.055f, 0.08f, 0f, 1f, 0f))
        for (role in listOf("end", "gate")) fixture.json.getJSONObject("posts").put(role, post)
        val fitted = FenceLayout(FenceKit.parse(fixture.bytes()))
        fun clips(vararg operations: Operation) =
            fitted.pieces(fold(operations.toList()), emptyList()).filter { it.postId != null }.map { it.clipX != null }
        assertEquals(listOf(true), clips(post("a", 0f)))
        assertEquals(listOf(false, false), clips(post("a", 0f), post("b", 4f)))
        assertEquals(listOf(true, false), clips(post("a", 0f), post("b", 4f), gate(GatePlacement.FlushStart)))
        assertEquals(listOf(true, true), clips(post("a", 0f), post("b", 1f), gate(GatePlacement.FlushStart)))
        val clipX = fitted.pieces(fold(listOf(post("a", 0f))), emptyList()).single().clipX!!
        assertTrue("$clipX is between the post and its fitting", clipX >= 0.05f && clipX < 0.055f)
        assertNull("nothing to take off", pieces(post("a", 0f)).single().clipX)
    }

    @Test
    fun aRunThatGoesStraightOnPassesThroughALinePost() {
        fun middle(z: Float) = pieces(post("a", 0f), post("b", 4f), post("c", 8f, 0f, z)).single { it.postId == "b" }.role
        assertEquals(PostRole.LINE, middle(0f))
        assertEquals(PostRole.LINE, middle(0.6f))
        assertEquals(PostRole.CORNER, middle(0.8f))
    }

    @Test
    fun noPostStandsInsideAnother() {
        for (step in 1..1200) {
            val length = step * 0.01f
            for (gate in listOf(null, GatePlacement.FlushStart, GatePlacement.FlushEnd, GatePlacement.OffsetFromStart(length * 0.4f))) {
                val operations = listOfNotNull(post("a", 0f), post("b", length), gate?.let { gate(it) })
                val at = pieces(*operations.toTypedArray()).filter { it.part == Part.POST }.map { it.transform[12] }.sorted()
                val closest = at.zipWithNext { a, b -> abs(b - a) }.min()
                assertTrue("$length m with $gate: posts at $at", closest > 0.099f || at.size == 2)
            }
        }
    }

    /** Many panels stop at the post's face, so a joint without a post would be a hole. */
    @Test
    fun aPostStandsWhereverTwoPanelsMeet() {
        for (step in 1..1200) {
            val length = step * 0.01f
            val all = pieces(post("a", 0f), post("b", length))
            val panels = all.of(Part.PANEL)
            assertEquals(panels.drop(1).map { it.alongStart }, all.of(Part.POST).filter { it.key != null }.map { it.alongStart })
            assertEquals("$length m", length, panels.fold(0f) { sum, panel -> sum + panel.length }, 2e-3f)
            panels.zipWithNext { a, b -> assertEquals(a.alongStart + a.length, b.alongStart, 1e-4f) }
            for (panel in panels) assertEquals(if (panel.length < 2f - 1e-4f) panel.length else null, panel.clipX)
        }
    }

    @Test
    fun theLastTwoPanelsShareWhatIsTooShortForAPost() {
        fun lengths(length: Float) = pieces(post("a", 0f), post("b", length)).of(Part.PANEL).map { (it.length * 1000).roundToInt() }
        assertEquals(listOf(2000, 1025, 1025), lengths(4.05f))
        assertEquals(listOf(2000, 1095, 1095), lengths(4.19f))
        assertEquals(listOf(2000, 2000, 210), lengths(4.21f))
        assertEquals(listOf(2000, 2000), lengths(4f))
    }

    @Test
    fun cuttingAPanelKeepsMaterialsAreaAndUvs() {
        val panel = FenceKit.parse(KitFixture().bytes()).panel
        for (clipX in listOf(0.01f, 0.7f, 1.99f)) for (part in panel.parts) {
            val cut = MeshClipper.clip(part.positions, part.normals, part.uvs, part.indices, clipX)
            assertEquals("material ${part.material}", area(part.positions, part.indices) * clipX / 2f, area(cut.positions, cut.indices), 1e-4f)
            for (i in cut.indices) {
                assertEquals(cut.positions[i * 3], cut.uvs[i * 2], 1e-5f)
                assertEquals(cut.positions[i * 3 + 1], cut.uvs[i * 2 + 1], 1e-5f)
            }
        }
    }

    private fun area(p: FloatArray, indices: IntArray): Float = indices.toList().chunked(3).sumOf { (a, b, c) ->
        fun v(i: Int) = Vec3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2])
        val u = v(b) - v(a)
        val w = v(c) - v(a)
        Vec3(u.y * w.z - u.z * w.y, u.z * w.x - u.x * w.z, u.x * w.y - u.y * w.x).length() / 2.0
    }.toFloat()

    @Test
    fun outputNamesTheKit() {
        val document = fold(listOf(
            post("a", 0f), post("b", 4f), gate(GatePlacement.OffsetFromStart(2f)),
            Operation.TakePhoto("p1", "first", pose(0f)), Operation.TakePhoto("p2", "second", pose(3f)), Operation.TakePhoto("p3", "third", pose(0.1f)),
        ))
        val output = FenceExporter.export(document, layout, FenceExporter.fenceStyle(kit.material)).regularized()
        val run = ((JsonParser(output.toJson()).parse() as Json).list("runs").single()) as Json
        assertEquals("test-style", run["styleId"])
        assertEquals("Cedar \"stain\"", run["color"])
        assertEquals(4.0, run["heightFt"])
        assertTrue("a whole number of feet has no fraction", "\"heightFt\":4}" in output.toJson())
        assertEquals(1.0, run["fenceStyle"])
        assertEquals(2.0, run["panelWidth"])
        assertEquals(1.0, run["panelHeight"])
        assertEquals("photos follow their snapshot", listOf(listOf("first", "third"), listOf("second")), output.snapshots.map { it.photoIds })
    }

    private fun pose(x: Float) = FloatArray(16) { if (it % 5 == 0) 1f else 0f }.also { it[12] = x }
}
