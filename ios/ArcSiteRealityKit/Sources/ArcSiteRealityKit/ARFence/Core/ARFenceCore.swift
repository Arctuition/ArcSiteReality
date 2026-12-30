//
//  ARFenceCore.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/8/14.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import Foundation
import simd

// Platform-free fence domain model; only Foundation and simd may be imported here.
enum ARFenceCore {
    struct SegmentKey: Hashable {
        let startPostId: UUID
        let endPostId: UUID
    }

    enum GateLeaf: Equatable {
        case single
        case double

        // Output schema and BIM ARFenceGateStyle share this spelling.
        var outputName: String {
            switch self {
            case .single:
                return "single"
            case .double:
                return "double"
            }
        }
    }

    // Where the gate sits along its run. The flush cases are captured at the range bounds, so a gate that hugs a post keeps hugging it through width changes and post moves.
    enum GatePlacement: Equatable {
        case flushStart
        case flushEnd
        case offsetFromStart(Float)

        static func from(centerAlongRunXZ center: Float, gateWidth: Float, runLengthXZ: Float, epsilon: Float) -> GatePlacement {
            let halfWidth = gateWidth / 2
            if center <= halfWidth + epsilon { return .flushStart }
            if center >= runLengthXZ - halfWidth - epsilon { return .flushEnd }
            return .offsetFromStart(center)
        }
    }

    // fits: room to spare; filled: the gate is the opening (within tolerance); tooShort: the run cannot hold the gate.
    enum GateFit: Equatable {
        case fits
        case filled
        case tooShort
    }

    struct GateSpec: Equatable {
        var startPostId: UUID
        var endPostId: UUID
        var placement: GatePlacement
        var gateWidth: Float
        var leaf: GateLeaf = .single
        var facingFlipped: Bool = false
        var hingeFlipped: Bool = false

        var segmentKey: SegmentKey {
            SegmentKey(startPostId: startPostId, endPostId: endPostId)
        }

        // Center along the run for the current run length; never written back — intent stays in the log, geometry is resolved where it is consumed.
        func resolve(runLengthXZ: Float, tolerance: Float) -> (center: Float, fit: GateFit) {
            let halfWidth = gateWidth / 2
            if abs(runLengthXZ - gateWidth) <= tolerance {
                return (runLengthXZ / 2, .filled)
            }
            if runLengthXZ < gateWidth {
                switch placement {
                case .flushStart: return (halfWidth, .tooShort)
                case .flushEnd: return (runLengthXZ - halfWidth, .tooShort)
                case .offsetFromStart: return (runLengthXZ / 2, .tooShort)
                }
            }
            switch placement {
            case .flushStart: return (halfWidth, .fits)
            case .flushEnd: return (runLengthXZ - halfWidth, .fits)
            case .offsetFromStart(let center): return (min(max(center, halfWidth), runLengthXZ - halfWidth), .fits)
            }
        }
    }

    struct GatePatch: Equatable {
        var placement: GatePlacement? = nil
        var gateWidth: Float? = nil
        var leaf: GateLeaf? = nil
        var facingFlipped: Bool? = nil
        var hingeFlipped: Bool? = nil
    }

    struct SegmentOverride: Equatable {
        var styleBundleName: String? = nil
        var panelWidth: Float? = nil
        var panelHeight: Float? = nil
        var facingFlipped: Bool = false
    }

    enum Operation: Identifiable, Equatable {
        case placePost(id: UUID, position: SIMD3<Float>)
        case placeGate(id: UUID, spec: GateSpec)
        case closePath(id: UUID, startPostId: UUID)
        case startNewRun(id: UUID)
        case takePhoto(id: UUID, photoId: UUID, cameraTransform: simd_float4x4, cameraIntrinsics: simd_float3x3)
        case movePost(id: UUID, postId: UUID, to: SIMD3<Float>)
        case setSegmentOverride(id: UUID, key: SegmentKey, override: SegmentOverride?)
        case setGateConfig(id: UUID, gateId: UUID, patch: GatePatch)
        case deleteSegment(id: UUID, key: SegmentKey)

        var id: UUID {
            switch self {
            case .placePost(let id, _),
                 .placeGate(let id, _),
                 .closePath(let id, _),
                 .startNewRun(let id),
                 .takePhoto(let id, _, _, _),
                 .movePost(let id, _, _),
                 .setSegmentOverride(let id, _, _),
                 .setGateConfig(let id, _, _),
                 .deleteSegment(let id, _):
                return id
            }
        }

        // The gate it places or sets.
        var gateId: UUID? {
            switch self {
            case .placeGate(let id, _), .setGateConfig(_, let id, _):
                return id
            default:
                return nil
            }
        }
    }

    struct Post: Equatable {
        let id: UUID
        var position: SIMD3<Float>
    }

    struct Gate: Equatable {
        let id: UUID
        var spec: GateSpec
    }

    struct Photo: Equatable {
        let id: UUID
        let photoId: UUID
        let cameraTransform: simd_float4x4
        let cameraIntrinsics: simd_float3x3
    }

    // A run is an ordered list of post ids; closed runs repeat the first id at the end.
    struct Document: Equatable {
        var posts = [UUID: Post]()
        var runs = [[UUID]]()
        var gates = [Gate]()
        var segmentOverrides = [SegmentKey: SegmentOverride]()
        var photos = [Photo]()

        func gate(withId id: UUID) -> Gate? {
            gates.first { $0.id == id }
        }

        func gate(on key: SegmentKey) -> Gate? {
            gates.last { $0.spec.segmentKey == key }
        }

        func segmentKeys(touching postId: UUID) -> [SegmentKey] {
            segmentRunIndexes.keys.filter { $0.startPostId == postId || $0.endPostId == postId }
        }

        // ARFenceGateData.runIndex indexes into the runs array above.
        var segmentRunIndexes: [SegmentKey: Int] {
            var indexes = [SegmentKey: Int]()
            for (runIndex, run) in runs.enumerated() {
                for index in 1..<run.count {
                    indexes[SegmentKey(startPostId: run[index - 1], endPostId: run[index])] = runIndex
                }
            }
            return indexes
        }
    }

    struct DocumentDiff: Equatable {
        var addedPostIds = Set<UUID>()
        var removedPostIds = Set<UUID>()
        var movedPostIds = Set<UUID>()
        var dirtySegmentKeys = Set<SegmentKey>()

        var isEmpty: Bool {
            addedPostIds.isEmpty && removedPostIds.isEmpty && movedPostIds.isEmpty && dirtySegmentKeys.isEmpty
        }
    }

    // A segment is dirty when it exists on only one side or its projected content (endpoint positions, gate, override) changed.
    static func diff(from old: Document, to new: Document) -> DocumentDiff {
        var result = DocumentDiff()
        for id in old.posts.keys where new.posts[id] == nil {
            result.removedPostIds.insert(id)
        }
        for (id, post) in new.posts {
            guard let previous = old.posts[id] else {
                result.addedPostIds.insert(id)
                continue
            }
            if previous.position != post.position {
                result.movedPostIds.insert(id)
            }
        }
        let oldKeys = Set(old.segmentRunIndexes.keys)
        let newKeys = Set(new.segmentRunIndexes.keys)
        result.dirtySegmentKeys.formUnion(oldKeys.symmetricDifference(newKeys))
        for key in oldKeys.intersection(newKeys) {
            let endpointMoved = result.movedPostIds.contains(key.startPostId) || result.movedPostIds.contains(key.endPostId)
            if endpointMoved
                || old.gate(on: key)?.spec != new.gate(on: key)?.spec
                || old.segmentOverrides[key] != new.segmentOverrides[key] {
                result.dirtySegmentKeys.insert(key)
            }
        }
        return result
    }

    // Total function: events referencing missing targets are no-ops.
    static func fold(_ operations: [Operation]) -> Document {
        var document = Document()
        var currentRun = [UUID]()

        func endCurrentRun(closingWith startPostId: UUID? = nil) {
            defer { currentRun.removeAll() }
            var run = currentRun
            if let startPostId {
                run.append(startPostId)
            }
            guard run.count >= 2 else { return }
            document.runs.append(run)
        }

        for operation in operations {
            switch operation {
            case .placePost(let id, let position):
                document.posts[id] = Post(id: id, position: position)
                currentRun.append(id)
            case .closePath(_, let startPostId):
                endCurrentRun(closingWith: startPostId)
            case .startNewRun:
                endCurrentRun()
            case .placeGate(let id, let spec):
                document.gates.removeAll { $0.spec.segmentKey == spec.segmentKey }
                document.gates.append(Gate(id: id, spec: spec))
            case .takePhoto(let id, let photoId, let cameraTransform, let cameraIntrinsics):
                document.photos.append(Photo(
                    id: id,
                    photoId: photoId,
                    cameraTransform: cameraTransform,
                    cameraIntrinsics: cameraIntrinsics,
                ))
            case .movePost(_, let postId, let to):
                document.posts[postId]?.position = to
            case .setSegmentOverride(_, let key, let override):
                document.segmentOverrides[key] = override
            case .setGateConfig(_, let gateId, let patch):
                guard let index = document.gates.firstIndex(where: { $0.id == gateId }) else { break }
                var spec = document.gates[index].spec
                if let value = patch.placement { spec.placement = value }
                if let value = patch.gateWidth { spec.gateWidth = value }
                if let value = patch.leaf { spec.leaf = value }
                if let value = patch.facingFlipped { spec.facingFlipped = value }
                if let value = patch.hingeFlipped { spec.hingeFlipped = value }
                document.gates[index].spec = spec
            case .deleteSegment(_, let key):
                if let index = adjacentIndex(of: key, in: currentRun) {
                    let head = Array(currentRun[..<index])
                    if head.count >= 2 {
                        document.runs.append(head)
                    }
                    currentRun = Array(currentRun[index...])
                    removeSegmentPayload(key, in: &document)
                } else if !deleteMaterializedSegment(key, in: &document) {
                    break
                }
                // An endpoint left with no segment goes with the deleted one; a lone current post that was not an endpoint stays.
                for postId in [key.startPostId, key.endPostId] {
                    let isInRun = document.runs.contains { $0.contains(postId) } || (currentRun.count >= 2 && currentRun.contains(postId))
                    guard !isInRun else { continue }
                    document.posts.removeValue(forKey: postId)
                    currentRun.removeAll { $0 == postId }
                }
            }
        }
        endCurrentRun()

        pruneInvalidGates(in: &document)
        return document
    }

    private static func adjacentIndex(of key: SegmentKey, in run: [UUID]) -> Int? {
        guard run.count >= 2 else { return nil }
        for index in 1..<run.count where run[index - 1] == key.startPostId && run[index] == key.endPostId {
            return index
        }
        return nil
    }

    private static func removeSegmentPayload(_ key: SegmentKey, in document: inout Document) {
        document.gates.removeAll { $0.spec.segmentKey == key }
        document.segmentOverrides.removeValue(forKey: key)
    }

    private static func deleteMaterializedSegment(_ key: SegmentKey, in document: inout Document) -> Bool {
        for (runIndex, run) in document.runs.enumerated() {
            guard let index = adjacentIndex(of: key, in: run) else { continue }
            var head = Array(run[..<index])
            var tail = Array(run[index...])
            // Splitting a closed run reopens it as one stitched open run.
            if run.first == run.last, run.count > 2 {
                tail.removeLast()
                tail.append(contentsOf: head)
                head = []
            }
            var replacements = [[UUID]]()
            if head.count >= 2 { replacements.append(head) }
            if tail.count >= 2 { replacements.append(tail) }
            document.runs.replaceSubrange(runIndex...runIndex, with: replacements)
            removeSegmentPayload(key, in: &document)
            return true
        }
        return false
    }

    // Gates whose segment no longer exists carry no geometry.
    private static func pruneInvalidGates(in document: inout Document) {
        let validKeys = Set(document.segmentRunIndexes.keys)
        document.gates.removeAll { !validKeys.contains($0.spec.segmentKey) }
    }
}
