package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateFit
import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePatch
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.fold
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RestyleTest {
    // ---- choosing ----

    private fun style(id: String, heights: List<Int>, height: Int, vararg colors: String) = mapOf(
        "id" to id, "name" to id.uppercase(), "heightsFt" to heights, "defaultHeightFt" to height,
        "colors" to colors.map { color -> mapOf("name" to color, "swatch" to "#C9A06B", "pictures" to heights.map { "$id/$color/$it" }) },
    )

    private val styles = FenceStyle.list(
        listOf(
            style("wood", listOf(4, 6, 8), 6, "Natural", "White"),
            style("rail", listOf(3, 4), 4, "Black"),
            style("vinyl", listOf(5, 6, 8), 5, "Tan", "White"),
        ),
    )
    private val wood = styles[0]
    private val rail = styles[1]
    private val vinyl = styles[2]

    @Test
    fun readsTheStylesOfTheChannel() {
        assertEquals(listOf("wood", "rail", "vinyl"), styles.map { it.id })
        assertEquals("WOOD", wood.name)
        assertEquals(0xFFC9A06B.toInt(), wood.colors[0].swatch)
        assertEquals(emptyList<FenceStyle>(), FenceStyle.list(null))
        val odd = listOf(style("no colours", listOf(4), 4), style("no heights", emptyList(), 4, "White"), "text", mapOf("id" to 3), style("ok", listOf(4), 9, "White"))
        assertEquals("only what can be offered", listOf("ok"), FenceStyle.list(odd).map { it.id })
        assertEquals("a default it does not have", 4, FenceStyle.list(odd).single().defaultHeightFt)
    }

    @Test
    fun anotherStyleKeepsColourAndHeightWhereItHasThem() {
        val picker = StylePicker(styles, StyleChoice("wood", "White", 8))
        assertEquals(StyleChoice("wood", "White", 8), picker.choice)
        picker.pickStyle(vinyl)
        assertEquals(StyleChoice("vinyl", "White", 8), picker.choice)
        picker.pickStyle(rail)
        assertEquals("its defaults", StyleChoice("rail", "Black", 4), picker.choice)
        picker.pickStyle(wood)
        assertEquals("what was picked comes back", StyleChoice("wood", "White", 8), picker.choice)
    }

    @Test
    fun colourAndHeightComeBackEachOnItsOwn() {
        val picker = StylePicker(styles, StyleChoice("wood", "Natural", 6))
        picker.pickColor("White")
        picker.pickStyle(rail)
        picker.pickHeight(3)
        picker.pickStyle(vinyl)
        assertEquals(StyleChoice("vinyl", "White", 5), picker.choice)
    }

    @Test
    fun whatWasPickedComesBackAfterARestyleToo() {
        val picker = StylePicker(styles, StyleChoice("wood", "White", 8))
        picker.pickStyle(rail)
        val again = StylePicker(styles, StyleChoice("rail", "Black", 4), picker)
        again.pickStyle(vinyl)
        assertEquals(StyleChoice("vinyl", "White", 8), again.choice)
        assertEquals("its own object, so closing the panel loses nothing", rail, picker.style)
        // The fence is not what that picker would give, so it does not count.
        val other = StylePicker(styles, StyleChoice("wood", "Natural", 4), picker)
        other.pickStyle(vinyl)
        assertEquals(StyleChoice("vinyl", "Tan", 5), other.choice)
    }

    @Test
    fun cardsShowThePickedColourAndHeightOrTheDefaults() {
        val picker = StylePicker(styles, StyleChoice("wood", "White", 8))
        assertEquals(listOf("wood/White/8", "rail/Black/4", "vinyl/White/8"), styles.map(picker::picture))
        picker.pickHeight(4)
        assertEquals(listOf("wood/White/4", "rail/Black/4", "vinyl/White/5"), styles.map(picker::picture))
        assertNull("no picture", picker.picture(FenceStyle("x", "X", listOf(4), 4, listOf(FenceColor("Red", 0, emptyList())))))
    }

    @Test
    fun aFenceOfAnUnknownStyleHasNothingPicked() {
        val picker = StylePicker(styles, StyleChoice("other", "White", 8))
        assertNull(picker.choice)
        picker.pickStyle(wood)
        assertEquals(StyleChoice("wood", "White", 8), picker.choice)
    }

    // ---- the fence ----

    private fun kit(vararg widths: Double, sectionWidth: Double = 2.0, leaf: String = "single"): FenceKit = FenceKit.parse(KitFixture().apply {
        val gate = json.getJSONArray("gates").getJSONObject(0).toString()
        json.put("styleId", "new-style").put("material", "vinyl").put("color", "White").put("heightFt", 6).put("height", 1.8288).put("sectionWidth", sectionWidth)
        json.put("gates", JSONArray(widths.map { JSONObject(gate).put("type", leaf).put("width", it).put("widthFt", it / 0.3048) }))
    }.bytes())

    private fun post(id: String, x: Float, z: Float = 0f) = Operation.PlacePost(id, Vec3(x, 0f, z))

    /** Two runs with a gate each, the second closed; the first gate was changed after it was placed. */
    private val operations = listOf(
        post("a", 0f), post("b", 6f), Operation.StartNewRun("n"),
        post("c", 0f, 5f), post("d", 1.6f, 5f), post("e", 1.6f, 9f), Operation.ClosePath("x", "c"),
        Operation.PlaceGate("g", GateSpec("a", "b", GatePlacement.OffsetFromStart(3f), 1f)),
        Operation.SetGateConfig("g1", "g", GatePatch(gateWidth = 1.5f, leaf = GateLeaf.SINGLE)),
        Operation.SetGateConfig("g2", "g", GatePatch(hingeFlipped = true)),
        Operation.PlaceGate("h", GateSpec("c", "d", GatePlacement.FlushEnd, 1f, facingFlipped = true)),
        Operation.TakePhoto("p", "photo", FloatArray(16) { if (it % 5 == 0) 1f else 0f }),
        Operation.MovePost("m", "b", Vec3(7f, 0f, 0f)),
    )
    private val document = fold(operations)

    private fun refit(kit: FenceKit, all: KitGate? = null) = GateRefit.plan(operations, document, FenceLayout(kit), all)

    @Test
    fun aKitWithTheSameWidthsChangesNothing() {
        val plan = refit(kit(1.0, 1.5))
        assertEquals(0, plan.removed)
        assertEquals(operations, plan.operations)
        plan.operations.zip(operations).forEach { (after, before) -> assertSame(before, after) }
    }

    @Test
    fun postsRunsFlipsPhotosAndUndoStay() {
        val plan = refit(kit(0.9, 1.4))
        val after = fold(plan.operations)
        assertEquals("every step can still be undone", operations.map { it.id }, plan.operations.map { it.id })
        assertEquals(document.posts, after.posts)
        assertEquals(document.runs, after.runs)
        assertEquals(document.photos, after.photos)
        assertEquals("the nearest widths", listOf(1.4f, 0.9f), after.gates.map { it.spec.gateWidth })
        assertEquals(document.gates.map { it.spec.placement }, after.gates.map { it.spec.placement })
        assertEquals(listOf(true, false), after.gates.map { it.spec.hingeFlipped })
        assertEquals(listOf(false, true), after.gates.map { it.spec.facingFlipped })
        // Back before the gate was widened: that width is the new kit's as well.
        assertEquals(0.9f, fold(plan.operations.takeWhile { it.id != "g1" }).gates.single().spec.gateWidth)
    }

    @Test
    fun aGateOfAnotherLeafIsTakenWhenThereIsNoSame() {
        val gates = fold(refit(kit(1.1, leaf = "double")).operations).gates
        assertEquals(listOf(GateLeaf.DOUBLE, GateLeaf.DOUBLE), gates.map { it.spec.leaf })
        assertEquals(listOf(1.1f, 1.1f), gates.map { it.spec.gateWidth })
    }

    @Test
    fun onlyGatesThatNoLongerFitAreRemoved() {
        val kit = kit(1.8)
        val plan = refit(kit)
        assertEquals(1, plan.removed)
        val after = fold(plan.operations)
        assertEquals("the section of h is 1.6 m", listOf("g"), after.gates.map { it.id })
        assertEquals(document.runs, after.runs)
        assertTrue(after.gates.all { FenceLayout(kit).gateFit(after, it.spec) == GateFit.FITS })
    }

    @Test
    fun postsCountWhereTheyAreNow() {
        // The section of h has shrunk to 0.8 m since its posts were placed.
        val moved = fold(operations + Operation.MovePost("m2", "d", Vec3(0.8f, 0f, 5f)))
        assertEquals(1, GateRefit.plan(operations, moved, FenceLayout(kit(1.0, 1.5))).removed)
    }

    @Test
    fun aGateThatWasReplacedDoesNotComeBack() {
        val spec = GateSpec("a", "b", GatePlacement.FlushStart, 1f)
        val log = listOf(post("a", 0f), post("b", 1.2f), Operation.PlaceGate("g", spec), Operation.PlaceGate("h", spec), Operation.SetGateConfig("i", "h", GatePatch(hingeFlipped = true)))
        val plan = GateRefit.plan(log, fold(log), FenceLayout(kit(1.8)))
        assertEquals(1, plan.removed)
        assertEquals(listOf("a", "b"), plan.operations.map { it.id })
    }

    @Test
    fun aKitWithoutGatesRemovesThemAll() {
        val plan = refit(kit())
        assertEquals(2, plan.removed)
        assertEquals(operations.filterNot { it is Operation.PlaceGate || it is Operation.SetGateConfig }, plan.operations)
        assertEquals(0, GateRefit.plan(operations.take(3), fold(operations.take(3)), FenceLayout(kit())).removed)
    }

    @Test
    fun anotherGateWidthGoesToEveryGate() {
        val kit = kit(1.0, 1.5)
        val plan = refit(kit, kit.gates[1])
        assertEquals(0, plan.removed)
        val after = fold(plan.operations)
        assertEquals(listOf(1.5f, 1.5f), after.gates.map { it.spec.gateWidth })
        assertEquals(listOf(true, false), after.gates.map { it.spec.hingeFlipped })
        assertFalse("nothing is left to undo of the old width", plan.operations.any { it.id == "g1" })
        assertEquals("too wide for h", 1, refit(kit(1.0, 1.8), kit(1.0, 1.8).gates[1]).removed)
    }

    @Test
    fun outputIsThatOfTheNewKit() {
        val kit = kit(1.0, 1.5, sectionWidth = 3.0)
        val layout = FenceLayout(kit)
        val after = fold(refit(kit).operations)
        val output = FenceExporter.export(after, layout, FenceExporter.fenceStyle(kit.material))
        val json = output.toJson()
        assertEquals(2, output.runs.size)
        for (run in output.runs) {
            assertEquals(KitOutput("new-style", "White", 6.0), run.kit)
            assertEquals(2, run.fenceStyle)
            assertEquals(3f, run.panelWidth, 0f)
            assertEquals(1.8288f, run.panelHeight, 1e-4f)
        }
        val before = FenceExporter.export(document, FenceLayout(FenceKit.parse(KitFixture().bytes())), 1)
        assertEquals("posts", before.runs.map { it.cornerPostPositions }, output.runs.map { it.cornerPostPositions })
        assertEquals("gates", before.gates, output.gates)
        assertEquals("photos", before.snapshots, output.snapshots)
        assertTrue("\"styleId\":\"new-style\",\"color\":\"White\",\"heightFt\":6" in json)
        assertFalse("test-style" in json)
        // The new section length: 7 m in 3 m sections with a gate in between, drawn with the new kit's gate.
        assertTrue(layout.pieces(after, emptyList()).filter { it.part == Part.PANEL }.all { it.length <= 3f })
        assertTrue(layout.pieces(after, emptyList()).filter { it.part == Part.GATE }.all { it.gateIndex in kit.gates.indices })
    }

    // ---- having the kit made ----

    private val asked = ArrayList<Pair<StyleChoice, (Result<String>) -> Unit>>()
    private val reading = ArrayList<Pair<String, (Result<FenceKit>) -> Unit>>()
    private val change = KitChange({ choice, answer -> asked += choice to answer }, { path, answer -> reading += path to answer })
    private val results = ArrayList<Result<MadeKit>>()
    private val first = StyleChoice("wood", "White", 6)
    private val second = StyleChoice("rail", "Black", 4)

    @Test
    fun aKitIsMadeAndThenRead() {
        change.start(first, results::add)
        assertEquals(first, asked.single().first)
        assertTrue(change.isBusy)
        asked[0].second(Result.success("/first.kit"))
        assertTrue(change.isBusy && results.isEmpty())
        val kit = kit(1.0)
        reading.single().let { (path, answer) -> assertEquals("/first.kit", path); answer(Result.success(kit)) }
        assertFalse(change.isBusy)
        assertEquals("/first.kit", results.single().getOrThrow().path)
        assertSame(kit, results.single().getOrThrow().kit)
    }

    @Test
    fun failuresAreToldAndLeaveItReadyForAnother() {
        change.start(first, results::add)
        asked[0].second(Result.failure(Exception("The fence model could not be made.")))
        assertEquals("The fence model could not be made.", results.single().exceptionOrNull()?.message)
        assertTrue(reading.isEmpty() && !change.isBusy)

        change.start(first, results::add)
        asked[1].second(Result.success("/broken.kit"))
        reading[0].second(Result.failure(BadKitException("broken")))
        assertTrue(results[1].exceptionOrNull() is BadKitException)
        assertFalse(change.isBusy)
    }

    @Test
    fun anAnswerThatComesAfterCancelIsIgnored() {
        change.start(first, results::add)
        change.cancel()
        asked[0].second(Result.success("/first.kit"))
        assertTrue("not even read", reading.isEmpty())

        change.start(first, results::add)
        asked[1].second(Result.success("/first.kit"))
        change.cancel()
        reading[0].second(Result.success(kit(1.0)))
        change.cancel()
        assertTrue(results.isEmpty() && !change.isBusy)
    }

    @Test
    fun ofTwoQuickRestylesOnlyTheLastCounts() {
        change.start(first, results::add)
        change.start(second, results::add)
        asked[1].second(Result.success("/second.kit"))
        asked[0].second(Result.success("/first.kit"))
        assertEquals(listOf("/second.kit"), reading.map { it.first })
        assertTrue(change.isBusy)
        reading[0].second(Result.success(kit(1.0)))
        assertEquals(listOf("/second.kit"), results.map { it.getOrThrow().path })

        // The first one is already being read when the second is asked for.
        change.start(first, results::add)
        asked[2].second(Result.success("/first.kit"))
        change.start(second, results::add)
        reading[1].second(Result.success(kit(1.0)))
        assertTrue(change.isBusy && results.size == 1)
        asked[3].second(Result.failure(Exception()))
        assertTrue(results[1].isFailure && !change.isBusy)
    }

    @Test
    fun anAnswerAtOnceIsFineToo() {
        val change = KitChange({ _, answer -> answer(Result.failure(Exception("nobody there"))) }, { _, _ -> })
        change.start(first, results::add)
        assertEquals("nobody there", results.single().exceptionOrNull()?.message)
        assertFalse(change.isBusy)
    }
}
