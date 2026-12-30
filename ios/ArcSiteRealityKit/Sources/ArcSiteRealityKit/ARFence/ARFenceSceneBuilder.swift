//
//  ARFenceSceneBuilder.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/8/20.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import Foundation
import RealityKit
import simd

struct FencePanelTagComponent: Component { }
struct FencePostTagComponent: Component { }

struct FencePanelMetadataComponent: Component {
    var startPostId: UUID
    var endPostId: UUID
    var isGate: Bool
    var baseSegmentLengthXZ: Float
    var segmentStartAlongRunXZ: Float
    var segmentLengthAlongRunXZ: Float
}

struct FenceRunBuildResult {
    let anchor: AnchorEntity
    let panelRoots: [Entity]
    let generatedPosts: [ModelEntity]
}

/* Builds fence entities from explicit inputs only — no ViewModel access, no AR session state. Main thread only: the kit's model cache is unsynchronized. */
struct ARFenceSceneBuilder {
    // Every piece comes from it at its real size.
    let kit: ARFenceKitModels
    // Mirror across the run axis (local z), baked into the mesh: negative scale renders inside-out in RealityKit.
    var facingFlipped = false

    func makePostEntity() -> ModelEntity? {
        kit.makePost(.alone)
    }

    func setupFenceRun(
        from: AnchorEntity,
        to: AnchorEntity,
        startPostId: UUID,
        endPostId: UUID,
        segmentOffsetAlongRunXZ: Float = 0,
    ) -> FenceRunBuildResult {
        kit.makeStretch(
            from: from.position(relativeTo: nil),
            to: to.position(relativeTo: nil),
            startPostId: startPostId,
            endPostId: endPostId,
            offsetAlongRunXZ: segmentOffsetAlongRunXZ,
            facingFlipped: facingFlipped,
        )
    }

    // Gate root at the gate start along the run with the leaf as a local child; the swing flip stacks on the segment's facing flip.
    func makeGateEntity(
        startPostId: UUID,
        endPostId: UUID,
        gateWidth: Float,
        leaf: ARFenceCore.GateLeaf = .single,
        segmentStartAlongRunXZ: Float,
        shearLift: Float,
        hingeFlipped: Bool,
        facingFlipped: Bool,
    ) -> Entity {
        // Only a kit without gates has none to give, and such a kit offers none.
        guard let index = kit.kit.gateIndex(leaf: leaf, width: gateWidth) else { return Entity() }
        return kit.makeGate(
            index: index,
            startPostId: startPostId,
            endPostId: endPostId,
            startAlongRunXZ: segmentStartAlongRunXZ,
            slope: shearLift / gateWidth,
            hingeFlipped: hingeFlipped,
            facingFlipped: facingFlipped != self.facingFlipped,
        )
    }

    func makeShearedPreviewBoxMesh(
        length: Float,
        height: Float,
        depth: Float,
        lift: Float,
    ) throws -> MeshResource {
        let halfDepth = depth / 2
        let nearStartBottom = SIMD3<Float>(0, 0, halfDepth)
        let farStartBottom = SIMD3<Float>(0, 0, -halfDepth)
        let nearStartTop = SIMD3<Float>(0, height, halfDepth)
        let farStartTop = SIMD3<Float>(0, height, -halfDepth)
        let nearEndBottom = SIMD3<Float>(length, lift, halfDepth)
        let farEndBottom = SIMD3<Float>(length, lift, -halfDepth)
        let nearEndTop = SIMD3<Float>(length, lift + height, halfDepth)
        let farEndTop = SIMD3<Float>(length, lift + height, -halfDepth)

        var positions = [SIMD3<Float>]()
        var normals = [SIMD3<Float>]()
        var indices = [UInt32]()

        func addFace(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
            let startIndex = UInt32(positions.count)
            let normal = normalize(simd_cross(b - a, c - a))
            positions.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: Array(repeating: normal, count: 4))
            indices.append(contentsOf: [
                startIndex, startIndex + 1, startIndex + 2,
                startIndex, startIndex + 2, startIndex + 3,
            ])
        }

        addFace(nearStartBottom, nearEndBottom, nearEndTop, nearStartTop)
        addFace(farEndBottom, farStartBottom, farStartTop, farEndTop)
        addFace(farStartBottom, nearStartBottom, nearStartTop, farStartTop)
        addFace(nearEndBottom, farEndBottom, farEndTop, nearEndTop)
        addFace(nearStartTop, nearEndTop, farEndTop, farStartTop)
        addFace(farStartBottom, farEndBottom, nearEndBottom, nearStartBottom)

        var descriptor = MeshDescriptor(name: "ARFenceAdjustmentPreviewBox")
        descriptor.positions = MeshBuffer(positions)
        descriptor.normals = MeshBuffer(normals)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
