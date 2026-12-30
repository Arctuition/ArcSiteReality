import Foundation
import RealityKit
import simd
import XCTest
@testable import ArcSiteRealityKit

/// Writes small kits in the format of docs/fence-kit.md, so the tests need no file from the engine.
struct KitWriter {
    var json: [String: Any]
    var blob = Data()

    /// A box, in metres.
    struct Box {
        var material = 0
        var min: SIMD3<Float>
        var max: SIMD3<Float>
    }

    /// Two materials (a board and a masked mesh), 2 m sections, panels in front of the posts and off the ground.
    static func sample(
        material: String = "wood",
        withGates: Bool = true,
        choice: ARFenceStyleChoice = .init(styleId: "test-style", color: "Natural", heightFt: 6),
        sectionWidth: Float = 2,
        gateWidthsFt: (single: Double, double: Double) = (3, 6)
    ) -> KitWriter {
        var kit = KitWriter(json: [
            "version": 1, "styleId": choice.styleId, "material": material, "style": "test", "color": choice.color, "heightFt": choice.heightFt,
            "sectionWidth": sectionWidth, "height": 1.8,
            "materials": [
                ["name": "main", "baseColor": [0.5, 0.3, 0.1], "metallic": 0, "roughness": 0.9, "mask": NSNull(), "alphaCutoff": 0.5],
                ["name": "mesh", "baseColor": [0.1, 0.1, 0.1], "metallic": 0.5, "roughness": 0.4, "mask": "chain_link", "alphaCutoff": 0.5],
            ],
        ])
        func panel(_ width: Float) -> [Box] {
            [Box(min: [0, 0.05, 0.05], max: [width, 1, 0.07]), Box(material: 1, min: [0, 1, 0.055], max: [width, 1.8, 0.06])]
        }
        func gate(_ type: String, _ widthFt: Double) -> [String: Any] {
            let width = widthFt * 0.3048
            return ["type": type, "widthFt": widthFt, "width": width, "piece": kit.piece(panel(Float(width)))]
        }
        kit.json["panel"] = kit.piece(panel(sectionWidth))
        let post = Box(min: [-0.05, 0, -0.05], max: [0.05, 1.9, 0.05])
        let bar = Box(min: [0.055, 0.1, 0.05], max: [0.07, 1.8, 0.06])
        kit.json["posts"] = [
            "line": kit.piece([post]), "end": kit.piece([post, bar]), "corner": kit.piece([post]), "gate": kit.piece([post, bar]),
        ]
        kit.json["gates"] = withGates ? [
            gate("single", gateWidthsFt.single),
            gate("double", gateWidthsFt.double),
        ] : []
        return kit
    }

    mutating func piece(_ boxes: [Box]) -> [String: Any] {
        let parts = boxes.map { add($0) }
        return ["min": [0, 0, 0], "max": [0, 0, 0], "parts": parts]
    }

    private mutating func add(_ box: Box) -> [String: Any] {
        var positions = [Float](), normals = [Float](), uvs = [Float](), indices = [UInt32]()
        for axis in 0..<3 {
            for side in 0..<2 {
                let (u, v) = ((axis + 1) % 3, (axis + 2) % 3)
                let first = UInt32(positions.count / 3)
                for corner in [(0, 0), (1, 0), (1, 1), (0, 1)] {
                    var point = SIMD3<Float>()
                    point[axis] = side == 0 ? box.min[axis] : box.max[axis]
                    point[u] = corner.0 == 0 ? box.min[u] : box.max[u]
                    point[v] = corner.1 == 0 ? box.min[v] : box.max[v]
                    var normal = SIMD3<Float>()
                    normal[axis] = side == 0 ? -1 : 1
                    positions += [point.x, point.y, point.z]
                    normals += [normal.x, normal.y, normal.z]
                    uvs += [point.x * 10, point.y * 10]
                }
                indices += (side == 1 ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2]).map { first + $0 }
            }
        }
        func append<T>(_ values: [T]) -> Int {
            defer { values.withUnsafeBytes { blob.append(contentsOf: $0) } }
            return blob.count
        }
        return [
            "material": box.material, "vertexCount": positions.count / 3, "indexCount": indices.count,
            "positions": append(positions), "normals": append(normals), "uvs": append(uvs), "indices": append(indices),
        ]
    }

    func data() throws -> Data {
        var text = try JSONSerialization.data(withJSONObject: json)
        while (8 + text.count) % 4 != 0 { text.append(0x20) }
        var data = Data("AFK1".utf8)
        withUnsafeBytes(of: UInt32(text.count).littleEndian) { data.append(contentsOf: $0) }
        return data + text + blob
    }

    /// The same kit with one part's field changed, for hostile files: change("panel", "positions", to: -4).
    func changing(_ piece: String, _ field: String, to value: Any) -> KitWriter {
        var copy = self
        var object = copy.json[piece] as! [String: Any]
        var parts = object["parts"] as! [[String: Any]]
        parts[0][field] = value
        object["parts"] = parts
        copy.json[piece] = object
        return copy
    }
}

/// The screen's view model over an ARView without a camera, driven the way the buttons drive it.
@MainActor
final class FenceSession {
    let arView = ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 300), cameraMode: .nonAR, automaticallyConfigureSession: false)
    let viewModel: ARFenceViewModel
    private(set) var posts = [UUID]()
    private let messages = Messages()
    var toasts: [String] { messages.shown }

    private final class Messages {
        var shown = [String]()
    }

    init(kit: ARFenceKit, kitStyles: ARFenceKitStyles? = nil, lookTuner: ARFenceLookTuner? = nil) throws {
        viewModel = ARFenceViewModel(
            isLocationPhotoEnabled: false,
            onCancel: {},
            onFinish: { _ in },
            onPlacePost: {},
            onConstructDistanceString: { "\($0)" },
            onSharePhotos: { _, _ in },
            onShowToast: { [messages] in messages.shown.append($0) },
            arView: arView,
            kit: try ARFenceKitModels(kit: kit),
            kitStyles: kitStyles,
            lookTuner: lookTuner
        )
    }

    func place(_ positions: SIMD3<Float>...) {
        for position in positions {
            let reticle = AnchorEntity()
            reticle.position = position
            viewModel.placePost(at: reticle)
            guard case .placePost(let id, _) = viewModel.operations.last else { return XCTFail("no post at \(position)") }
            posts.append(id)
        }
    }

    /// Puts a gate on the section after post `index` and has the screen rebuild that section, by a tiny post drag.
    func addGate(after index: Int, placement: ARFenceCore.GatePlacement, gate: Int = 0, hingeFlipped: Bool = false) throws {
        let kitGate = viewModel.kit.kit.gates[gate]
        viewModel.operations.append(.placeGate(id: UUID(), spec: .init(
            startPostId: posts[index],
            endPostId: posts[(index + 1) % posts.count],
            placement: placement,
            gateWidth: kitGate.width,
            leaf: kitGate.leaf,
            hingeFlipped: hingeFlipped
        )))
        let position = try XCTUnwrap(ARFenceCore.fold(viewModel.operations).posts[posts[index]]?.position)
        viewModel.beginPostDrag(posts[index])
        viewModel.updatePostDrag(to: position + [0.001, 0, 0])
        viewModel.endPostDrag()
    }

    var anchors: [Entity] { arView.scene.anchors.map { $0 as! Entity } }

    func entities<C: Component>(with type: C.Type) -> [Entity] {
        func collect(_ entity: Entity) -> [Entity] {
            (entity.components[type] != nil ? [entity] : []) + entity.children.flatMap(collect)
        }
        return anchors.flatMap(collect)
    }

    /// Role and world position of every kit post standing in the scene.
    var standingPosts: [(role: ARFenceKit.PostRole, mirrored: Bool, position: SIMD3<Float>)] {
        entities(with: ARFenceKitModels.PlacedPostComponent.self).map {
            let post = $0.components[ARFenceKitModels.PlacedPostComponent.self]!.post
            return (post.role, post.mirrored, $0.position(relativeTo: nil))
        }
    }
}
