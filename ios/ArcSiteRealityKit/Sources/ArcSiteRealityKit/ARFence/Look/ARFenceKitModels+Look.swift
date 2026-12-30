//
//  ARFenceKitModels+Look.swift
//  ArcSiteRealityKit
//
//  The tuned look on the kit's materials and meshes, on what is made from now on and on what already stands.
//

import RealityKit
import UIKit

extension ARFenceKitModels {
    // What a model was made from, to make it again or give it new materials.
    struct PieceComponent: Component {
        let id: PieceID
        let shape: Shape
        let build: Build
        let materialIndices: [Int]
    }

    // How a piece's parts become a mesh.
    struct Build: Hashable {
        enum Parts { case all, withoutWires, onlyWires }

        var parts = Parts.all
        var hasDetail = false
    }

    private static let materialKeys: [ARFenceLook.Key] = [.colorBrightness, .metal, .roughness, .specular, .clearcoat]
    private static let detailKeys: [ARFenceLook.Key] = [.boardEdges, .boardEdgeWidth, .woodGrain]

    static func isKitChange(from old: ARFenceLook, to look: ARFenceLook) -> Bool {
        look.differs(from: old, in: materialKeys + detailKeys) || look.hasFenceShadows != old.hasFenceShadows
    }

    var isWood: Bool { kit.material == "wood" }

    private var hasDetail: Bool {
        kit.hasBoards && look[.boardEdges] > 0 || isWood && look[.woodGrain] > 0
    }

    /// The materials with the look on them. All values are written, the default ones too: a model keeps the value of
    /// the material it had before for one that its new material leaves out.
    func tunedMaterials() -> [RealityKit.Material] {
        zip(kitMaterials, kit.materials).map { material, source in
            guard var tuned = material as? PhysicallyBasedMaterial else { return material }
            tuned.baseColor = .init(tint: UIColor(linearRGB: source.baseColor * Float(look[.colorBrightness])))
            tuned.metallic = .init(floatLiteral: min(source.metallic * Float(look[.metal]), 1))
            tuned.roughness = .init(floatLiteral: min(max(source.roughness + Float(look[.roughness]), 0), 1))
            tuned.specular = .init(floatLiteral: Float(look[.specular]))
            tuned.clearcoat = .init(floatLiteral: Float(look[.clearcoat]))
            guard hasDetail, source.mask == nil else { return tuned }
            return (try? ARFenceLookDetail.material(tuned, look: look, isWood: isWood)) ?? tuned
        }
    }

    // A chain link's shadow comes out nearly solid. Its wires can be kept from casting one from iOS 18.
    func build(for id: PieceID) -> Build {
        let hasWires = piece(id).parts.contains(where: isWires) && !piece(id).parts.allSatisfy(isWires)
        guard #available(iOS 18.0, *), look.hasFenceShadows, hasWires else { return Build(hasDetail: hasDetail) }
        return Build(parts: .withoutWires, hasDetail: hasDetail)
    }

    func piece(_ id: PieceID, build: Build) -> ARFenceKit.Piece {
        let piece = piece(id)
        guard build != Build() else { return piece }
        let key = MeshKey(piece: id, shape: Shape(), build: build)
        if let cached = builtPieces[key] { return cached }
        var parts = piece.parts.filter { build.parts == .all || isWires($0) == (build.parts == .onlyWires) }
        if build.hasDetail {
            parts = parts.map { kit.materials[$0.material].mask == nil ? ARFenceLookDetail.withFaceCoordinates($0) : $0 }
        }
        let built = ARFenceKit.Piece(parts: parts, min: piece.min, max: piece.max)
        builtPieces[key] = built
        return built
    }

    private func isWires(_ part: ARFenceKit.Part) -> Bool {
        kit.materials[part.material].mask == .chainLink
    }

    /// Gives a model that already stands the look of now.
    func refresh(_ entity: ModelEntity) {
        guard let made = entity.components[PieceComponent.self] else { return }
        if made.build.parts == .onlyWires || made.build == build(for: made.id) {
            entity.model?.materials = made.materialIndices.map { materials[$0] }
        } else {
            do {
                try setModel(of: entity, to: made.id, shape: made.shape)
            } catch {
                print("Failed to refresh a kit piece: \(error.localizedDescription)")
            }
        }
    }
}

extension ARFenceLook {
    var hasFenceShadows: Bool {
        isOn(.sun) && (isOn(.fenceShadow) || isOn(.groundShadow))
    }
}
