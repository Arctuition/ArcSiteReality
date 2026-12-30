import RealityKit
import simd
import XCTest
@testable import ArcSiteRealityKit

@MainActor
final class FenceKitTests: XCTestCase {
    private func kit(_ writer: KitWriter = .sample()) throws -> ARFenceKit {
        try ARFenceKit(data: writer.data())
    }

    // MARK: Reading

    func testReadsAKit() throws {
        let kit = try kit()
        XCTAssertEqual(kit.styleId, "test-style")
        XCTAssertEqual(kit.sectionWidth, 2)
        XCTAssertEqual(kit.materials.map(\.mask), [nil, .chainLink])
        XCTAssertEqual(kit.panel.parts.map(\.material), [0, 1])
        XCTAssertEqual(kit.panel.min, [0, 0.05, 0.05])
        XCTAssertEqual(kit.panel.max, [2, 1.8, 0.07])
        XCTAssertEqual(kit.gates.map(\.leaf), [.single, .double])
        XCTAssertEqual(kit.panel.parts[1].vertices[1].uv.x, kit.panel.parts[1].vertices[1].position.x * 10)
    }

    func testRefusesEveryTruncation() throws {
        let data = try KitWriter.sample().data()
        for length in Array(0..<64) + stride(from: 64, to: data.count, by: 97) + [data.count - 1] {
            XCTAssertThrowsError(try ARFenceKit(data: data.prefix(length)), "\(length) of \(data.count) bytes") {
                XCTAssertTrue($0 is ARFenceKitError)
            }
        }
    }

    func testRefusesHostileFiles() throws {
        let good = KitWriter.sample()
        var cases = [(String, KitWriter)]()
        for field in ["positions", "normals", "uvs", "indices"] {
            for value in [-4, good.blob.count - 4, Int.max, Int.max - 3] {
                cases.append(("\(field) at \(value)", good.changing("panel", field, to: value)))
            }
        }
        cases += [
            ("too many vertices", good.changing("panel", "vertexCount", to: Int.max / 2)),
            ("negative vertices", good.changing("panel", "vertexCount", to: -1)),
            ("vertices short of the indices", good.changing("panel", "vertexCount", to: 3)),
            ("not triangles", good.changing("panel", "indexCount", to: 35)),
            ("negative indices", good.changing("panel", "indexCount", to: -3)),
            ("material past the end", good.changing("panel", "material", to: 2)),
        ]
        for (key, value) in [("version", 2), ("sectionWidth", 0), ("sectionWidth", -1), ("height", 1e30), ("materials", []), ("posts", [:])] as [(String, Any)] {
            var writer = good
            writer.json[key] = value
            cases.append(("\(key) = \(value)", writer))
        }
        var noParts = good
        noParts.json["panel"] = ["min": [0, 0, 0], "max": [0, 0, 0], "parts": [Any]()]
        cases.append(("no parts", noParts))
        var notANumber = good
        notANumber.blob.replaceSubrange(0..<4, with: withUnsafeBytes(of: Float.nan) { Data($0) })
        cases.append(("NaN position", notANumber))
        for (name, writer) in cases {
            XCTAssertThrowsError(try ARFenceKit(data: writer.data()), name) { XCTAssertTrue($0 is ARFenceKitError, name) }
        }
        XCTAssertThrowsError(try ARFenceKit(contentsOf: URL(fileURLWithPath: "/no/such.kit")))
        XCTAssertThrowsError(try ARFenceKit(contentsOf: URL(fileURLWithPath: "/tmp")))
    }

    // Random damage may still read as a kit, but must never crash.
    func testSurvivesRandomDamage() throws {
        let data = try KitWriter.sample().data()
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var damaged = data
            for _ in 0..<4 {
                damaged[Int.random(in: 0..<damaged.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            _ = try? ARFenceKit(data: damaged)
        }
    }

    func testUnknownGateKindIsNotOffered() throws {
        var writer = KitWriter.sample()
        var gates = writer.json["gates"] as! [[String: Any]]
        gates[0]["type"] = "sliding"
        writer.json["gates"] = gates
        XCTAssertEqual(try kit(writer).gates.map(\.leaf), [.double])
    }

    // MARK: Cutting

    private func area(_ part: ARFenceKit.Part) -> Float {
        stride(from: 0, to: part.indices.count, by: 3).reduce(0) { sum, start in
            let corners = (0..<3).map { part.vertices[Int(part.indices[start + $0])].position }
            return sum + simd_length(simd_cross(corners[1] - corners[0], corners[2] - corners[0])) / 2
        }
    }

    // Triangles facing the way their normals point.
    private func facesOutward(_ part: ARFenceKit.Part) -> Bool {
        stride(from: 0, to: part.indices.count, by: 3).allSatisfy { start in
            let corners = (0..<3).map { part.vertices[Int(part.indices[start + $0])] }
            let face = simd_cross(corners[1].position - corners[0].position, corners[2].position - corners[0].position)
            return simd_dot(face, corners[0].normal) > 0
        }
    }

    func testCuttingKeepsMaterialsUvsAndArea() throws {
        let panel = try kit().panel
        let cut = ARFenceKitModels.shapedParts(of: panel, shape: .init(clipX: 0.5))
        XCTAssertEqual(cut.map(\.material), [0, 1])
        for (part, whole) in zip(cut, panel.parts) {
            // A box loses its far end and three quarters of its four long sides.
            let size = whole.vertices.reduce(SIMD3<Float>(repeating: 0)) { simd_max($0, $1.position) }
                - whole.vertices.reduce(SIMD3<Float>(repeating: 9)) { simd_min($0, $1.position) }
            XCTAssertEqual(area(part), 2 * 0.5 * (size.y + size.z) + size.y * size.z, accuracy: 1e-4)
            XCTAssertLessThanOrEqual(part.vertices.map(\.position.x).max()!, 0.5 + 2e-4)
            for vertex in part.vertices {
                XCTAssertEqual(vertex.uv.x, vertex.position.x * 10, accuracy: 1e-2)
                XCTAssertEqual(vertex.uv.y, vertex.position.y * 10, accuracy: 1e-2)
            }
            XCTAssertTrue(facesOutward(part))
        }
    }

    func testMirrorAndSlopeKeepFacesOutward() throws {
        let kit = try kit()
        let shapes: [ARFenceKitModels.Shape] = [
            .init(mirroredAboutX: 1), .init(mirroredZ: true), .init(mirroredAboutX: 1, mirroredZ: true), .init(slope: 0.4),
            .init(clipX: 0.7, mirroredZ: true, slope: -0.3),
        ]
        for shape in shapes {
            for part in ARFenceKitModels.shapedParts(of: kit.panel, shape: shape) {
                XCTAssertTrue(facesOutward(part), "\(shape)")
            }
        }
        let sloped = ARFenceKitModels.shapedParts(of: kit.panel, shape: .init(slope: 0.1))[0]
        for (vertex, flat) in zip(sloped.vertices, kit.panel.parts[0].vertices) {
            XCTAssertEqual(vertex.position.y, flat.position.y + 0.1 * flat.position.x, accuracy: 1e-5)
        }
    }

    func testModelKeepsOneMaterialPerPartAndSharesMeshes() throws {
        let models = try ARFenceKitModels(kit: kit())
        let whole = try models.makeModel(.panel)
        XCTAssertEqual(whole.model?.materials.count, 2)
        XCTAssertEqual((whole.model?.materials[1] as? PhysicallyBasedMaterial)?.opacityThreshold, 0.5)
        XCTAssertNil((whole.model?.materials[0] as? PhysicallyBasedMaterial)?.opacityThreshold)
        XCTAssertEqual(whole.model?.mesh.contents.models.flatMap { $0.parts.map(\.materialIndex) }.sorted(), [0, 1])
        let bounds = whole.visualBounds(relativeTo: nil)
        XCTAssertEqual(bounds.min.y, 0.05, accuracy: 1e-4)
        XCTAssertEqual(bounds.min.z, 0.05, accuracy: 1e-4)
        XCTAssertTrue(try models.makeModel(.panel).model?.mesh === whole.model?.mesh)
    }

    func testAPartTheCutRemovesTakesItsMaterialWithIt() throws {
        var writer = KitWriter.sample()
        writer.json["panel"] = writer.piece([
            .init(material: 0, min: [1, 0, 0], max: [2, 1, 0.1]), .init(material: 1, min: [0, 0, 0], max: [2, 1, 0.1]),
        ])
        let model = try ARFenceKitModels(kit: kit(writer)).makeModel(.panel, shape: .init(clipX: 0.5)).model
        XCTAssertEqual(model?.materials.count, 1)
        XCTAssertEqual((model?.materials.first as? PhysicallyBasedMaterial)?.opacityThreshold, 0.5)
    }

    func testMaskLevelsKeepTheMeshVisible() throws {
        for mask in ARFenceKit.Mask.allCases {
            let (alpha, size) = try ARFenceKitModels.maskAlpha(mask)
            XCTAssertEqual(size, 256)
            let shares = ARFenceKitModels.maskLevels(alpha: alpha, size: size, cutoff: 0.5).enumerated().map { index, level in
                let samples = ARFenceKitModels.filtered(level.map { Float($0) / 255 }, side: size >> index)
                return Float(samples.count { $0 > 0.5 }) / Float(samples.count)
            }
            print("mask \(mask) lets through", shares)
            XCTAssertTrue((0.05...0.9).contains(shares[0]))
            XCTAssertTrue(shares.allSatisfy { abs($0 - shares[0]) < 0.04 }, "\(shares)")
        }
    }

    // MARK: Layout

    func testStretch() {
        let layout = ARFenceKitLayout(sectionWidth: 2, postWidth: 0.1)
        XCTAssertEqual(layout.stretch(length: 5), .init(
            panels: [.init(start: 0, length: 2), .init(start: 2, length: 2), .init(start: 4, length: 1)],
            linePosts: [2, 4]
        ))
        XCTAssertEqual(layout.stretch(length: 4), .init(panels: [.init(start: 0, length: 2), .init(start: 2, length: 2)], linePosts: [2]))
        // 6 cm over two sections: no room for a post beside the end post, so the last two panels are equal.
        let tight = layout.stretch(length: 4.0625)
        XCTAssertEqual(tight.panels, [.init(start: 0, length: 2), .init(start: 2, length: 1.03125), .init(start: 3.03125, length: 1.03125)])
        XCTAssertEqual(tight.linePosts, [2, 3.03125])
        XCTAssertEqual(layout.stretch(length: 0.5).linePosts, [])
        XCTAssertEqual(layout.stretch(length: 0), .init())
    }

    // Panels that stop at the post's face, as the engine's vinyl ones do, need a post at every joint.
    func testNoOpeningBesideAPostWhateverTheLength() throws {
        var writer = KitWriter.sample()
        writer.json["panel"] = writer.piece([.init(min: [0.05, 0, -0.02], max: [1.95, 1.8, 0.02])])
        let kit = try kit(writer)
        for length: Float in [0.5, 1.99, 2.01, 2.05, 2.099, 2.101, 2.15, 4, 4.06] {
            let session = try FenceSession(kit: kit)
            session.place([0, 0, 0], [length, 0, 0])
            let pieces = session.entities(with: FencePanelTagComponent.self) + session.entities(with: ARFenceKitModels.PlacedPostComponent.self)
            var covered: Float = 0
            for bounds in pieces.map({ $0.visualBounds(relativeTo: nil) }).sorted(by: { $0.min.x < $1.min.x }) {
                XCTAssertLessThan(bounds.min.x - covered, 0.002, "opening at \(covered) of \(length)")
                covered = max(covered, bounds.max.x)
            }
            XCTAssertGreaterThan(covered, length)
            expectNoDoubledPosts(session)
        }
    }

    private func expectNoDoubledPosts(_ session: FenceSession, line: UInt = #line) {
        let posts = session.standingPosts
        for (index, post) in posts.enumerated() {
            for other in posts[(index + 1)...] {
                XCTAssertGreaterThan(simd_distance(post.position, other.position), 0.09, "\(post.role) and \(other.role)", line: line)
            }
        }
    }

    private func role(at position: SIMD3<Float>, in session: FenceSession) -> ARFenceKit.PostRole? {
        session.standingPosts.first { simd_distance($0.position, position) < 0.01 }?.role
    }

    func testPostsOfAnOpenRunWithACorner() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0], [5, 0, 0], [5, 0, 3], [5, 0, 6])
        XCTAssertEqual(role(at: [0, 0, 0], in: session), .end)
        XCTAssertEqual(role(at: [5, 0, 0], in: session), .corner)
        XCTAssertEqual(role(at: [5, 0, 3], in: session), .line)
        XCTAssertEqual(role(at: [5, 0, 6], in: session), .end)
        XCTAssertEqual(session.standingPosts.filter { $0.role == .end }.map(\.mirrored).sorted { !$0 && $1 }, [false, true])
        XCTAssertEqual(session.standingPosts.count, 4 + 2 + 1 + 1)
        expectNoDoubledPosts(session)

        // Each end post's bar points at its fence.
        for post in session.entities(with: ARFenceKitModels.PlacedPostComponent.self) {
            guard post.components[ARFenceKitModels.PlacedPostComponent.self]?.post.role == .end else { continue }
            let center = post.visualBounds(relativeTo: nil).center
            let atStart = post.position(relativeTo: nil).x < 1
            XCTAssertGreaterThan(atStart ? center.x : 6 - center.z, 0.005)
            XCTAssertEqual(post.visualBounds(relativeTo: nil).min.y, 0, accuracy: 1e-4)
        }

        // Undoing the last post makes the one before it the end again.
        session.viewModel.undo()
        XCTAssertEqual(role(at: [5, 0, 3], in: session), .end)
        session.viewModel.undo()
        XCTAssertEqual(role(at: [5, 0, 0], in: session), .end)
    }

    func testClosedRunHasOnlyCorners() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0], [2, 0, 0], [2, 0, 2], [0, 0, 2])
        session.viewModel.closePath()
        XCTAssertEqual(session.standingPosts.map(\.role), Array(repeating: .corner, count: 4))
    }

    func testGatePosts() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0], [6, 0, 0], [6, 0, 6])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        XCTAssertEqual(session.standingPosts.filter { $0.role == .gate }.map(\.position.x).sorted().map { ($0 * 100).rounded() }, [254, 346])
        XCTAssertEqual(role(at: [6, 0, 0], in: session), .corner)
        expectNoDoubledPosts(session)

        try session.addGate(after: 1, placement: .flushStart, gate: 1)
        XCTAssertEqual(role(at: [6.001, 0, 0], in: session), .gate)
        XCTAssertEqual(session.standingPosts.filter { $0.role == .gate }.count, 4)
        expectNoDoubledPosts(session)
        let gates = session.entities(with: FencePanelMetadataComponent.self).compactMap { $0.components[FencePanelMetadataComponent.self] }.filter(\.isGate)
        XCTAssertEqual(gates.map(\.segmentLengthAlongRunXZ).sorted(), [0.9144, 1.8288])
        XCTAssertEqual(session.viewModel.outputData.gates.compactMap(\.doorType).sorted(), ["double", "single"])
    }

    // The bar on the fence side of a post holds the fence, so it needs one there.
    func testPostsWithoutAFenceBesideThemAreBare() throws {
        func widths(_ session: FenceSession, _ role: ARFenceKit.PostRole) -> [Float] {
            session.entities(with: ARFenceKitModels.PlacedPostComponent.self)
                .filter { $0.components[ARFenceKitModels.PlacedPostComponent.self]!.post.role == role }
                .sorted { $0.position(relativeTo: nil).x < $1.position(relativeTo: nil).x }
                .map { ($0.visualBounds(relativeTo: $0).extents.x * 100).rounded() }
        }
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0])
        XCTAssertEqual(widths(session, .end), [10])
        session.place([3, 0, 0])
        XCTAssertEqual(widths(session, .end), [12, 12])
        try session.addGate(after: 0, placement: .flushStart)
        XCTAssertEqual(widths(session, .gate), [10, 12])
        XCTAssertEqual(widths(session, .end), [12])
    }

    func testPiecesKeepTheirPlaceAndSize() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0.2, 0], [5, 0.7, 0])
        let panels = session.entities(with: FencePanelTagComponent.self)
        XCTAssertEqual(panels.count, 3)
        let bounds = panels.map { $0.visualBounds(relativeTo: nil) }
        XCTAssertEqual(bounds.map(\.min.x).min()!, 0, accuracy: 1e-3)
        XCTAssertEqual(bounds.map(\.max.x).max()!, 5, accuracy: 1e-3)
        XCTAssertEqual(bounds.map(\.min.y).min()!, 0.25, accuracy: 1e-3)
        XCTAssertEqual(bounds.map(\.max.y).max()!, 0.7 + 1.8, accuracy: 1e-3)
        XCTAssertTrue(bounds.allSatisfy { abs($0.min.z - 0.05) < 1e-3 && abs($0.max.z - 0.07) < 1e-3 })
    }

    func testDeletingASectionMakesEndPostsAndUndoBringsTheCornersBack() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0], [2, 0, 0], [2, 0, 2], [0, 0, 2])
        session.viewModel.closePath()
        session.viewModel.requestDeleteSegment(.init(startPostId: session.posts[0], endPostId: session.posts[1]))
        session.viewModel.confirmPendingDeleteSegment()
        XCTAssertEqual(role(at: [0, 0, 0], in: session), .end)
        XCTAssertEqual(role(at: [2, 0, 0], in: session), .end)
        XCTAssertEqual(session.entities(with: FencePanelTagComponent.self).count, 3)
        session.viewModel.undo()
        XCTAssertEqual(session.standingPosts.map(\.role), Array(repeating: .corner, count: 4))
        XCTAssertEqual(session.entities(with: FencePanelTagComponent.self).count, 4)
    }

    // The way the buttons do it: aim at a panel, place, slide, confirm.
    func testPlacingAGate() throws {
        let session = try FenceSession(kit: kit())
        let viewModel = session.viewModel
        let window = UIWindow(frame: session.arView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(session.arView)
        window.isHidden = false
        let holder = AnchorEntity()
        let camera = PerspectiveCamera()
        holder.addChild(camera)
        session.arView.scene.addAnchor(holder)
        session.place([0, 0, 0], [6, 0, 0])
        camera.look(at: [3.2, 0.9, 0], from: [3.2, 1, 4], relativeTo: nil)
        viewModel.stage = .setupGate
        // The touch boxes are found only once a frame has been drawn.
        let deadline = Date.now + 10
        while !viewModel.canPlaceGate, .now < deadline {
            RunLoop.main.run(until: .now + 0.1)
            viewModel.updatePanelHighlightFromCenterRay()
        }
        XCTAssertTrue(viewModel.canPlaceGate)
        viewModel.placeGate()
        XCTAssertEqual(viewModel.stage, .adjustGate)
        viewModel.updateAdjustingGateCenter(2)
        viewModel.confirmAction()
        XCTAssertEqual(viewModel.outputData.gates.map(\.width), [0.9144])
        XCTAssertEqual(session.standingPosts.filter { $0.role == .gate }.map { ($0.position.x * 100).rounded() }.sorted(), [154, 246])
        expectNoDoubledPosts(session)
        viewModel.undo()
        XCTAssertEqual(session.standingPosts.map(\.role).filter { $0 == .gate }.count, 0)
        XCTAssertEqual(session.entities(with: FencePanelTagComponent.self).count, 3)
    }

    // simd_quatf(from:to:) has no answer for this one.
    func testRunAlongMinusX() throws {
        let session = try FenceSession(kit: kit())
        session.place([5, 0, 0], [0, 0, 0])
        for panel in session.entities(with: FencePanelTagComponent.self) {
            let bounds = panel.visualBounds(relativeTo: nil)
            XCTAssertEqual(bounds.min.y, 0.05, accuracy: 1e-3)
            XCTAssertEqual(bounds.max.z, -0.05, accuracy: 1e-3)
        }
    }

    // MARK: Session

    func testOutputJSON() throws {
        for (material, code) in [("wood", 1), ("vinyl", 2), ("chainlink", 3), ("composite", 4), ("ornamental", 4)] {
            let session = try FenceSession(kit: kit(.sample(material: material)))
            session.place([0, 0, 0], [5, 0, 1])
            // As it is delivered: regularised first.
            let data = try JSONEncoder().encode(session.viewModel.outputData.rectangularRegularized)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let run = try XCTUnwrap((object["runs"] as? [[String: Any]])?.first)
            XCTAssertEqual(run["fenceStyle"] as? Int, code)
            XCTAssertEqual(run["panelWidth"] as? Double ?? 0, 2, accuracy: 1e-5)
            XCTAssertEqual(run["panelHeight"] as? Double ?? 0, 1.8, accuracy: 1e-5)
            XCTAssertEqual(run["styleId"] as? String, "test-style")
            XCTAssertEqual(run["color"] as? String, "Natural")
            XCTAssertEqual(run["heightFt"] as? Int, 6)
            let again = try XCTUnwrap(ARFenceOutputData.fromJSONString(String(decoding: data, as: UTF8.self)))
            XCTAssertEqual(again.runs.first?.heightFt, 6)
        }
    }

    func testWithoutAUsableKitTheScreenIsNotMade() {
        let missing = URL(fileURLWithPath: "/no/such.kit")
        XCTAssertThrowsError(try ARFenceLauncher.checkKit(at: missing)) { XCTAssertTrue($0 is ARFenceKitError) }
        let controller = ARFenceLauncher.makeViewController(options: .init(kitURL: missing), onCancel: {}, onFinish: { _ in })
        XCTAssertFalse(controller is ARFenceViewController)
    }

    func testAKitSessionChangesNoSavedSetting() throws {
        func settings() -> NSDictionary {
            UserDefaults.standard.dictionaryRepresentation().filter { $0.key.lowercased().contains("fence") } as NSDictionary
        }
        let before = settings()
        let session = try FenceSession(kit: kit())
        XCTAssertFalse(session.viewModel.isFenceSelectionPanelPresented)
        session.place([0, 0, 0], [3, 0, 0], [3, 0, 3])
        XCTAssertTrue(session.viewModel.confirmKitGate(at: 1))
        session.viewModel.markPlaceGateTipPresented()
        session.viewModel.markTakePhotoTipPresented()
        XCTAssertEqual(settings(), before)
        XCTAssertTrue(try FenceSession(kit: kit()).viewModel.isPlaceGateTipPresented)
    }

    func testChangingTheKitGateChangesPlacedGates() throws {
        let session = try FenceSession(kit: kit())
        session.place([0, 0, 0], [3, 0, 0])
        try session.addGate(after: 0, placement: .offsetFromStart(1.5))
        XCTAssertTrue(session.viewModel.confirmKitGate(at: 1))
        let gate = try XCTUnwrap(session.viewModel.outputData.gates.first)
        XCTAssertEqual(gate.width, 1.8288)
        XCTAssertEqual(gate.doorType, "double")

        let short = try FenceSession(kit: kit())
        short.place([0, 0, 0], [1.2, 0, 0])
        try short.addGate(after: 0, placement: .flushStart)
        XCTAssertFalse(short.viewModel.confirmKitGate(at: 1))
        XCTAssertTrue(short.viewModel.isGateWidthRemovalConfirmationPresented)
    }

    func testAKitWithoutGatesOffersNone() throws {
        XCTAssertFalse(try FenceSession(kit: kit(.sample(withGates: false))).viewModel.offersGates)
    }
}
