// The checks of ARFenceCore, one script wrapped in one XCTest case.

import Foundation
import simd
import XCTest
@testable import ArcSiteRealityKit

final class ARFenceCoreTests: XCTestCase {
    func testCoreScript() {
        var failures = 0

        func expect(_ condition: Bool, _ name: String, _ detail: String = "") {
            if condition {
                print("PASS \(name)")
            } else {
                failures += 1
                print("FAIL \(name) \(detail)")
            }
        }

        func post(_ p: SIMD3<Float> = .zero) -> (UUID, ARFenceCore.Operation) {
            let id = UUID()
            return (id, .placePost(id: id, position: p))
        }

        func gateSpec(_ s: UUID, _ e: UUID, pos: Float = 1, width: Float = 1) -> ARFenceCore.GateSpec {
            ARFenceCore.GateSpec(startPostId: s, endPostId: e, placement: .offsetFromStart(pos), gateWidth: width)
        }

        func photo() -> ARFenceCore.Operation {
            .takePhoto(id: UUID(), photoId: UUID(), cameraTransform: matrix_identity_float4x4, cameraIntrinsics: matrix_identity_float3x3)
        }

        let snr = ARFenceCore.Operation.startNewRun(id: UUID())

        // ---- ported walker cases (1-11) ----

        expect(ARFenceCore.fold([]).runs.isEmpty, "1 empty ops -> no runs")

        let (pa, a) = post()
        expect(ARFenceCore.fold([a]).runs.isEmpty, "2 single post -> no run")

        let (pb, b) = post(.init(1, 0, 0))
        let (pc, c) = post(.init(2, 0, 0))
        expect(ARFenceCore.fold([a, b, c]).runs == [[pa, pb, pc]], "3 open run emitted at end")

        let close = ARFenceCore.Operation.closePath(id: UUID(), startPostId: pa)
        expect(ARFenceCore.fold([a, b, c, close]).runs == [[pa, pb, pc, pa]], "4 closePath appends start post")

        let (pd, d) = post(.init(3, 0, 0))
        expect(ARFenceCore.fold([a, b, snr, c, d]).runs == [[pa, pb], [pc, pd]], "5 startNewRun splits")

        expect(ARFenceCore.fold([a, snr, b, c]).runs == [[pb, pc]], "6 dangling single post discarded")

        expect(ARFenceCore.fold([a, b, snr, c]).runs == [[pa, pb]], "7 trailing single post discarded")

        expect(ARFenceCore.fold([a, b, snr, snr, c, d]).runs == [[pa, pb], [pc, pd]], "8 consecutive SNR collapse")

        let g = ARFenceCore.Operation.placeGate(id: UUID(), spec: gateSpec(pa, pb))
        expect(ARFenceCore.fold([a, g, b]).runs == [[pa, pb]], "9 placeGate does not split run")

        expect(ARFenceCore.fold([a, photo(), b]).runs == [[pa, pb]], "10 takePhoto does not split run")

        let (pe, e) = post(.init(4, 0, 0))
        let doc11 = ARFenceCore.fold([a, b, close, c, snr, d, e])
        expect(doc11.runs == [[pa, pb, pa], [pd, pe]], "11 emission order & discards", "\(doc11.runs)")

        // ---- runIndex alignment ----

        let doc12 = ARFenceCore.fold([a, b, snr, c, d, .placeGate(id: UUID(), spec: gateSpec(pc, pd))])
        expect(doc12.segmentRunIndexes[ARFenceCore.SegmentKey(startPostId: pc, endPostId: pd)] == 1, "12 gate on second run -> runIndex 1")
        expect(doc12.gates.count == 1, "13 gate retained when segment exists")

        // ---- photos ----

        let ph1 = photo(); let ph2 = photo()
        let doc14 = ARFenceCore.fold([a, ph1, b, ph2])
        expect(doc14.photos.count == 2 && doc14.photos[0].id == ph1.id, "14 photos recorded in order")

        // ---- edit events ----

        let moved = ARFenceCore.fold([a, b, .movePost(id: UUID(), postId: pb, to: .init(9, 9, 9))])
        expect(moved.posts[pb]?.position == .init(9, 9, 9), "15 movePost updates position")
        expect(moved.runs == [[pa, pb]], "16 movePost preserves runs")

        let movedMissing = ARFenceCore.fold([a, b, .movePost(id: UUID(), postId: UUID(), to: .zero)])
        expect(movedMissing == ARFenceCore.fold([a, b]), "17 movePost on missing post is no-op")

        let gid = UUID()
        let patched = ARFenceCore.fold([
            a, b, .placeGate(id: gid, spec: gateSpec(pa, pb, pos: 1, width: 1)),
            .setGateConfig(id: UUID(), gateId: gid, patch: ARFenceCore.GatePatch(gateWidth: 2, hingeFlipped: true)),
        ])
        expect(patched.gates[0].spec.gateWidth == 2 && patched.gates[0].spec.hingeFlipped
               && patched.gates[0].spec.placement == .offsetFromStart(1) && !patched.gates[0].spec.facingFlipped,
               "18 setGateConfig patches only given fields")

        let patchMissing = ARFenceCore.fold([a, b, .setGateConfig(id: UUID(), gateId: UUID(), patch: ARFenceCore.GatePatch(gateWidth: 5))])
        expect(patchMissing.gates.isEmpty, "19 setGateConfig on missing gate is no-op")

        let segmentKey = ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb)
        let ov = ARFenceCore.fold([a, b, .setSegmentOverride(id: UUID(), key: segmentKey, override: ARFenceCore.SegmentOverride(panelHeight: 1.5))])
        expect(ov.segmentOverrides[segmentKey]?.panelHeight == 1.5, "20 override set")
        let ovCleared = ARFenceCore.fold([a, b,
            .setSegmentOverride(id: UUID(), key: segmentKey, override: ARFenceCore.SegmentOverride(panelHeight: 1.5)),
            .setSegmentOverride(id: UUID(), key: segmentKey, override: nil),
        ])
        expect(ovCleared.segmentOverrides[segmentKey] == nil, "21 override cleared")

        // ---- deleteSegment ----

        let del1 = ARFenceCore.fold([a, b, c, d, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pb, endPostId: pc))])
        expect(del1.runs == [[pa, pb], [pc, pd]], "22 delete middle segment splits open run", "\(del1.runs)")

        let del2 = ARFenceCore.fold([a, b, c, d, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb))])
        expect(del2.runs == [[pb, pc, pd]], "23 delete first segment drops head", "\(del2.runs)")

        let del3 = ARFenceCore.fold([a, b, c, close, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pb, endPostId: pc))])
        expect(del3.runs == [[pc, pa, pb]], "24 delete on closed run reopens stitched", "\(del3.runs)")

        let del4 = ARFenceCore.fold([a, b, c, close, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pc, endPostId: pa))])
        expect(del4.runs == [[pa, pb, pc]], "25 delete closing segment reopens in place", "\(del4.runs)")

        let del5 = ARFenceCore.fold([
            a, b, c,
            .placeGate(id: UUID(), spec: gateSpec(pa, pb)),
            .setSegmentOverride(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb), override: ARFenceCore.SegmentOverride(panelHeight: 2)),
            .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb)),
        ])
        expect(del5.gates.isEmpty && del5.segmentOverrides.isEmpty, "26 delete removes gate and override on segment")

        let delMissing = ARFenceCore.fold([a, b, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: UUID(), endPostId: UUID()))])
        expect(delMissing.runs == [[pa, pb]], "27 delete on missing segment is no-op")

        // ---- isolated posts after deleteSegment ----

        expect(Set(del1.posts.keys) == [pa, pb, pc, pd], "54 delete middle segment keeps every post")
        expect(Set(del2.posts.keys) == [pb, pc, pd], "55 delete first segment removes the isolated head post", "\(del2.posts.keys)")
        expect(del3.posts.count == 3 && del4.posts.count == 3, "56 delete on closed run never isolates a post")

        let delTail = ARFenceCore.fold([a, b, c, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pb, endPostId: pc))])
        let delTailNext = ARFenceCore.fold([a, b, c, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pb, endPostId: pc)), d, .placePost(id: UUID(), position: .init(5, 0, 0))])
        expect(
            Set(delTail.posts.keys) == [pa, pb] && delTail.runs == [[pa, pb]] && delTailNext.runs.count == 2 && delTailNext.runs[1].first == pd,
            "57 delete last segment of current run removes its tail post and the next post starts a new run", "\(delTailNext.runs)"
        )

        let delPair = ARFenceCore.fold([a, b, snr, c, d, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb))])
        let delCurrentPair = ARFenceCore.fold([a, b, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb)), c])
        expect(
            Set(delPair.posts.keys) == [pc, pd] && delPair.runs == [[pc, pd]] && Set(delCurrentPair.posts.keys) == [pc] && delCurrentPair.runs.isEmpty,
            "58 delete the only segment of a run removes both posts", "\(delPair.posts.keys) \(delCurrentPair.posts.keys)"
        )

        let delLone = ARFenceCore.fold([a, b, snr, c, .deleteSegment(id: UUID(), key: ARFenceCore.SegmentKey(startPostId: pa, endPostId: pb))])
        expect(Set(delLone.posts.keys) == [pc] && Set(delMissing.posts.keys) == [pa, pb], "59 a lone current post that was not an endpoint survives", "\(delLone.posts.keys)")

        let isolationDiff = ARFenceCore.diff(from: ARFenceCore.fold([a, b, c]), to: delTail)
        let restoreDiff = ARFenceCore.diff(from: delTail, to: ARFenceCore.fold([a, b, c]))
        expect(
            isolationDiff.removedPostIds == [pc] && restoreDiff.addedPostIds == [pc] && restoreDiff.dirtySegmentKeys == [ARFenceCore.SegmentKey(startPostId: pb, endPostId: pc)],
            "60 undoing the delete brings the isolated post back with its segment", "\(isolationDiff) \(restoreDiff)"
        )

        // ---- gate replacement & pruning ----

        let g1 = UUID(); let g2 = UUID()
        let replaced = ARFenceCore.fold([a, b,
            .placeGate(id: g1, spec: gateSpec(pa, pb, width: 1)),
            .placeGate(id: g2, spec: gateSpec(pa, pb, width: 2)),
        ])
        expect(replaced.gates.count == 1 && replaced.gates[0].id == g2, "28 second gate on same segment replaces first")

        let orphan = ARFenceCore.fold([a, .placeGate(id: UUID(), spec: gateSpec(pa, pb))])
        expect(orphan.gates.isEmpty, "29 gate with no backing segment pruned")

        // ---- document diff ----

        func key(_ s: UUID, _ e: UUID) -> ARFenceCore.SegmentKey {
            ARFenceCore.SegmentKey(startPostId: s, endPostId: e)
        }

        let (dpa, da) = post(.init(0, 0, 0))
        let (dpb, db) = post(.init(1, 0, 0))
        let (dpc, dc) = post(.init(2, 0, 0))
        let (dpd, dd) = post(.init(3, 0, 0))
        let baseOps: [ARFenceCore.Operation] = [da, db, dc, dd]
        let baseDoc = ARFenceCore.fold(baseOps)

        expect(ARFenceCore.diff(from: ARFenceCore.Document(), to: ARFenceCore.Document()).isEmpty, "30 diff of empty documents is empty")
        expect(ARFenceCore.diff(from: baseDoc, to: ARFenceCore.fold(baseOps)).isEmpty, "31 diff of identical folds is empty")

        let movedDoc = ARFenceCore.fold(baseOps + [.movePost(id: UUID(), postId: dpb, to: .init(1, 0, 1))])
        let movedDiff = ARFenceCore.diff(from: baseDoc, to: movedDoc)
        expect(
            movedDiff.movedPostIds == [dpb] && movedDiff.dirtySegmentKeys == [key(dpa, dpb), key(dpb, dpc)]
                && movedDiff.addedPostIds.isEmpty && movedDiff.removedPostIds.isEmpty,
            "32 movePost dirties only adjacent segments", "\(movedDiff)"
        )

        let dg = UUID()
        let gateOps = baseOps + [.placeGate(id: dg, spec: gateSpec(dpa, dpb))]
        let gateWidthDiff = ARFenceCore.diff(
            from: ARFenceCore.fold(gateOps),
            to: ARFenceCore.fold(gateOps + [.setGateConfig(id: UUID(), gateId: dg, patch: ARFenceCore.GatePatch(gateWidth: 2))])
        )
        expect(gateWidthDiff.dirtySegmentKeys == [key(dpa, dpb)] && gateWidthDiff.movedPostIds.isEmpty, "33 gate width change dirties only its segment", "\(gateWidthDiff)")

        let overrideDiff = ARFenceCore.diff(
            from: baseDoc,
            to: ARFenceCore.fold(baseOps + [.setSegmentOverride(id: UUID(), key: key(dpb, dpc), override: ARFenceCore.SegmentOverride(panelHeight: 2))])
        )
        expect(overrideDiff.dirtySegmentKeys == [key(dpb, dpc)], "34 override change dirties only its segment", "\(overrideDiff)")

        let (dpe, de) = post(.init(4, 0, 0))
        let grownDiff = ARFenceCore.diff(from: baseDoc, to: ARFenceCore.fold(baseOps + [de]))
        expect(grownDiff.addedPostIds == [dpe] && grownDiff.dirtySegmentKeys == [key(dpd, dpe)], "35 appended post dirties only the new segment", "\(grownDiff)")

        let shrunkDiff = ARFenceCore.diff(from: baseDoc, to: ARFenceCore.fold(baseOps + [.deleteSegment(id: UUID(), key: key(dpb, dpc))]))
        expect(shrunkDiff.dirtySegmentKeys == [key(dpb, dpc)], "36 only the deleted segment is dirty", "\(shrunkDiff)")

        let closedDiff = ARFenceCore.diff(
            from: ARFenceCore.fold([da, db, dc]),
            to: ARFenceCore.fold([da, db, dc, .closePath(id: UUID(), startPostId: dpa)])
        )
        expect(closedDiff.dirtySegmentKeys == [key(dpc, dpa)], "37 closePath dirties only the closing segment", "\(closedDiff)")

        // ---- post incidence ----

        let openDoc = ARFenceCore.fold([da, db, dc])
        expect(
            Set(openDoc.segmentKeys(touching: dpb)) == [key(dpa, dpb), key(dpb, dpc)]
                && openDoc.segmentKeys(touching: dpa) == [key(dpa, dpb)] && openDoc.segmentKeys(touching: dpd).isEmpty,
            "39 open run: middle post touches two segments, end post one, unplaced post none"
        )
        let closedDoc = ARFenceCore.fold([da, db, dc, .closePath(id: UUID(), startPostId: dpa)])
        expect(Set(closedDoc.segmentKeys(touching: dpa)) == [key(dpa, dpb), key(dpc, dpa)], "40 closed run: first post also touches the closing segment")
        let cutDoc = ARFenceCore.fold([da, db, dc, .deleteSegment(id: UUID(), key: key(dpb, dpc))])
        expect(cutDoc.segmentKeys(touching: dpc).isEmpty && cutDoc.segmentKeys(touching: dpb) == [key(dpa, dpb)], "41 deleted segment leaves both posts' incidence")

        // ---- gate config patches ----

        let cfgGate = UUID()
        let cfgDoc = ARFenceCore.fold(baseOps + [
            .placeGate(id: cfgGate, spec: gateSpec(dpa, dpb, pos: 0.5, width: 1)),
            .setGateConfig(id: UUID(), gateId: cfgGate, patch: ARFenceCore.GatePatch(leaf: .double, facingFlipped: true, hingeFlipped: true)),
        ])
        expect(
            cfgDoc.gates[0].spec.leaf == .double && cfgDoc.gates[0].spec.facingFlipped && cfgDoc.gates[0].spec.hingeFlipped
                && cfgDoc.gates[0].spec.gateWidth == 1 && cfgDoc.gates[0].spec.placement == .offsetFromStart(0.5),
            "42 leaf/facing/hinge patch leaves width and position alone"
        )
        let cfgUndone = ARFenceCore.fold(baseOps + [.placeGate(id: cfgGate, spec: gateSpec(dpa, dpb, pos: 0.5, width: 1))])
        expect(cfgUndone.gates[0].spec == gateSpec(dpa, dpb, pos: 0.5, width: 1), "43 dropping the config op restores the placed spec")

        // ---- gate placement & fit ----

        let runL: Float = 3.4219
        let tol: Float = 0.12
        expect(ARFenceCore.GatePlacement.from(centerAlongRunXZ: 0.4572, gateWidth: 0.9144, runLengthXZ: runL, epsilon: 1e-4) == .flushStart, "44 slider at the lower bound captures flushStart")
        expect(ARFenceCore.GatePlacement.from(centerAlongRunXZ: runL - 0.4572, gateWidth: 0.9144, runLengthXZ: runL, epsilon: 1e-4) == .flushEnd, "45 slider at the upper bound captures flushEnd")
        expect(ARFenceCore.GatePlacement.from(centerAlongRunXZ: 1.7, gateWidth: 0.9144, runLengthXZ: runL, epsilon: 1e-4) == .offsetFromStart(1.7), "46 anything in between is a free offset")

        func spec(_ p: ARFenceCore.GatePlacement, _ w: Float) -> ARFenceCore.GateSpec {
            ARFenceCore.GateSpec(startPostId: dpa, endPostId: dpb, placement: p, gateWidth: w)
        }
        let wide = spec(.flushStart, 1.2192).resolve(runLengthXZ: runL, tolerance: tol)
        let narrow = spec(.flushStart, 0.9144).resolve(runLengthXZ: runL, tolerance: tol)
        expect(abs(wide.center - 0.6096) < 1e-5 && abs(narrow.center - 0.4572) < 1e-5 && wide.fit == .fits, "47 a flush gate hugs its post through a widen/narrow round trip")
        let endFlush = spec(.flushEnd, 1.2192).resolve(runLengthXZ: runL, tolerance: tol)
        expect(abs(endFlush.center - (runL - 0.6096)) < 1e-5, "48 flushEnd resolves against the end post")
        let offsetOut = spec(.offsetFromStart(3.2), 0.9144).resolve(runLengthXZ: runL, tolerance: tol)
        expect(abs(offsetOut.center - (runL - 0.4572)) < 1e-5 && offsetOut.fit == .fits, "49 a free offset past the end is clamped, not stored")
        let filled = spec(.offsetFromStart(0.6), 0.9144).resolve(runLengthXZ: 0.98, tolerance: tol)
        expect(abs(filled.center - 0.49) < 1e-5 && filled.fit == .filled, "50 a run within tolerance of the gate width is filled and centered")
        let shortStart = spec(.flushStart, 1.2192).resolve(runLengthXZ: 0.9, tolerance: tol)
        let shortEnd = spec(.flushEnd, 1.2192).resolve(runLengthXZ: 0.9, tolerance: tol)
        let shortFree = spec(.offsetFromStart(0.3), 1.2192).resolve(runLengthXZ: 0.9, tolerance: tol)
        expect(abs(shortStart.center - 0.6096) < 1e-5 && shortStart.fit == .tooShort, "51 too short: a start-flush gate keeps its post and overhangs the end")
        expect(abs(shortEnd.center - (0.9 - 0.6096)) < 1e-5 && shortEnd.fit == .tooShort, "52 too short: an end-flush gate keeps its post and overhangs the start")
        expect(abs(shortFree.center - 0.45) < 1e-5 && shortFree.fit == .tooShort, "53 too short: a free gate centers on the run")

        // ---- output naming ----

        expect(ARFenceCore.GateLeaf.single.outputName == "single" && ARFenceCore.GateLeaf.double.outputName == "double", "38 gate leaf output names are stable")

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")

        XCTAssertEqual(failures, 0, "see the FAIL lines above")
    }
}
