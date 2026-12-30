package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.Document
import com.arcsite.reality.fence.FenceCore.GateFit
import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePatch
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.SegmentKey
import com.arcsite.reality.fence.FenceCore.SegmentOverride
import com.arcsite.reality.fence.FenceCore.diff
import com.arcsite.reality.fence.FenceCore.fold
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** The 60 checks of the iOS package's ARFenceCoreTests, with their numbers. */
class FenceCoreTest {
    private var nextId = 0
    private fun id() = "id${nextId++}"
    private fun place(postId: String, x: Float) = Operation.PlacePost(postId, Vec3(x, 0f, 0f))
    private fun key(start: String, end: String) = SegmentKey(start, end)
    private fun delete(start: String, end: String) = Operation.DeleteSegment(id(), key(start, end))
    private fun override(start: String, end: String, value: SegmentOverride?) = Operation.SetSegmentOverride(id(), key(start, end), value)
    private fun photo() = Operation.TakePhoto(id(), id(), FloatArray(16) { if (it % 5 == 0) 1f else 0f })
    private fun gateSpec(start: String, end: String, center: Float = 1f, width: Float = 1f) =
        GateSpec(start, end, GatePlacement.OffsetFromStart(center), width)

    private fun expect(condition: Boolean, name: String, detail: Any = "") = assertTrue("$name $detail", condition)

    private val a = place("a", 0f)
    private val b = place("b", 1f)
    private val c = place("c", 2f)
    private val d = place("d", 3f)
    private val e = place("e", 4f)
    private val close = Operation.ClosePath("close", "a")
    private val newRun = Operation.StartNewRun("newRun")

    @Test
    fun runs() {
        expect(fold(emptyList()).runs.isEmpty(), "1 empty ops -> no runs")
        expect(fold(listOf(a)).runs.isEmpty(), "2 single post -> no run")
        expect(fold(listOf(a, b, c)).runs == listOf(listOf("a", "b", "c")), "3 open run emitted at end")
        expect(fold(listOf(a, b, c, close)).runs == listOf(listOf("a", "b", "c", "a")), "4 closePath appends start post")
        val two = listOf(listOf("a", "b"), listOf("c", "d"))
        expect(fold(listOf(a, b, newRun, c, d)).runs == two, "5 startNewRun splits")
        expect(fold(listOf(a, newRun, b, c)).runs == listOf(listOf("b", "c")), "6 dangling single post discarded")
        expect(fold(listOf(a, b, newRun, c)).runs == listOf(listOf("a", "b")), "7 trailing single post discarded")
        expect(fold(listOf(a, b, newRun, newRun, c, d)).runs == two, "8 consecutive new runs collapse")
        val gate = Operation.PlaceGate(id(), gateSpec("a", "b"))
        expect(fold(listOf(a, gate, b)).runs == listOf(listOf("a", "b")), "9 placeGate does not split run")
        expect(fold(listOf(a, photo(), b)).runs == listOf(listOf("a", "b")), "10 takePhoto does not split run")
        val doc = fold(listOf(a, b, close, c, newRun, d, e))
        expect(doc.runs == listOf(listOf("a", "b", "a"), listOf("d", "e")), "11 emission order & discards", doc.runs)
    }

    @Test
    fun gatesPhotosAndEdits() {
        val doc12 = fold(listOf(a, b, newRun, c, d, Operation.PlaceGate(id(), gateSpec("c", "d"))))
        expect(doc12.segmentRunIndexes[key("c", "d")] == 1, "12 gate on second run -> runIndex 1")
        expect(doc12.gates.size == 1, "13 gate retained when segment exists")

        val first = photo()
        val doc14 = fold(listOf(a, first, b, photo()))
        expect(doc14.photos.size == 2 && doc14.photos[0].id == first.id, "14 photos recorded in order")

        val moved = fold(listOf(a, b, Operation.MovePost(id(), "b", Vec3(9f, 9f, 9f))))
        expect(moved.posts["b"]?.position == Vec3(9f, 9f, 9f), "15 movePost updates position")
        expect(moved.runs == listOf(listOf("a", "b")), "16 movePost preserves runs")
        expect(fold(listOf(a, b, Operation.MovePost(id(), "x", Vec3(0f, 0f, 0f)))) == fold(listOf(a, b)), "17 movePost on missing post is no-op")

        val patched = fold(listOf(
            a, b, Operation.PlaceGate("g", gateSpec("a", "b")),
            Operation.SetGateConfig(id(), "g", GatePatch(gateWidth = 2f, hingeFlipped = true)),
        )).gates[0].spec
        expect(
            patched.gateWidth == 2f && patched.hingeFlipped && patched.placement == GatePlacement.OffsetFromStart(1f) && !patched.facingFlipped,
            "18 setGateConfig patches only given fields",
        )
        expect(fold(listOf(a, b, Operation.SetGateConfig(id(), "x", GatePatch(gateWidth = 5f)))).gates.isEmpty(), "19 setGateConfig on missing gate is no-op")

        val set = override("a", "b", SegmentOverride(panelHeight = 1.5f))
        expect(fold(listOf(a, b, set)).segmentOverrides[key("a", "b")]?.panelHeight == 1.5f, "20 override set")
        expect(fold(listOf(a, b, set, override("a", "b", null))).segmentOverrides[key("a", "b")] == null, "21 override cleared")
    }

    @Test
    fun deleteSegment() {
        val del1 = fold(listOf(a, b, c, d, delete("b", "c")))
        expect(del1.runs == listOf(listOf("a", "b"), listOf("c", "d")), "22 delete middle segment splits open run", del1.runs)
        val del2 = fold(listOf(a, b, c, d, delete("a", "b")))
        expect(del2.runs == listOf(listOf("b", "c", "d")), "23 delete first segment drops head", del2.runs)
        val del3 = fold(listOf(a, b, c, close, delete("b", "c")))
        expect(del3.runs == listOf(listOf("c", "a", "b")), "24 delete on closed run reopens stitched", del3.runs)
        val del4 = fold(listOf(a, b, c, close, delete("c", "a")))
        expect(del4.runs == listOf(listOf("a", "b", "c")), "25 delete closing segment reopens in place", del4.runs)
        val del5 = fold(listOf(
            a, b, c, Operation.PlaceGate(id(), gateSpec("a", "b")), override("a", "b", SegmentOverride(panelHeight = 2f)), delete("a", "b"),
        ))
        expect(del5.gates.isEmpty() && del5.segmentOverrides.isEmpty(), "26 delete removes gate and override on segment")
        val delMissing = fold(listOf(a, b, delete("x", "y")))
        expect(delMissing.runs == listOf(listOf("a", "b")), "27 delete on missing segment is no-op")

        expect(del1.posts.keys == setOf("a", "b", "c", "d"), "54 delete middle segment keeps every post")
        expect(del2.posts.keys == setOf("b", "c", "d"), "55 delete first segment removes the isolated head post", del2.posts.keys)
        expect(del3.posts.size == 3 && del4.posts.size == 3, "56 delete on closed run never isolates a post")

        val delTail = fold(listOf(a, b, c, delete("b", "c")))
        val delTailNext = fold(listOf(a, b, c, delete("b", "c"), d, place("f", 5f)))
        expect(
            delTail.posts.keys == setOf("a", "b") && delTail.runs == listOf(listOf("a", "b")) &&
                delTailNext.runs.size == 2 && delTailNext.runs[1].first() == "d",
            "57 delete last segment of current run removes its tail post and the next post starts a new run", delTailNext.runs,
        )
        val delPair = fold(listOf(a, b, newRun, c, d, delete("a", "b")))
        val delCurrentPair = fold(listOf(a, b, delete("a", "b"), c))
        expect(
            delPair.posts.keys == setOf("c", "d") && delPair.runs == listOf(listOf("c", "d")) &&
                delCurrentPair.posts.keys == setOf("c") && delCurrentPair.runs.isEmpty(),
            "58 delete the only segment of a run removes both posts",
        )
        val delLone = fold(listOf(a, b, newRun, c, delete("a", "b")))
        expect(delLone.posts.keys == setOf("c") && delMissing.posts.keys == setOf("a", "b"), "59 a lone current post that was not an endpoint survives", delLone.posts.keys)

        val removed = diff(fold(listOf(a, b, c)), delTail)
        val restored = diff(delTail, fold(listOf(a, b, c)))
        expect(
            removed.removedPostIds == setOf("c") && restored.addedPostIds == setOf("c") && restored.dirtySegmentKeys == setOf(key("b", "c")),
            "60 undoing the delete brings the isolated post back with its segment", "$removed $restored",
        )
    }

    @Test
    fun gateReplacementAndPruning() {
        val replaced = fold(listOf(
            a, b, Operation.PlaceGate("g1", gateSpec("a", "b", width = 1f)), Operation.PlaceGate("g2", gateSpec("a", "b", width = 2f)),
        ))
        expect(replaced.gates.map { it.id } == listOf("g2"), "28 second gate on same segment replaces first")
        expect(fold(listOf(a, Operation.PlaceGate(id(), gateSpec("a", "b")))).gates.isEmpty(), "29 gate with no backing segment pruned")
    }

    @Test
    fun documentDiff() {
        val base = listOf(a, b, c, d)
        val baseDoc = fold(base)
        expect(diff(Document(), Document()).isEmpty, "30 diff of empty documents is empty")
        expect(diff(baseDoc, fold(base)).isEmpty, "31 diff of identical folds is empty")

        val moved = diff(baseDoc, fold(base + Operation.MovePost(id(), "b", Vec3(1f, 0f, 1f))))
        expect(
            moved.movedPostIds == setOf("b") && moved.dirtySegmentKeys == setOf(key("a", "b"), key("b", "c")) &&
                moved.addedPostIds.isEmpty() && moved.removedPostIds.isEmpty(),
            "32 movePost dirties only adjacent segments", moved,
        )
        val gated = base + Operation.PlaceGate("g", gateSpec("a", "b"))
        val width = diff(fold(gated), fold(gated + Operation.SetGateConfig(id(), "g", GatePatch(gateWidth = 2f))))
        expect(width.dirtySegmentKeys == setOf(key("a", "b")) && width.movedPostIds.isEmpty(), "33 gate width change dirties only its segment", width)
        val overridden = diff(baseDoc, fold(base + override("b", "c", SegmentOverride(panelHeight = 2f))))
        expect(overridden.dirtySegmentKeys == setOf(key("b", "c")), "34 override change dirties only its segment", overridden)
        val grown = diff(baseDoc, fold(base + e))
        expect(grown.addedPostIds == setOf("e") && grown.dirtySegmentKeys == setOf(key("d", "e")), "35 appended post dirties only the new segment", grown)
        val shrunk = diff(baseDoc, fold(base + delete("b", "c")))
        expect(shrunk.dirtySegmentKeys == setOf(key("b", "c")), "36 only the deleted segment is dirty", shrunk)
        val closed = diff(fold(listOf(a, b, c)), fold(listOf(a, b, c, close)))
        expect(closed.dirtySegmentKeys == setOf(key("c", "a")), "37 closePath dirties only the closing segment", closed)
    }

    @Test
    fun postIncidence() {
        val open = fold(listOf(a, b, c))
        expect(
            open.segmentKeysTouching("b").toSet() == setOf(key("a", "b"), key("b", "c")) &&
                open.segmentKeysTouching("a") == listOf(key("a", "b")) && open.segmentKeysTouching("d").isEmpty(),
            "39 open run: middle post touches two segments, end post one, unplaced post none",
        )
        expect(
            fold(listOf(a, b, c, close)).segmentKeysTouching("a").toSet() == setOf(key("a", "b"), key("c", "a")),
            "40 closed run: first post also touches the closing segment",
        )
        val cut = fold(listOf(a, b, c, delete("b", "c")))
        expect(
            cut.segmentKeysTouching("c").isEmpty() && cut.segmentKeysTouching("b") == listOf(key("a", "b")),
            "41 deleted segment leaves both posts' incidence",
        )
    }

    @Test
    fun gateConfig() {
        val placed = listOf(a, b, c, d, Operation.PlaceGate("g", gateSpec("a", "b", 0.5f)))
        val patch = GatePatch(leaf = GateLeaf.DOUBLE, facingFlipped = true, hingeFlipped = true)
        val spec = fold(placed + Operation.SetGateConfig(id(), "g", patch)).gates[0].spec
        expect(
            spec.leaf == GateLeaf.DOUBLE && spec.facingFlipped && spec.hingeFlipped && spec.gateWidth == 1f &&
                spec.placement == GatePlacement.OffsetFromStart(0.5f),
            "42 leaf/facing/hinge patch leaves width and position alone",
        )
        expect(fold(placed).gates[0].spec == gateSpec("a", "b", 0.5f), "43 dropping the config op restores the placed spec")
        expect(GateLeaf.SINGLE.outputName == "single" && GateLeaf.DOUBLE.outputName == "double", "38 gate leaf output names are stable")
    }

    @Test
    fun gatePlacementAndFit() {
        val run = 3.4219f
        fun near(x: Float, y: Float) = abs(x - y) < 1e-5f
        fun resolve(placement: GatePlacement, width: Float, length: Float = run) =
            GateSpec("a", "b", placement, width).resolve(length, 0.12f)

        expect(GatePlacement.from(0.4572f, 0.9144f, run, 1e-4f) == GatePlacement.FlushStart, "44 slider at the lower bound captures flushStart")
        expect(GatePlacement.from(run - 0.4572f, 0.9144f, run, 1e-4f) == GatePlacement.FlushEnd, "45 slider at the upper bound captures flushEnd")
        expect(GatePlacement.from(1.7f, 0.9144f, run, 1e-4f) == GatePlacement.OffsetFromStart(1.7f), "46 anything in between is a free offset")
        val wide = resolve(GatePlacement.FlushStart, 1.2192f)
        val narrow = resolve(GatePlacement.FlushStart, 0.9144f)
        expect(near(wide.center, 0.6096f) && near(narrow.center, 0.4572f) && wide.fit == GateFit.FITS, "47 a flush gate hugs its post through a widen/narrow round trip")
        expect(near(resolve(GatePlacement.FlushEnd, 1.2192f).center, run - 0.6096f), "48 flushEnd resolves against the end post")
        val offsetOut = resolve(GatePlacement.OffsetFromStart(3.2f), 0.9144f)
        expect(near(offsetOut.center, run - 0.4572f) && offsetOut.fit == GateFit.FITS, "49 a free offset past the end is clamped, not stored")
        val filled = resolve(GatePlacement.OffsetFromStart(0.6f), 0.9144f, 0.98f)
        expect(near(filled.center, 0.49f) && filled.fit == GateFit.FILLED, "50 a run within tolerance of the gate width is filled and centered")
        val shortStart = resolve(GatePlacement.FlushStart, 1.2192f, 0.9f)
        val shortEnd = resolve(GatePlacement.FlushEnd, 1.2192f, 0.9f)
        val shortFree = resolve(GatePlacement.OffsetFromStart(0.3f), 1.2192f, 0.9f)
        expect(near(shortStart.center, 0.6096f) && shortStart.fit == GateFit.TOO_SHORT, "51 too short: a start-flush gate keeps its post and overhangs the end")
        expect(near(shortEnd.center, 0.9f - 0.6096f) && shortEnd.fit == GateFit.TOO_SHORT, "52 too short: an end-flush gate keeps its post and overhangs the start")
        expect(near(shortFree.center, 0.45f) && shortFree.fit == GateFit.TOO_SHORT, "53 too short: a free gate centers on the run")
    }
}
