import ARKit
import RealityKit
import simd
import XCTest
@testable import ArcSiteRealityKit

@MainActor
final class FenceLookTests: XCTestCase {
    private static let suite = "FenceLookTests"
    private var defaults: UserDefaults { UserDefaults(suiteName: Self.suite)! }
    private let maker = KitMaker()

    override func setUp() async throws {
        defaults.removePersistentDomain(forName: Self.suite)
    }

    private func session(tuned: Bool = true, material: String = "wood") throws -> (FenceSession, ARFenceLookTuner) {
        let tuner = ARFenceLookTuner(defaults: defaults)
        let styles = [ARFenceStyle(id: "vinyl", name: "Vinyl", heightsFt: [5], defaultHeightFt: 5, colors: [.init(name: "White", swatch: "#ffffff", pictures: ["a", "b", "c"])])]
        let kitStyles = ARFenceKitStyles(styles: styles, pictures: ARFenceStylePictures { _ in nil }) { [maker] in
            try await maker.make(.init(styleId: $0, color: $1, heightFt: $2))
        }
        let kit = try ARFenceKit(data: KitWriter.sample(material: material).data())
        return (try FenceSession(kit: kit, kitStyles: kitStyles, lookTuner: tuned ? tuner : nil), tuner)
    }

    private func pieces(_ session: FenceSession) -> [ModelEntity] {
        session.entities(with: ARFenceKitModels.PieceComponent.self).compactMap { $0 as? ModelEntity }
    }

    private func lights(_ session: FenceSession) -> [DirectionalLight] {
        session.entities(with: DirectionalLightComponent.self).compactMap { $0 as? DirectionalLight }
    }

    private func grounds(_ session: FenceSession) -> [ModelEntity] {
        session.entities(with: ModelComponent.self).compactMap { $0 as? ModelEntity }.filter { $0.model?.materials.first is OcclusionMaterial }
    }

    private func isDetailed(_ entity: ModelEntity) -> Bool {
        entity.model?.materials.first is CustomMaterial
    }

    private func isHighlighted(_ entity: ModelEntity) -> Bool {
        !isDetailed(entity) && (entity.model?.materials.first as? PhysicallyBasedMaterial)?.specular.scale != 0.8
    }

    // MARK: Defaults

    func testWithNothingChangedTheFenceIsTheSame() throws {
        let grain = ARFenceLookDetail.grain
        let (plain, _) = try session(tuned: false)
        let (tuned, tuner) = try session()
        let untouched = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        for session in [plain, tuned] {
            session.place([0, 0, 0], [5, 0, 0], [5, 0.4, 3])
            try session.addGate(after: 0, placement: .offsetFromStart(2))
            XCTAssertTrue(lights(session).isEmpty)
            XCTAssertTrue(grounds(session).isEmpty)
            let models = session.viewModel.kit
            for piece in pieces(session) {
                let made = piece.components[ARFenceKitModels.PieceComponent.self]!
                XCTAssertEqual(made.build, .init())
                XCTAssertTrue(piece.children.isEmpty)
                XCTAssertTrue(piece.model!.materials.allSatisfy { $0 is PhysicallyBasedMaterial })
                if made.shape.clipX == nil {
                    XCTAssertTrue(piece.model?.mesh === (try models.makeModel(made.id, shape: made.shape)).model?.mesh)
                }
            }
        }
        XCTAssertEqual(plain.anchors.count, tuned.anchors.count)
        XCTAssertEqual(pieces(plain).count, pieces(tuned).count)
        XCTAssertTrue(ARFenceLookDetail.grain === grain)
        XCTAssertEqual(tuned.arView.renderOptions, untouched.renderOptions)
        XCTAssertEqual(tuned.arView.environment.lighting.intensityExponent, untouched.environment.lighting.intensityExponent)
        XCTAssertNil(defaults.dictionary(forKey: ARFenceLookTuner.defaultsKey))

        let configuration = ARWorldTrackingConfiguration()
        configuration.environmentTexturing = .automatic
        configuration.wantsHDREnvironmentTextures = true
        configuration.isLightEstimationEnabled = true
        tuner.adjust(configuration)
        XCTAssertEqual(configuration.environmentTexturing, .automatic)
        XCTAssertTrue(configuration.wantsHDREnvironmentTextures)
        XCTAssertTrue(configuration.isLightEstimationEnabled)
        tuner.set(.environmentTexturing, 0)
        tuner.set(.hdrEnvironment, 0)
        tuner.set(.lightEstimation, 0)
        tuner.adjust(configuration)
        XCTAssertEqual(configuration.environmentTexturing, .none)
        XCTAssertFalse(configuration.wantsHDREnvironmentTextures)
        XCTAssertFalse(configuration.isLightEstimationEnabled)
    }

    func testStoredValuesDoNothingWithoutTuning() throws {
        defaults.set(["sun": 1, "boardEdges": 0.5], forKey: ARFenceLookTuner.defaultsKey)
        let (plain, _) = try session(tuned: false)
        plain.place([0, 0, 0], [5, 0, 0])
        XCTAssertNil(plain.viewModel.lookTuner)
        XCTAssertTrue(lights(plain).isEmpty)
        XCTAssertFalse(pieces(plain).contains(where: isDetailed))

        let (tuned, _) = try session()
        tuned.place([0, 0, 0], [5, 0, 0])
        XCTAssertEqual(lights(tuned).count, 1)
        XCTAssertTrue(pieces(tuned).contains(where: isDetailed))
    }

    func testTuningIsOffUnlessAskedFor() {
        let kitURL = URL(fileURLWithPath: "/any.kit")
        XCTAssertFalse(ARFenceOptions(kitURL: kitURL).isTuningEnabled)
        XCTAssertTrue(ARFenceOptions(kitURL: kitURL, isTuningEnabled: true).isTuningEnabled)
    }

    // MARK: Values

    func testOnlyChangedValuesAreStoredAndBadOnesAreNotRead() throws {
        let (_, tuner) = try session()
        tuner.set(.environmentLight, 1)
        tuner.set(.sun, 1)
        tuner.set(.metal, 0.5)
        tuner.set(.metal, 1)
        XCTAssertEqual(defaults.dictionary(forKey: ARFenceLookTuner.defaultsKey) as? [String: Double], ["environmentLight": 1, "sun": 1])
        tuner.reset(.sun)
        XCTAssertEqual(tuner.look.changed, [.environmentLight: 1])
        tuner.resetAll()
        XCTAssertNil(defaults.dictionary(forKey: ARFenceLookTuner.defaultsKey))

        defaults.set(
            ["environmentLight": 90, "sunHeight": -4, "roughness": "much", "metal": Double.nan, "ambientOcclusion": 1, "specular": 0.5, "sun": true],
            forKey: ARFenceLookTuner.defaultsKey
        )
        XCTAssertEqual(try session().1.look.changed, [.environmentLight: 4, .sunHeight: 5, .sun: 1])
    }

    func testValuesMatchTheContract() throws {
        let controls = ARFenceLook.sections.flatMap(\.controls)
        XCTAssertEqual(controls.map(\.key), ARFenceLook.Key.allCases.map { key in controls.first { $0.key == key }!.key })
        for control in controls {
            var look = ARFenceLook()
            guard case .slider(let range, _, let text) = control.kind else { continue }
            XCTAssertTrue(range.contains(control.initial))
            for value in [range.lowerBound, control.initial, range.upperBound] {
                look[control.key] = value
                XCTAssertEqual(look[control.key], value, "\(control.key)")
                XCTAssertFalse(text(value).isEmpty)
            }
        }
        var look = ARFenceLook()
        look[.environmentLight] = -0.04
        XCTAssertEqual(look[.environmentLight].sign, .plus, "not -0")
        look.resetAll()
        var writer = KitWriter.sample()
        let wood = try ARFenceKit(data: writer.data())
        XCTAssertEqual(look.hint(.sunHeading, kit: wood), "Needs the sun")
        XCTAssertNil(look.hint(.woodGrain, kit: wood))
        XCTAssertNil(look.hint(.metal, kit: wood), "its mesh is metal")
        writer.json["material"] = "vinyl"
        writer.json["materials"] = (writer.json["materials"] as! [[String: Any]]).map { $0.merging(["metallic": 0]) { $1 } }
        let vinyl = try ARFenceKit(data: writer.data())
        XCTAssertNotNil(look.hint(.woodGrain, kit: vinyl))
        XCTAssertNotNil(look.hint(.metal, kit: vinyl))
        XCTAssertNil(look.hint(.boardEdges, kit: vinyl))
        writer.json["material"] = "chainlink"
        XCTAssertNil(look.hint(.boardEdges, kit: try ARFenceKit(data: writer.data())), "its slats are boards")
        writer.json["materials"] = (writer.json["materials"] as! [[String: Any]]).map { $0.merging(["metallic": 0.9]) { $1 } }
        let chainLink = try ARFenceKit(data: writer.data())
        XCTAssertNotNil(look.hint(.boardEdges, kit: chainLink))
        XCTAssertNotNil(look.hint(.boardEdgeWidth, kit: chainLink))
    }

    func testTheCopiedValues() throws {
        let kit = try ARFenceKit(data: KitWriter.sample().data())
        var look = ARFenceLook()
        func read() throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(look.json(device: "iPhone18,4", kit: kit).utf8)) as? [String: Any])
        }
        XCTAssertEqual(try read()["changed"] as? NSDictionary, [:])
        look[.environmentLight] = 1
        look[.sun] = 1
        look[.boardEdges] = 0.4000001
        XCTAssertEqual(try read() as NSDictionary, [
            "platform": "ios", "device": "iPhone18,4", "style": "test-style", "color": "Natural",
            "changed": ["environmentLight": 1, "sun": true, "boardEdges": 0.4] as [String: Any],
        ])
        let text = look.json(device: "", kit: kit)
        XCTAssertTrue(text.contains("\"sun\" : true"))
        XCTAssertTrue(text.contains("\"boardEdges\" : 0.4\n") || text.contains("\"boardEdges\" : 0.4,"))
    }

    func testRenderOptionsChangeOnlyTheBitAskedFor() throws {
        let (session, tuner) = try session()
        let before = session.arView.renderOptions
        for (key, option) in [(ARFenceLook.Key.hdrRendering, ARView.RenderOptions.disableHDR), (.cameraGrain, .disableCameraGrain), (.motionBlur, .disableMotionBlur)] {
            XCTAssertEqual(tuner.look.isOn(key), !before.contains(option))
            tuner.set(key, tuner.look.isOn(key) ? 0 : 1)
            XCTAssertEqual(session.arView.renderOptions, before.symmetricDifference(option))
            tuner.reset(key)
            XCTAssertEqual(session.arView.renderOptions, before)
        }
    }

    // MARK: On the fence

    func testChangesHoldThroughEverythingDoneToTheFence() async throws {
        let (session, tuner) = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0])
        tuner.set(.specular, 0.8)
        tuner.set(.boardEdges, 0.5)
        tuner.set(.sun, 1)
        func expectLook(line: UInt = #line) {
            let pieces = pieces(session)
            XCTAssertFalse(pieces.isEmpty, line: line)
            for piece in pieces {
                let made = piece.components[ARFenceKitModels.PieceComponent.self]!
                XCTAssertTrue(made.build.hasDetail || made.build.parts == .onlyWires, line: line)
                for material in piece.model!.materials {
                    let specular = (material as? CustomMaterial)?.specular.scale ?? (material as? PhysicallyBasedMaterial)?.specular.scale
                    XCTAssertEqual(specular, 0.8, line: line)
                }
            }
            XCTAssertEqual(lights(session).count, 1, line: line)
            XCTAssertEqual(grounds(session).count, 1, line: line)
        }
        expectLook()
        session.place([6, 0.5, 5])
        try session.addGate(after: 0, placement: .offsetFromStart(3), hingeFlipped: true)
        expectLook()

        // A new value while a section is picked: it stays highlighted and gets the new look once let go.
        let key = ARFenceCore.SegmentKey(startPostId: session.posts[1], endPostId: session.posts[2])
        viewModel.requestSegmentMenu(key)
        let highlighted = pieces(session).filter(isHighlighted).count
        XCTAssertGreaterThan(highlighted, 0)
        tuner.set(.boardEdgeWidth, 20)
        XCTAssertEqual(pieces(session).filter(isHighlighted).count, highlighted)
        viewModel.toggleSegmentFacing()
        viewModel.isSegmentMenuPresented = false
        try await Task.sleep(nanoseconds: 300_000_000)
        expectLook()

        viewModel.undo()
        expectLook()
        viewModel.isFenceSelectionPanelPresented = true
        var selection = try XCTUnwrap(viewModel.styleSelection)
        selection.pick(style: selection.styles[0])
        viewModel.confirmKitSettings(selection, gateIndex: nil)
        for _ in 0..<200 where maker.requests.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        try maker.answer(0)
        for _ in 0..<500 where viewModel.isMakingKit { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(viewModel.kit.kit.styleId, "vinyl")
        expectLook()

        tuner.resetAll()
        XCTAssertFalse(pieces(session).contains(where: isDetailed))
        XCTAssertTrue(pieces(session).allSatisfy { $0.children.isEmpty && $0.components[ARFenceKitModels.PieceComponent.self]!.build == .init() })
        XCTAssertTrue(lights(session).isEmpty)
        XCTAssertTrue(grounds(session).isEmpty)
        viewModel.tearDownScene()
    }

    func testTheGrainReachesTheFenceOnceItIsMade() async throws {
        let (session, tuner) = try session()
        session.place([0, 0, 0], [5, 0, 0])
        tuner.set(.woodGrain, 0.5)
        let material = { self.pieces(session).first?.model?.materials.first as? CustomMaterial }
        for _ in 0..<500 where material()?.custom.texture == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertNotNil(material()?.custom.texture)
        XCTAssertEqual(material()?.custom.value.z, 0.5)
    }

    func testAKitThatGotItsLookBeforeTheGrainWasMadeGetsItAfterwards() async throws {
        let (_, tuner) = try session()
        tuner.set(.woodGrain, 0.5)
        var calls = 0
        let other = NSObject()
        ARFenceLookDetail.makeGrain(for: tuner) { calls += 1 }
        ARFenceLookDetail.makeGrain(for: other) { calls += 1 }
        let kit = try ARFenceKitModels(kit: ARFenceKit(data: KitWriter.sample().data()))
        tuner.applyIfChanged(to: kit)
        for _ in 0..<500 where calls < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(calls, 2, "everyone who asked is told")
        tuner.applyIfChanged(to: kit)
        XCTAssertNotNil((kit.materials[0] as? CustomMaterial)?.custom.texture)
    }

    func testTheGroundMakesWayForTheFirstPostOfANewRun() throws {
        let (session, tuner) = try session()
        session.place([0, 0, 0], [4, 0, 0])
        tuner.set(.sun, 1)
        session.viewModel.startNewRun()
        let reticle = AnchorEntity()
        reticle.position = [2, -0.5, 1]
        let before = try XCTUnwrap(grounds(session).first?.model?.mesh.bounds.min.y)
        XCTAssertGreaterThan(before, -0.1)
        session.viewModel.updateSetupPostPreview(to: reticle)
        XCTAssertLessThan(try XCTUnwrap(grounds(session).first?.model?.mesh.bounds.min.y), -0.5)
    }

    func testTheSunAndItsShadows() throws {
        let (session, tuner) = try session()
        session.place([0, 0, 0], [4, 0, 0])
        tuner.set(.sun, 1)
        let sun = try XCTUnwrap(lights(session).first)
        for (fence, ground) in [(1.0, 1.0), (1, 0), (0, 1), (0, 0)] {
            tuner.set(.fenceShadow, fence)
            tuner.set(.groundShadow, ground)
            XCTAssertEqual(sun.light.isRealWorldProxy, ground == 1)
            // Not `shadow`, which is never nil when read.
            XCTAssertEqual(sun.components.has(DirectionalLightComponent.Shadow.self), fence + ground > 0)
            XCTAssertEqual(grounds(session).count, Int(ground))
            // The one that lights the fence throws a shadow on it only when asked to.
            let strongest = try XCTUnwrap(lights(session).max { $0.light.intensity < $1.light.intensity })
            XCTAssertEqual(strongest.components.has(DirectionalLightComponent.Shadow.self), fence == 1)
            XCTAssertGreaterThan(strongest.light.intensity, 2000)
        }
        XCTAssertEqual(ARFenceLookTuner.directionToSun(heading: 90, height: 0).x, 1, accuracy: 1e-5)
        XCTAssertEqual(ARFenceLookTuner.directionToSun(heading: 0, height: 0).z, -1, accuracy: 1e-5)
        session.viewModel.tearDownScene()
        XCTAssertTrue(lights(session).isEmpty)
    }

    func testTheGroundLiesJustUnderTheFence() throws {
        var document = ARFenceCore.Document()
        func add(_ positions: [SIMD3<Float>]) {
            let ids = positions.map { _ in UUID() }
            for (id, position) in zip(ids, positions) {
                document.posts[id] = .init(id: id, position: position)
            }
            document.runs.append(ids)
        }
        XCTAssertNil(ARFenceLookGround(document: document, margin: 2))
        add([[0, 0, 0], [3, 1.2, 0], [6, 0.2, 0.5]])
        add([[1, -1, 4], [4, -1, 4]])
        let target = SIMD3<Float>(-1, -0.6, -1)
        let ground = try XCTUnwrap(ARFenceLookGround(document: document, target: target, margin: 2))
        var points = document.posts.values.map(\.position) + [target]
        for key in document.segmentRunIndexes.keys {
            let (start, end) = (document.posts[key.startPostId]!.position, document.posts[key.endPostId]!.position)
            points += (0...40).map { start + (end - start) * Float($0) / 40 }
        }
        for point in points {
            let gap = point.y - ground.height(at: [point.x, point.z])
            XCTAssertGreaterThan(gap, 0, "\(point)")
            XCTAssertLessThan(gap, 0.35, "\(point)")
        }
        let bounds = try ground.makeMesh().bounds
        XCTAssertLessThanOrEqual(bounds.min.x, -2.9)
        XCTAssertGreaterThanOrEqual(bounds.max.z, 5.9)
    }

    // MARK: Face coordinates

    // As ARFenceLookDetail.metal reads them.
    private func place(_ uv: SIMD2<Float>) -> (size: SIMD2<Float>, place: SIMD2<Float>, isFlat: Bool) {
        let cell = uv.rounded(.down)
        let seed = (cell.x / 1024).rounded(.down)
        let size = SIMD2(cell.x - 1024 * seed, cell.y) * ARFenceLookDetail.unit
        return (size, (uv - cell - 0.25) * 2 * size, seed < 8)
    }

    func testEveryFaceHasItsOwnCoordinates() throws {
        let panel = try ARFenceKit(data: KitWriter.sample().data()).panel
        let part = ARFenceLookDetail.withFaceCoordinates(panel.parts[0])  // 2 x 0.95 x 0.02 m
        XCTAssertEqual(part.indices, panel.parts[0].indices)
        XCTAssertEqual(part.vertices.map(\.position), panel.parts[0].vertices.map(\.position))
        for face in 0..<6 {
            let corners = (0..<4).map { place(part.vertices[face * 4 + $0].uv) }
            let sides: [SIMD2<Float>] = [[0.02, 0.95], [0.02, 2], [0.95, 2]]
            XCTAssertTrue(corners.allSatisfy(\.isFlat))
            XCTAssertLessThan(simd_distance(corners[0].size, sides[face / 2]), 0.003)
            // The four corners are the face's four corners.
            XCTAssertEqual(Set(corners.map { SIMD2(($0.place.x / $0.size.x).rounded(), ($0.place.y / $0.size.y).rounded()) }).count, 4)
        }
    }

    func testCoordinatesHoldWhenCutMirroredAndSloped() throws {
        let kit = try ARFenceKit(data: KitWriter.sample().data())
        let models = try ARFenceKitModels(kit: kit)
        let panel = models.piece(.panel, build: .init(hasDetail: true))
        XCTAssertEqual(panel.parts[1].vertices.map(\.uv), kit.panel.parts[1].vertices.map(\.uv), "a mask keeps its own")
        let shapes: [ARFenceKitModels.Shape] = [
            .init(clipX: 0.7), .init(mirroredAboutX: 1), .init(slope: 0.4), .init(clipX: 0.7, mirroredAboutX: 1, mirroredZ: true, slope: -0.3),
        ]
        for shape in shapes {
            let part = ARFenceKitModels.shapedParts(of: panel, shape: shape)[0]
            for vertex in part.vertices where abs(vertex.normal.z) > 0.9 {
                // Back to where it was on the whole board.
                let x = shape.mirroredAboutX.map { 2 * $0 - vertex.position.x } ?? vertex.position.x
                let y = vertex.position.y - vertex.position.x * shape.slope
                let (size, place, _) = place(vertex.uv)
                XCTAssertEqual(min(place.x, size.x - place.x), min(y - 0.05, 1 - y), accuracy: 0.002, "\(shape)")
                XCTAssertEqual(min(place.y, size.y - place.y), min(x, 2 - x), accuracy: 0.002, "\(shape)")
            }
        }
    }

    func testTheGrainIsMiddleGreyAndTiles() {
        let size = 512
        let pixels = ARFenceLookDetail.grainPixels(width: size, height: size).map { Double($0) / 255 }
        XCTAssertEqual(pixels.reduce(0, +) / Double(pixels.count), 0.5, accuracy: 0.02)
        // Over the seam it changes no more than between any other two columns or rows.
        func step(_ a: (Int) -> Double, _ b: (Int) -> Double) -> Double {
            (0..<size).reduce(0) { $0 + abs(a($1) - b($1)) } / Double(size)
        }
        XCTAssertLessThan(step({ pixels[$0 * size] }, { pixels[$0 * size + size - 1] }), 0.15)
        XCTAssertLessThan(step({ pixels[$0] }, { pixels[(size - 1) * size + $0] }), 0.05)
    }
}
