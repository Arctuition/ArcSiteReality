import RealityKit
import simd
import XCTest
@testable import ArcSiteRealityKit

/// Answers makeKit when the test says so.
@MainActor
final class KitMaker {
    private(set) var requests = [ARFenceStyleChoice]()
    private var waiting = [Int: CheckedContinuation<URL, Error>]()

    func make(_ choice: ARFenceStyleChoice) async throws -> URL {
        requests.append(choice)
        let index = requests.count - 1
        return try await withCheckedThrowingContinuation { waiting[index] = $0 }
    }

    func answer(_ index: Int, with result: Result<URL, Error>) {
        waiting.removeValue(forKey: index)?.resume(with: result)
    }

    /// Answers with the kit asked for, written to a file.
    func answer(_ index: Int, sectionWidth: Float = 2.5, withGates: Bool = true, gateWidthsFt: (single: Double, double: Double) = (3, 6)) throws {
        let kit = KitWriter.sample(
            material: "vinyl", withGates: withGates, choice: requests[index], sectionWidth: sectionWidth, gateWidthsFt: gateWidthsFt
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).kit")
        try kit.data().write(to: url)
        answer(index, with: .success(url))
    }
}

@MainActor
final class FenceRestyleTests: XCTestCase {
    private struct Refusal: LocalizedError {
        let errorDescription: String?
    }

    private let maker = KitMaker()
    private let styles = [
        ARFenceStyle(id: "test-style", name: "Test", heightsFt: [4, 6], defaultHeightFt: 6, colors: ["Natural", "Gray"].map(color)),
        ARFenceStyle(id: "vinyl", name: "Vinyl", heightsFt: [3, 4, 5], defaultHeightFt: 5, colors: ["White", "Gray"].map(color)),
        ARFenceStyle(id: "chain", name: "Chain Link", heightsFt: [4, 6], defaultHeightFt: 4, colors: ["Black", "Natural"].map(color)),
    ]

    private static func color(_ name: String) -> ARFenceStyle.Color {
        .init(name: name, swatch: "#808080", pictures: ["\(name)-low", "\(name)-mid", "\(name)-high"])
    }

    private func session() throws -> FenceSession {
        let kitStyles = ARFenceKitStyles(styles: styles, pictures: ARFenceStylePictures { _ in nil }) { [maker] in
            try await maker.make(.init(styleId: $0, color: $1, heightFt: $2))
        }
        return try FenceSession(kit: ARFenceKit(data: KitWriter.sample().data()), kitStyles: kitStyles)
    }

    /// Opens the panel, picks and confirms, and waits for the question to reach the maker.
    private func confirm(_ session: FenceSession, style: Int = 1, gateIndex: Int? = nil) async throws {
        let asked = maker.requests.count
        session.viewModel.isFenceSelectionPanelPresented = true
        var selection = try XCTUnwrap(session.viewModel.styleSelection)
        selection.pick(style: styles[style])
        session.viewModel.confirmKitSettings(selection, gateIndex: gateIndex)
        try await wait { self.maker.requests.count > asked }
    }

    private func wait(line: UInt = #line, until done: () -> Bool) async throws {
        for _ in 0..<500 where !done() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(done(), "never happened", line: line)
    }

    /// Long enough for an answer that must be ignored to have been read.
    private func settle() async throws {
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    private func expectOneKit(_ session: FenceSession, line: UInt = #line) throws {
        let kit = session.viewModel.kit
        let widths = session.entities(with: FencePanelMetadataComponent.self)
            .compactMap { $0.components[FencePanelMetadataComponent.self] }
            .filter { !$0.isGate }
            .map(\.baseSegmentLengthXZ)
        XCTAssertFalse(widths.isEmpty, line: line)
        XCTAssertEqual(Set(widths), [kit.kit.sectionWidth], line: line)
        let gates = session.entities(with: FencePanelMetadataComponent.self)
            .compactMap { $0.components[FencePanelMetadataComponent.self] }
            .filter(\.isGate)
            .map(\.segmentLengthAlongRunXZ)
        XCTAssertEqual(gates.count, session.viewModel.outputData.gates.count, line: line)
        XCTAssertTrue(Set(gates).isSubset(of: kit.kit.gates.map(\.width)), line: line)
        // One standing post for each placed one, and in the role the runs give it.
        let document = ARFenceCore.fold(session.viewModel.operations)
        for (id, post) in kit.layout.placedPosts(in: document) {
            let position = try XCTUnwrap(document.posts[id]?.position)
            let standing = session.standingPosts.filter { simd_distance($0.position, position) < 0.01 }
            XCTAssertEqual(standing.map(\.role), [post.role], line: line)
        }
    }

    // MARK: Selection

    func testAPickedColorAndHeightComeBackWithAStyleThatHasThem() {
        var selection = ARFenceStyleSelection(styles: styles, choice: .init(styleId: "test-style", color: "Natural", heightFt: 6))
        selection.pick(style: styles[1])
        XCTAssertEqual(selection.choice, .init(styleId: "vinyl", color: "White", heightFt: 5))
        selection.pick(style: styles[2])
        XCTAssertEqual(selection.choice, .init(styleId: "chain", color: "Natural", heightFt: 6))
        selection.pick(heightFt: 4)
        selection.pick(style: styles[1])
        XCTAssertEqual(selection.choice, .init(styleId: "vinyl", color: "White", heightFt: 4))
        selection.pick(color: "Gray")
        selection.pick(heightFt: 3)
        selection.pick(style: styles[2])
        XCTAssertEqual(selection.choice, .init(styleId: "chain", color: "Black", heightFt: 4))
        selection.pick(style: styles[0])
        XCTAssertEqual(selection.choice, .init(styleId: "test-style", color: "Gray", heightFt: 6))
    }

    func testCardsShowThePickedColorAndHeightOrTheStylesOwn() {
        var selection = ARFenceStyleSelection(styles: styles, choice: .init(styleId: "test-style", color: "Natural", heightFt: 4))
        XCTAssertEqual(styles.map(selection.picture), ["Natural-low", "White-mid", "Natural-low"])
        selection.pick(color: "Gray")
        selection.pick(heightFt: 6)
        XCTAssertEqual(styles.map(selection.picture), ["Gray-mid", "Gray-high", "Black-mid"])
    }

    func testAStyleWithNothingToOfferIsLeftOut() throws {
        let empty = ARFenceStyle(id: "empty", name: "Empty", heightsFt: [], defaultHeightFt: 4, colors: [])
        let choice = ARFenceStyleChoice(styleId: "unknown", color: "Natural", heightFt: 6)
        XCTAssertEqual(ARFenceStyleSelection(styles: [empty] + styles, choice: choice).styles.count, 3)
        XCTAssertNil(ARFenceStyleSelection(styles: styles, choice: choice).style)

        let none = ARFenceKitStyles(styles: [empty], pictures: ARFenceStylePictures { _ in nil }) { _, _, _ in throw CancellationError() }
        XCTAssertNil(try FenceSession(kit: ARFenceKit(data: KitWriter.sample().data()), kitStyles: none).viewModel.styleSelection)
        XCTAssertNil(try FenceSession(kit: ARFenceKit(data: KitWriter.sample().data())).viewModel.styleSelection)
    }

    // MARK: Restyle

    func testARestyleKeepsEverythingButTheLook() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0], [6, 0.5, 5])
        try session.addGate(after: 0, placement: .offsetFromStart(3), hingeFlipped: true)
        viewModel.requestSegmentMenu(.init(startPostId: session.posts[1], endPostId: session.posts[2]))
        viewModel.toggleSegmentFacing()
        viewModel.operations.append(.takePhoto(
            id: UUID(), photoId: UUID(), cameraTransform: matrix_identity_float4x4, cameraIntrinsics: matrix_identity_float3x3
        ))
        let operations = viewModel.operations
        let cameraBefore = session.arView.cameraTransform

        try await confirm(session)
        XCTAssertTrue(viewModel.isMakingKit)
        XCTAssertEqual(maker.requests, [.init(styleId: "vinyl", color: "White", heightFt: 5)])
        // The old fence stands until the new kit is there, and a second Confirm asks for nothing.
        XCTAssertEqual(viewModel.kit.kit.styleId, "test-style")
        try expectOneKit(session)
        viewModel.confirmKitSettings(try XCTUnwrap(viewModel.styleSelection), gateIndex: nil)

        try maker.answer(0)
        try await wait { !viewModel.isMakingKit }
        XCTAssertEqual(maker.requests.count, 1)
        XCTAssertEqual(viewModel.kit.kit.styleId, "vinyl")
        XCTAssertEqual(viewModel.styleSelection?.choice.styleId, "vinyl")
        XCTAssertFalse(viewModel.isFenceSelectionPanelPresented)
        XCTAssertEqual(viewModel.operations, operations)
        XCTAssertEqual(session.arView.cameraTransform, cameraBefore)
        try expectOneKit(session)
        let gate = try XCTUnwrap(viewModel.outputData.gates.first)
        XCTAssertEqual(gate.width, 0.9144, accuracy: 1e-5)
        XCTAssertEqual(gate.hingeFlipped, true)
        // The flipped section's boards are behind the posts.
        let flipped = session.entities(with: FencePanelTagComponent.self).filter { $0.position(relativeTo: nil).z > 0.01 }
        XCTAssertFalse(flipped.isEmpty)
        XCTAssertTrue(flipped.allSatisfy { $0.children.compactMap { $0 as? ModelEntity }.allSatisfy { $0.model!.mesh.bounds.max.z < 0 } })

        // Undo goes on from before the restyle, in the new style.
        viewModel.undo()
        viewModel.undo()
        XCTAssertNil(ARFenceCore.fold(viewModel.operations).segmentOverrides.first)
        try expectOneKit(session)
    }

    func testTheOutputIsTheNewKits() async throws {
        let session = try session()
        session.place([0, 0, 0], [5, 0, 1])
        try await confirm(session)
        try maker.answer(0)
        try await wait { !session.viewModel.isMakingKit }
        let data = try JSONEncoder().encode(session.viewModel.outputData.rectangularRegularized)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let run = try XCTUnwrap((object["runs"] as? [[String: Any]])?.first)
        XCTAssertEqual(run["fenceStyle"] as? Int, 2)
        XCTAssertEqual(run["panelWidth"] as? Double ?? 0, 2.5, accuracy: 1e-5)
        XCTAssertEqual(run["styleId"] as? String, "vinyl")
        XCTAssertEqual(run["color"] as? String, "White")
        XCTAssertEqual(run["heightFt"] as? Int, 5)
    }

    func testAGateTakesTheNearestWidthTheKitOffers() async throws {
        let session = try session()
        session.place([0, 0, 0], [6, 0, 0], [12, 0, 0])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        try session.addGate(after: 1, placement: .flushEnd, gate: 1)
        try await confirm(session)
        try maker.answer(0, gateWidthsFt: (4, 5))
        try await wait { !session.viewModel.isMakingKit }
        XCTAssertEqual(session.viewModel.outputData.gates.map { ($0.width / 0.3048).rounded() }, [4, 5])
        XCTAssertEqual(session.viewModel.outputData.gates.compactMap(\.doorType), ["single", "double"])
        try expectOneKit(session)

        // A gate picked with the style is every gate's.
        try await confirm(session, style: 2, gateIndex: 1)
        try maker.answer(1)
        try await wait { !session.viewModel.isMakingKit }
        XCTAssertEqual(session.viewModel.outputData.gates.map { ($0.width / 0.3048).rounded() }, [6, 6])
        XCTAssertEqual(session.viewModel.selectedKitGateIndex, 1)
    }

    func testAGateWidthSetInAnUndoStepFollowsToo() async throws {
        let session = try session()
        session.place([0, 0, 0], [6, 0, 0])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        session.viewModel.requestSegmentMenu(.init(startPostId: session.posts[0], endPostId: session.posts[1]))
        session.viewModel.setKitGate(session.viewModel.kit.kit.gates[1])
        let count = session.viewModel.operations.count
        try await confirm(session)
        try maker.answer(0, gateWidthsFt: (4, 5))
        try await wait { !session.viewModel.isMakingKit }
        XCTAssertEqual(session.viewModel.operations.count, count)
        XCTAssertEqual(session.viewModel.outputData.gates.map { ($0.width / 0.3048).rounded() }, [5])
        session.viewModel.undo()
        XCTAssertEqual(session.viewModel.outputData.gates.map { ($0.width / 0.3048).rounded() }, [4])
    }

    func testAGateThatNoLongerFitsGoesAfterAWarning() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [1, 0, 0], [6, 0, 0])
        try session.addGate(after: 0, placement: .flushStart)
        try session.addGate(after: 1, placement: .offsetFromStart(2.5))
        for proceeds in [false, true] {
            try await confirm(session)
            try maker.answer(maker.requests.count - 1, gateWidthsFt: (4, 6))
            try await wait { viewModel.isGateWidthRemovalConfirmationPresented }
            XCTAssertEqual(viewModel.kit.kit.styleId, "test-style")
            XCTAssertEqual(viewModel.outputData.gates.count, 2)
            if proceeds {
                viewModel.confirmPendingFenceSettingsChangeRemovingIncompatibleGates()
            } else {
                viewModel.cancelPendingFenceSettingsChange()
                XCTAssertEqual(viewModel.kit.kit.styleId, "test-style")
                XCTAssertEqual(viewModel.outputData.gates.count, 2)
            }
        }
        XCTAssertEqual(viewModel.kit.kit.styleId, "vinyl")
        XCTAssertEqual(viewModel.outputData.gates.map { ($0.width / 0.3048).rounded() }, [4])
        XCTAssertFalse(viewModel.isFenceSelectionPanelPresented)
        try expectOneKit(session)
    }

    func testAKitWithoutGatesTakesThemAwayAfterAWarning() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0], [12, 0, 0])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        try session.addGate(after: 1, placement: .offsetFromStart(3))
        viewModel.requestDeleteSegment(.init(startPostId: session.posts[1], endPostId: session.posts[2]))
        viewModel.confirmPendingDeleteSegment()
        try await confirm(session)
        try maker.answer(0, withGates: false)
        try await wait { viewModel.isGateWidthRemovalConfirmationPresented }
        XCTAssertTrue(viewModel.pendingRestyleHasNoGates)
        viewModel.confirmPendingFenceSettingsChangeRemovingIncompatibleGates()
        XCTAssertFalse(viewModel.offersGates)
        XCTAssertEqual(viewModel.outputData.gates.count, 0)
        // Nor does the deleted section's gate come back.
        viewModel.undo()
        XCTAssertEqual(ARFenceCore.fold(viewModel.operations).runs.first?.count, 3)
        XCTAssertEqual(viewModel.outputData.gates.count, 0)
        try expectOneKit(session)

        // Back to a kit with gates: they are offered again.
        try await confirm(session, style: 0)
        try maker.answer(1)
        try await wait { !viewModel.isMakingKit }
        XCTAssertTrue(viewModel.offersGates)
    }

    func testAFailureLeavesTheFenceAsItIs() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0])
        let before = session.anchors.map(ObjectIdentifier.init)
        let answers: [Result<URL, Error>] = [
            .failure(Refusal(errorDescription: "The fence model could not be made.")),
            .failure(Refusal(errorDescription: nil)),
            .success(URL(fileURLWithPath: "/no/such.kit")),
        ]
        for (index, answer) in answers.enumerated() {
            try await confirm(session)
            maker.answer(index, with: answer)
            try await wait { !viewModel.isMakingKit }
            XCTAssertEqual(viewModel.kit.kit.styleId, "test-style")
            XCTAssertEqual(viewModel.styleSelection?.choice.styleId, "test-style")
            XCTAssertTrue(viewModel.isFenceSelectionPanelPresented)
        }
        XCTAssertEqual(session.toasts, [
            "The fence model could not be made.", "The fence style could not be changed.", "The fence style could not be changed.",
        ])
        XCTAssertEqual(session.anchors.map(ObjectIdentifier.init), before)
        // And it can be tried again.
        try await confirm(session)
        try maker.answer(3)
        try await wait { !viewModel.isMakingKit }
        XCTAssertEqual(viewModel.kit.kit.styleId, "vinyl")
    }

    // MARK: While a kit is being made

    func testAnAnswerAfterThePanelOrTheScreenClosedIsIgnored() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0])
        for close in [{ viewModel.isFenceSelectionPanelPresented = false }, viewModel.cancelAction, viewModel.finishConfirmed, viewModel.tearDownScene] {
            try await confirm(session)
            close()
            XCTAssertFalse(viewModel.isMakingKit)
            try maker.answer(maker.requests.count - 1)
            try await settle()
            XCTAssertEqual(viewModel.kit.kit.styleId, "test-style")
        }
        XCTAssertEqual(maker.requests.count, 4)
        XCTAssertEqual(session.toasts, [])
        XCTAssertEqual(session.anchors.count, 0)
    }

    func testATapOnThePanelAsItSlidesAwayIsIgnored() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0])
        try await confirm(session)
        try maker.answer(0, withGates: false)
        try await wait { !viewModel.isMakingKit }
        XCTAssertFalse(viewModel.isFenceSelectionPanelPresented)
        // The gate picked before is not in the new kit.
        viewModel.confirmKitSettings(try XCTUnwrap(viewModel.styleSelection), gateIndex: 1)
        var other = try XCTUnwrap(viewModel.styleSelection)
        other.pick(style: styles[2])
        viewModel.confirmKitSettings(other, gateIndex: 1)
        XCTAssertFalse(viewModel.isMakingKit)
        try await settle()
        XCTAssertEqual(maker.requests.count, 1)
        XCTAssertEqual(viewModel.kit.kit.styleId, "vinyl")
    }

    func testTheScreenIsReleasedWhileAnAnswerIsOut() async throws {
        weak var viewModel: ARFenceViewModel?
        do {
            let session = try session()
            session.place([0, 0, 0], [6, 0, 0])
            try await confirm(session)
            viewModel = session.viewModel
        }
        try await wait { viewModel == nil }
        try maker.answer(0)
        try await settle()
    }

    func testOfTwoQuickRestylesTheLastWins() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0])
        try await confirm(session, style: 1)
        viewModel.isFenceSelectionPanelPresented = false
        try await confirm(session, style: 2)
        // The first answers last.
        try maker.answer(1, sectionWidth: 3)
        try await wait { !viewModel.isMakingKit }
        try maker.answer(0)
        try await settle()
        XCTAssertEqual(viewModel.kit.kit.styleId, "chain")
        XCTAssertEqual(viewModel.styleSelection?.choice.styleId, "chain")
        try expectOneKit(session)
    }

    func testARestyleInTheMiddleOfSomethingElse() async throws {
        let session = try session()
        let viewModel = session.viewModel
        session.place([0, 0, 0], [6, 0, 0], [6, 0, 6])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        let key = ARFenceCore.SegmentKey(startPostId: session.posts[1], endPostId: session.posts[2])
        let position = try XCTUnwrap(ARFenceCore.fold(viewModel.operations).posts[session.posts[2]]?.position)
        let interruptions: [() -> Void] = [
            {
                viewModel.beginPostDrag(session.posts[2])
                viewModel.updatePostDrag(to: [8, 0, 8])
            },
            { viewModel.requestSegmentMenu(key) },
            { viewModel.requestDeleteSegment(key) },
            { viewModel.finishAction() },
            { viewModel.stage = .adjustGate },
        ]
        for (index, interrupt) in interruptions.enumerated() {
            let operations = viewModel.operations
            try await confirm(session, style: 1 + index % 2)
            interrupt()
            try maker.answer(index, sectionWidth: 2.2 + Float(index) / 10)
            try await wait { !viewModel.isMakingKit }
            XCTAssertEqual(viewModel.kit.kit.sectionWidth, 2.2 + Float(index) / 10)
            XCTAssertEqual(viewModel.operations, operations)
            XCTAssertNil(viewModel.draggingPostId)
            XCTAssertFalse(viewModel.isSegmentMenuPresented)
            XCTAssertFalse(viewModel.isDeleteSegmentConfirmationPresented)
            XCTAssertEqual(viewModel.stage, .setupPost)
            XCTAssertTrue(session.standingPosts.contains { simd_distance($0.position, position) < 1e-4 })
            try expectOneKit(session)
        }
        XCTAssertTrue(viewModel.isFinishConfirmationAlertPresented)
        viewModel.endPostDrag()
        try expectOneKit(session)
    }

    // MARK: Memory

    func testTwentyRestylesLeaveNothingBehind() async throws {
        let session = try session()
        session.place([0, 0, 0], [7, 0, 0], [7, 0.6, 7])
        try session.addGate(after: 0, placement: .offsetFromStart(3))
        final class Weak {
            weak var object: AnyObject?
            init(_ object: AnyObject) { self.object = object }
        }
        var kits = [Weak]()
        var meshes = [Weak]()
        for index in 0..<20 {
            kits.append(Weak(session.viewModel.kit))
            meshes += session.entities(with: ModelComponent.self).compactMap { $0.components[ModelComponent.self]?.mesh }.map(Weak.init)
            // The highlight keeps the old materials to put them back.
            session.viewModel.requestSegmentMenu(.init(startPostId: session.posts[1], endPostId: session.posts[2]))
            try await confirm(session, style: 1 + index % 2)
            try maker.answer(index, sectionWidth: 2 + Float(index) / 20)
            try await wait { !session.viewModel.isMakingKit }
        }
        try await wait { kits.allSatisfy { $0.object == nil } }
        try await wait { meshes.allSatisfy { $0.object == nil } }
        XCTAssertGreaterThan(meshes.count, 200)
    }
}
