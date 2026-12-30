//
//  ARFenceViewModel.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/5/8.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import ARKit
import RealityKit
import SwiftUI

class ARFenceViewModel: ObservableObject, DeviceCompatibility {
    enum Stage {
        case setupPost
        case setupGate
        case adjustGate
    }
    
    // View-facing photo item; the image itself lives in the photo store.
    struct TakePhoto: Identifiable, Equatable {
        let id: UUID
        let photoId: UUID
        let image: UIImage
        let cameraTransform: simd_float4x4

        static func == (lhs: TakePhoto, rhs: TakePhoto) -> Bool { lhs.id == rhs.id }
    }
    
    let isLocationPhotoEnabled: Bool
    let onCancel: () -> Void
    let onFinish: (ARFenceOutputData) -> Void
    let onPlacePost: () -> Void
    let onConstructDistanceString: (Double) -> String
    let onSharePhotos: ([Any], CGRect?) -> Void
    let onShowToast: (String) -> Void
    weak var arView: ARView?
    // Screen frames of the SwiftUI controls, so the post-drag long press stays out of their way.
    var controlFrames = [CGRect]()
    
    @Published var stage: Stage = .setupPost {
        didSet {
            if stage != .setupPost {
                setCanPlacePost(false)
            }
            if stage != .setupGate {
                clearPanelHighlight()
            }
            if stage != .adjustGate {
                clearGateAdjustmentDistanceTexts()
            }
            refreshGatePlacementAvailability()
            debugRecorder.record("stage", ["from": "\(oldValue)", "to": "\(stage)"])
        }
    }
    @Published var operations = [ARFenceCore.Operation]() {
        didSet {
            debugRecorder.recordOperations(from: oldValue, to: operations)
            refreshKitPosts()
            lookTuner?.fenceChanged()
        }
    }
    // One style, colour and height, chosen before the screen opened and changed by restyle.
    @Published private(set) var kit: ARFenceKitModels
    let kitStyles: ARFenceKitStyles?
    // nil when the kit cannot be changed.
    private(set) var styleSelection: ARFenceStyleSelection?
    @Published private(set) var isMakingKit = false
    private var restyleTask: Task<Void, Never>?
    @Published private(set) var selectedKitGateIndex = 0
    var hasDiscardableScans: Bool {
        operations.contains { operation in
            switch operation {
            case .placePost, .placeGate, .closePath, .takePhoto:
                return true
            default:
                return false
            }
        }
    }
    @Published var isFenceSelectionPanelPresented = false {
        didSet {
            if !isFenceSelectionPanelPresented { cancelRestyle() }
            if isFenceSelectionPanelPresented { isLookPanelPresented = false }
        }
    }
    // nil unless the look is being tuned.
    let lookTuner: ARFenceLookTuner?
    @Published var isLookPanelPresented = false
    @Published private(set) var canPlacePost = false
    @Published private(set) var canPlaceGate = false
    private let gateAdjustmentPreviewBoxAlpha: CGFloat = 0.75
    @Published private(set) var gateAdjustmentSliderValue: Float = 0
    @Published private(set) var gateAdjustmentRange: ClosedRange<Float> = 0...1
    // Off while the gate fills or overhangs its run: there is no placement to choose there.
    @Published private(set) var isGateAdjustmentSliderEnabled = true
    @Published private(set) var gateAdjustmentLeftDistanceText = ""
    @Published private(set) var gateAdjustmentRightDistanceText = ""
    @Published var setupPostDistanceText: String?
    @Published var isFinishAlertPresented = false
    @Published var isFinishConfirmationAlertPresented = false
    @Published var isGateWidthRemovalConfirmationPresented = false
    @Published var isAddAPostTipPresented = ARFenceViewModel.isTipPresented(Constants.ARFence.isAddAPostTipPresentedKey)
    @Published var isAddAnotherPostTipPresented = ARFenceViewModel.isTipPresented(Constants.ARFence.isAddAnotherPostTipPresentedKey)
    @Published var isPlaceGateTipPresented = ARFenceViewModel.isTipPresented(Constants.ARFence.isPlaceGateTipPresentedKey)
    @Published var isTakePhotoTipPresented = ARFenceViewModel.isTipPresented(Constants.ARFence.isTakePhotoTipPresentedKey)
    @Published private(set) var shouldPresentTakePhotoTipAfterGateAdjustment = false
    private static var tipsPresented = Set<String>()
    @Published var isSceneReconstructionEnabled = false
    @Published var isPhotoPreviewPanelPresented = false
    private let photoLibrarySaveService = ARCommonPhotoLibraryService()
    
    init(
        isLocationPhotoEnabled: Bool,
        onCancel: @escaping () -> Void,
        onFinish: @escaping (ARFenceOutputData) -> Void,
        onPlacePost: @escaping () -> Void,
        onConstructDistanceString: @escaping (Double) -> String,
        onSharePhotos: @escaping ([Any], CGRect?) -> Void,
        onShowToast: @escaping (String) -> Void,
        arView: ARView,
        kit: ARFenceKitModels,
        kitStyles: ARFenceKitStyles? = nil,
        lookTuner: ARFenceLookTuner? = nil,
    ) {
        self._kit = Published(initialValue: kit)
        self.kitStyles = kitStyles
        self.lookTuner = lookTuner
        if let kitStyles {
            let selection = ARFenceStyleSelection(styles: kitStyles.styles, choice: ARFenceStyleChoice(kit: kit.kit))
            self.styleSelection = selection.styles.isEmpty ? nil : selection
        }
        self.isLocationPhotoEnabled = isLocationPhotoEnabled
        self.onCancel = onCancel
        self.onFinish = onFinish
        self.onPlacePost = onPlacePost
        self.onConstructDistanceString = onConstructDistanceString
        self.onSharePhotos = onSharePhotos
        self.onShowToast = onShowToast
        self.arView = arView
        startLookTuning()
    }

    // The screen writes nothing to UserDefaults, so its tips are remembered until the app quits.
    func rememberTip(_ key: String) {
        Self.tipsPresented.insert(key)
    }

    private static func isTipPresented(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key) || tipsPresented.contains(key)
    }

    func cancelAction() {
        cancelRestyle()
        debugRecorder.record("cancel")
        ARCommon.sendMixpanelEvent(ARAppEventARFenceCloseDiscard)
        onCancel()
    }

    private func sendConfirmFenceTypeEvent() {
        ARCommon.sendMixpanelEvent(
            ARAppEventARFenceConfirmFenceType,
            parameters: ["fence type": fenceMaterial.appEventValue],
        )
    }

    private func sendFinishEvent() {
        let data = outputData
        let parameters: [String: Any] = [
            "post count": outputPostCount(in: data),
            "gate count": data.gates.count,
            "fence type": fenceMaterial.appEventValue,
        ]
        ARCommon.sendMixpanelEvent(ARAppEventARFenceFinish, parameters: parameters)
    }

    private func outputPostCount(in data: ARFenceOutputData) -> Int {
        data.runs.reduce(0) { $0 + outputPostCount(in: $1) }
    }

    private func outputPostCount(in run: ARFenceRunData) -> Int {
        let positions = run.cornerPostPositions
        guard positions.count >= 2 else { return positions.count }
        let first = positions[0].scnVector3Value
        let last = positions[positions.count - 1].scnVector3Value
        let delta = SIMD3<Float>(
            first.x - last.x,
            first.y - last.y,
            first.z - last.z,
        )
        return positions.count - (simd_length_squared(delta) <= ARCommon.arFenceLengthSquaredEpsilon ? 1 : 0)
    }

    private func markAddAPostTipPresented() {
        isAddAPostTipPresented = true
        rememberTip(Constants.ARFence.isAddAPostTipPresentedKey)
    }

    private func markAddAnotherPostTipPresented() {
        isAddAnotherPostTipPresented = true
        rememberTip(Constants.ARFence.isAddAnotherPostTipPresentedKey)
    }

    func markPlaceGateTipPresented() {
        isPlaceGateTipPresented = true
        rememberTip(Constants.ARFence.isPlaceGateTipPresentedKey)
    }

    func markTakePhotoTipPresented() {
        isTakePhotoTipPresented = true
        shouldPresentTakePhotoTipAfterGateAdjustment = false
        rememberTip(Constants.ARFence.isTakePhotoTipPresentedKey)
    }

    private func setCanPlacePost(_ canPlacePost: Bool) {
        guard self.canPlacePost != canPlacePost else { return }
        self.canPlacePost = canPlacePost
    }
    
    func runSession(resetTracking: Bool) {
        guard let arView else { return }
        updateSceneUnderstandingOptions()
        let configuration = makeWorldTrackingConfiguration()
        if resetTracking {
            arView.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        } else {
            arView.session.run(configuration)
        }
    }

    func toggleSceneReconstruction() {
        guard ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) else { return }
        isSceneReconstructionEnabled.toggle()
        runSession(resetTracking: false)
    }

    private func makeWorldTrackingConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal]
        configuration.environmentTexturing = [
            DeviceMemoryTier.veryLow,
        ].contains(ARCommon.memoryTier) ? .none : .automatic
        if isSceneReconstructionEnabled,
           ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            configuration.sceneReconstruction = .mesh
        }
        lookTuner?.adjust(configuration)
        return configuration
    }

    private func updateSceneUnderstandingOptions() {
        guard let arView else { return }
        if isSceneReconstructionEnabled,
           ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            arView.environment.sceneUnderstanding.options.insert(.occlusion)
        } else {
            arView.environment.sceneUnderstanding.options.remove(.occlusion)
        }
    }
    
    /// Makes every gate this one of the kit's.
    @discardableResult
    func confirmKitGate(at index: Int) -> Bool {
        apply(makeFenceSettingsChangePlan(kitGateIndex: index))
    }

    private func apply(_ plan: FenceSettingsChangePlan) -> Bool {
        guard plan.gatesToRemove.isEmpty else {
            pendingFenceSettingsChangePlan = plan
            isGateWidthRemovalConfirmationPresented = true
            return false
        }

        pendingFenceSettingsChangePlan = nil
        isGateWidthRemovalConfirmationPresented = false
        commitFenceSettingsChange(plan, removingIncompatibleGates: false)
        sendConfirmFenceTypeEvent()
        return true
    }
    
    func cancelPendingFenceSettingsChange() {
        pendingRestyle = nil
        pendingFenceSettingsChangePlan = nil
        isGateWidthRemovalConfirmationPresented = false
    }

    func confirmPendingFenceSettingsChangeRemovingIncompatibleGates() {
        if let pending = pendingRestyle {
            isGateWidthRemovalConfirmationPresented = false
            commit(makeRestylePlan(pending))
            return
        }
        guard let plan = pendingFenceSettingsChangePlan else {
            isGateWidthRemovalConfirmationPresented = false
            return
        }
        pendingFenceSettingsChangePlan = nil
        isGateWidthRemovalConfirmationPresented = false
        commitFenceSettingsChange(plan, removingIncompatibleGates: true)
        sendConfirmFenceTypeEvent()
        isFenceSelectionPanelPresented = false
    }

    private func makeFenceSettingsChangePlan(kitGateIndex: Int) -> FenceSettingsChangePlan {
        let newGateWidth = kit.kit.gates[kitGateIndex].width
        var gateUpdates = [GateSettingsUpdate]()
        var gatesToRemove = [ARFenceCore.Gate]()

        for gate in ARFenceCore.fold(operations).gates {
            guard let context = gateRunContext(for: gate.spec) else { continue }
            guard context.runLengthXZ >= newGateWidth - gateFitTolerance else {
                gatesToRemove.append(gate)
                continue
            }
            gateUpdates.append(GateSettingsUpdate(gateId: gate.id, oldGateWidth: gate.spec.gateWidth))
        }

        let gateDataChanged = gateUpdates.contains { abs($0.oldGateWidth - newGateWidth) > ARCommon.arFenceEpsilon }
        return FenceSettingsChangePlan(
            gateWidth: newGateWidth,
            kitGateIndex: kitGateIndex,
            gateUpdates: gateUpdates,
            gatesToRemove: gatesToRemove,
            shouldRebuild: kitGateIndex != selectedKitGateIndex || gateDataChanged || !gatesToRemove.isEmpty
        )
    }

    private func commitFenceSettingsChange(
        _ plan: FenceSettingsChangePlan,
        removingIncompatibleGates: Bool,
    ) {
        let oldDocument = ARFenceCore.fold(operations)

        selectedKitGateIndex = plan.kitGateIndex

        if removingIncompatibleGates {
            removeGateOperations(plan.gatesToRemove)
        }

        for update in plan.gateUpdates {
            updateGateSpec(update.gateId) {
                $0.gateWidth = plan.gateWidth
                $0.leaf = selectedKitGate?.leaf ?? $0.leaf
            }
            clearGateWidthPatches(for: update.gateId)
        }

        if plan.shouldRebuild {
            let document = ARFenceCore.fold(operations)
            let dirtyKeys = ARFenceCore.diff(from: oldDocument, to: document).dirtySegmentKeys
            if !dirtyKeys.isEmpty {
                rebuild(document: document, dirtyKeys: dirtyKeys, rebuildPosts: false)
            }
        }
        debugRecorder.record("settings", [
            "bundle": kit.kit.styleId,
            "gateWidth": "\(plan.gateWidth)",
            "removingIncompatibleGates": removingIncompatibleGates,
            "rebuild": plan.shouldRebuild,
        ])
    }

    // MARK: - Restyle (kit)

    private struct Restyle {
        let kit: ARFenceKitModels
        let selection: ARFenceStyleSelection
        // nil: every gate keeps its width.
        let gate: ARFenceKit.Gate?
    }

    private struct RestylePlan {
        let restyle: Restyle
        let gateIndex: Int
        let operations: [ARFenceCore.Operation]
        let removesGates: Bool
    }

    private var pendingRestyle: Restyle?
    var pendingRestyleHasNoGates: Bool {
        pendingRestyle?.kit.kit.gates.isEmpty ?? false
    }

    /// Makes the whole fence the selected style, colour and height, on the same posts. The fence stays as it is until the
    /// new kit is there, and for good when it cannot be had. `gateIndex` is the gate picked for every gate, if any.
    func confirmKitSettings(_ selection: ARFenceStyleSelection, gateIndex: Int?) {
        // The panel can still be tapped while it slides away.
        guard isFenceSelectionPanelPresented, !isMakingKit, let kitStyles else { return }
        let choice = selection.choice
        guard choice != ARFenceStyleChoice(kit: kit.kit) else {
            if gateIndex.map(confirmKitGate) ?? true {
                styleSelection = selection
                isFenceSelectionPanelPresented = false
            }
            return
        }
        let gate = gateIndex.map { kit.kit.gates[$0] }
        isMakingKit = true
        debugRecorder.record("restyle.request", ["style": choice.styleId, "color": choice.color, "heightFt": choice.heightFt])
        restyleTask = Task { @MainActor [weak self] in
            var failureMessage: String?
            var newKit: ARFenceKitModels?
            do {
                let url: URL
                do {
                    url = try await kitStyles.makeKit(choice.styleId, choice.color, choice.heightFt)
                } catch {
                    failureMessage = (error as? LocalizedError)?.errorDescription
                    throw error
                }
                let read = try await Task.detached(priority: .userInitiated) {
                    let kit = try ARFenceKit(contentsOf: url)
                    try ARFenceKitModels.prepareMasks(of: kit)
                    return kit
                }.value
                await Self.waitUntilNotInBackground()
                guard !Task.isCancelled else { return }
                newKit = try ARFenceKitModels(kit: read)
                newKit.map { self?.lookTuner?.applyIfChanged(to: $0) }
                try newKit?.makeWholePieces()
            } catch {
                guard !Task.isCancelled else { return }
                self?.debugRecorder.record("restyle.fail", ["error": "\(error)"])
            }
            guard let self, !Task.isCancelled else { return }
            isMakingKit = false
            guard let newKit else {
                onShowToast(failureMessage ?? "The fence style could not be changed.".localized)
                return
            }
            let restyle = Restyle(kit: newKit, selection: selection, gate: gate)
            let plan = makeRestylePlan(restyle)
            if plan.removesGates {
                pendingRestyle = restyle
                isGateWidthRemovalConfirmationPresented = true
            } else {
                commit(plan)
            }
        }
    }

    // An answer that comes after this is ignored.
    private func cancelRestyle() {
        restyleTask?.cancel()
        restyleTask = nil
        if isMakingKit {
            isMakingKit = false
        }
    }

    // The GPU may not be used there.
    @MainActor
    private static func waitUntilNotInBackground() async {
        while UIApplication.shared.applicationState == .background, !Task.isCancelled {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) { break }
        }
    }

    // The same operations, undo history included, with every gate one of the new kit's.
    private func makeRestylePlan(_ restyle: Restyle) -> RestylePlan {
        let newKit = restyle.kit.kit
        let current = restyle.gate ?? selectedKitGate
        let gateIndex = current.flatMap { newKit.gateIndex(leaf: $0.leaf, width: $0.width) } ?? 0
        func newGate(leaf: ARFenceCore.GateLeaf, width: Float) -> ARFenceKit.Gate? {
            (restyle.gate == nil ? newKit.gateIndex(leaf: leaf, width: width) : gateIndex).map { newKit.gates[$0] }
        }

        let oldDocument = ARFenceCore.fold(operations)
        var newOperations = newKit.gates.isEmpty ? operations.filter { $0.gateId == nil } : operations.compactMap { operation in
            switch operation {
            case .placeGate(let id, var spec):
                guard let gate = newGate(leaf: spec.leaf, width: spec.gateWidth) else { return nil }
                (spec.gateWidth, spec.leaf) = (gate.width, gate.leaf)
                return .placeGate(id: id, spec: spec)
            case .setGateConfig(let id, let gateId, var patch):
                guard let width = patch.gateWidth else { return operation }
                // A width picked for every gate wins over the ones set one by one, as in the gate setting.
                let gate = restyle.gate == nil ? newGate(leaf: patch.leaf ?? .single, width: width) : nil
                (patch.gateWidth, patch.leaf) = (gate?.width, gate?.leaf)
                return patch == ARFenceCore.GatePatch() ? nil : .setGateConfig(id: id, gateId: gateId, patch: patch)
            default:
                return operation
            }
        }
        let tooWide = Set(ARFenceCore.fold(newOperations).gates.filter { gate in
            guard let context = gateRunContext(for: gate.spec, in: oldDocument) else { return true }
            return context.runLengthXZ < gate.spec.gateWidth - restyle.kit.layout.postWidth
        }.map(\.id))
        newOperations.removeAll { $0.gateId.map(tooWide.contains) ?? false }
        return RestylePlan(
            restyle: restyle,
            gateIndex: gateIndex,
            operations: newOperations,
            removesGates: ARFenceCore.fold(newOperations).gates.count < oldDocument.gates.count,
        )
    }

    // In one turn of the main thread, so nothing is ever drawn from two kits.
    private func commit(_ plan: RestylePlan) {
        pendingRestyle = nil
        // Whatever is under way was drawn from the old kit.
        if stage == .adjustGate {
            confirmAction()
        }
        cancelPendingPostMove()
        isSegmentMenuPresented = false
        cancelPendingDeleteSegment()
        clearSegmentHighlight()

        lookTuner?.applyIfChanged(to: plan.restyle.kit)
        kit = plan.restyle.kit
        styleSelection = plan.restyle.selection
        selectedKitGateIndex = plan.gateIndex
        if operations != plan.operations {
            operations = plan.operations
        }
        rebuildFenceGeometry()
        if stage == .setupGate, !offersGates {
            stage = .setupPost
        }
        sendConfirmFenceTypeEvent()
        debugRecorder.record("restyle", ["bundle": plan.restyle.kit.kit.styleId, "removesGates": plan.removesGates])
        isFenceSelectionPanelPresented = false
    }

    private func removeGateOperations(_ gates: [ARFenceCore.Gate]) {
        guard !gates.isEmpty else { return }
        let gateIds = Set(gates.map(\.id))
        for gate in gates {
            if adjustingGateId == gate.id {
                adjustingGateId = nil
                gateAdjustmentPreview = nil
            }
            removeSegmentAnchor(for: gate.spec.segmentKey)
        }
        operations.removeAll { operation in
            switch operation {
            case .placeGate(let id, _), .setGateConfig(_, let id, _):
                return gateIds.contains(id)
            default:
                return false
            }
        }
    }

    // Settings write the width into the placeGate op in place, so a later width patch would silently win over it.
    private func clearGateWidthPatches(for gateId: UUID) {
        operations = operations.compactMap { operation in
            guard case .setGateConfig(let id, let patchedGateId, var patch) = operation, patchedGateId == gateId, patch.gateWidth != nil else { return operation }
            patch.gateWidth = nil
            patch.leaf = nil
            return patch == ARFenceCore.GatePatch() ? nil : .setGateConfig(id: id, gateId: gateId, patch: patch)
        }
    }
    
    private weak var highlightedPanelRoot: Entity?
    private var highlightedPanelMaterialSnapshots = [(model: ModelEntity, materials: [RealityKit.Material])]()
    private var adjustingGateId: UUID?
    private var gateAdjustmentPreview: GateAdjustmentPreview?

    private let debugRecorder = ARFenceDebugRecorder()

    // Platform-side stores: scene anchors per post, images per photo. The operation log itself is pure data (ARFenceCore).
    private var postAnchors = [UUID: AnchorEntity]()
    private var photoImages = [UUID: UIImage]()
    private var savingPhotoIds = Set<UUID>()

    private func gateSpec(withId id: UUID) -> ARFenceCore.GateSpec? {
        ARFenceCore.fold(operations).gate(withId: id)?.spec
    }

    private func updateGateSpec(_ id: UUID, _ mutate: (inout ARFenceCore.GateSpec) -> Void) {
        guard let index = operations.firstIndex(where: {
            if case .placeGate(let gateId, _) = $0 { return gateId == id }
            return false
        }), case .placeGate(let gateId, var spec) = operations[index] else { return }
        let original = spec
        mutate(&spec)
        guard spec != original else { return }
        operations[index] = .placeGate(id: gateId, spec: spec)
    }

    // Sole owner of every segment anchor; ops never hold anchors for segments.
    private var segmentAnchors = [ARFenceCore.SegmentKey: AnchorEntity]()

    var hasFencePanels: Bool {
        !segmentAnchors.isEmpty
    }

    private func installSegmentAnchor(_ anchor: AnchorEntity, for key: ARFenceCore.SegmentKey) {
        if let previous = segmentAnchors[key], previous !== anchor {
            previous.removeFromParent()
        }
        segmentAnchors[key] = anchor
    }

    private func removeSegmentAnchor(for key: ARFenceCore.SegmentKey) {
        segmentAnchors.removeValue(forKey: key)?.removeFromParent()
    }

    private func removeSegmentAnchors(where shouldRemove: (ARFenceCore.SegmentKey) -> Bool) {
        for key in segmentAnchors.keys.filter(shouldRemove) {
            segmentAnchors.removeValue(forKey: key)?.removeFromParent()
        }
    }

    private func removeAllSegmentAnchors() {
        for anchor in segmentAnchors.values {
            anchor.removeFromParent()
        }
        segmentAnchors.removeAll()
    }

    // Releases every RealityKit reference while the ARView and its world are still alive.
    func tearDownScene() {
        cancelRestyle()
        pendingRestyle = nil
        debugRecorder.record("teardown", ["postAnchors": postAnchors.count, "segmentAnchors": segmentAnchors.count])
        clearPanelHighlight()
        gateAdjustmentPreview = nil
        adjustingGateId = nil
        cancelPendingDeleteSegment()
        isSegmentMenuPresented = false
        finishPostDragCleanup()
        postDragPreviewAnchor?.removeFromParent()
        postDragPreviewAnchor = nil
        for previewBox in postDragPreviewBoxes {
            previewBox.root.removeFromParent()
        }
        postDragPreviewBoxes = []
        removeAllSegmentAnchors()
        for anchor in postAnchors.values {
            anchor.removeFromParent()
        }
        postAnchors.removeAll()
        setupPostPreviewLineAnchor?.removeFromParent()
        setupPostPreviewLineAnchor = nil
        setupPostPreviewLineEntity = nil
        lookTuner?.tearDown()
    }

    // MARK: - Look tuning (docs/look-tuning.md)

    private func startLookTuning() {
        guard let arView, let lookTuner else { return }
        lookTuner.start(
            in: arView,
            document: { [weak self] in ARFenceCore.fold(self?.operations ?? []) },
            fenceHeight: { [weak self] in self?.userPanelHeight ?? 0 },
            onSessionChange: { [weak self] in self?.runSession(resetTracking: false) },
            onKitChange: { [weak self] in self?.refreshKitLook() },
        )
        lookTuner.applyIfChanged(to: kit)
    }

    // Gives what stands the look of now, and the highlight colour back to what had it.
    private func refreshKitLook() {
        guard let arView, let lookTuner else { return }
        kit.apply(lookTuner.look)
        let selectedKey = highlightedSegmentKey
        clearPanelHighlight()
        clearSegmentHighlight()
        func refresh(_ entity: Entity) {
            if let model = entity as? ModelEntity {
                kit.refresh(model)
            }
            entity.children.forEach(refresh)
            if entity.components[TooShortGateComponent.self] != nil {
                applyHighlightMaterials(root: entity)
            }
        }
        arView.scene.anchors.forEach { ($0 as? Entity).map(refresh) }
        if let selectedKey {
            highlightSegment(selectedKey)
        }
    }

    private struct TooShortGateComponent: Component { }

    private var setupPostPreviewLineAnchor: AnchorEntity?
    private var setupPostPreviewLineEntity: ModelEntity?

    private var userPanelWidth: Float {
        kit.kit.sectionWidth
    }
    
    private var userPanelHeight: Float {
        kit.kit.height
    }

    private var fenceMaterial: ARFenceMaterial {
        ARFenceMaterial(kitMaterial: kit.kit.material)
    }

    private var selectedKitGate: ARFenceKit.Gate? {
        let gates = kit.kit.gates
        return gates.indices.contains(selectedKitGateIndex) ? gates[selectedKitGateIndex] : nil
    }

    // A kit may come without gates.
    var offersGates: Bool {
        !kit.kit.gates.isEmpty
    }

    var offersPhotos: Bool {
        isLocationPhotoEnabled || ArcSiteRealityHost.showsPlanUpgradePrompt
    }
    
    private var sceneBuilder: ARFenceSceneBuilder {
        ARFenceSceneBuilder(kit: kit)
    }

    private func sceneBuilder(for key: ARFenceCore.SegmentKey, in document: ARFenceCore.Document) -> ARFenceSceneBuilder {
        ARFenceSceneBuilder(kit: kit, facingFlipped: document.segmentOverrides[key]?.facingFlipped ?? false)
    }

    private var minimumPostSpacing: Float {
        kit.layout.postWidth * 2
    }
    
    var photoOperations: [TakePhoto] {
        operations.compactMap { operation in
            guard case .takePhoto(let id, let photoId, let cameraTransform, _) = operation,
                  let image = photoImages[photoId] else { return nil }
            return TakePhoto(id: id, photoId: photoId, image: image, cameraTransform: cameraTransform)
        }
    }

    // Mirrors fold: movePost applies at its log position, so consumers see current positions, not placement-time ones.
    var currentPathPostOperations: [ARFenceCore.Post] {
        var posts = [ARFenceCore.Post]()
        for operation in operations {
            switch operation {
            case .placePost(let id, let position):
                posts.append(ARFenceCore.Post(id: id, position: position))
            case .movePost(_, let postId, let to):
                if let index = posts.firstIndex(where: { $0.id == postId }) {
                    posts[index].position = to
                }
            case .deleteSegment(_, let key):
                for index in 1..<max(posts.count, 1) where posts[index - 1].id == key.startPostId && posts[index].id == key.endPostId {
                    posts = index + 1 < posts.count ? Array(posts[index...]) : []
                    break
                }
            case .closePath, .startNewRun:
                posts.removeAll()
            default:
                break
            }
        }
        return posts
    }

    private var firstPlacePostOfCurrentPath: ARFenceCore.Post? {
        currentPathPostOperations.first
    }

    private var lastPlacePostOfCurrentPath: ARFenceCore.Post? {
        currentPathPostOperations.last
    }
    
    private struct GatePlacementContext {
        let run: GateRunContext
        let metadata: FencePanelMetadataComponent
        let initialCenterAlongRunXZ: Float
        let existingPlacement: ARFenceCore.GatePlacement?
    }

    private struct GateRunContext {
        let startPostId: UUID
        let endPostId: UUID
        let startPosition: SIMD3<Float>
        let endPosition: SIMD3<Float>
        let direction3D: SIMD3<Float>
        let runLength3D: Float
        let runLengthXZ: Float

        var segmentKey: ARFenceCore.SegmentKey {
            ARFenceCore.SegmentKey(startPostId: startPostId, endPostId: endPostId)
        }
    }
    
    private struct GateGeometry {
        let runLengthXZ: Float
        let centerAlongRunXZ: Float
        let fit: ARFenceCore.GateFit
        let gateStartAlongRunXZ: Float
        let gateEndAlongRunXZ: Float
        let gateStartPosition: SIMD3<Float>
        let gateEndPosition: SIMD3<Float>

        // Side runs and side posts only when the gate fits with room to spare; a filled or overhanging gate spans post to post.
        var hasLeftRun: Bool {
            fit == .fits && gateStartAlongRunXZ > ARCommon.arFenceEpsilon
        }

        var hasRightRun: Bool {
            fit == .fits && gateEndAlongRunXZ < runLengthXZ - ARCommon.arFenceEpsilon
        }
    }
    
    private struct GateAdjustmentPreviewBox {
        let root: Entity
        let box: ModelEntity
    }
    
    private struct GateAdjustmentPreview {
        let anchor: AnchorEntity
        let gateRoot: Entity
        let leftBox: GateAdjustmentPreviewBox?
        let rightBox: GateAdjustmentPreviewBox?
    }

    private struct GateSettingsUpdate {
        let gateId: UUID
        let oldGateWidth: Float
    }

    private struct FenceSettingsChangePlan {
        let gateWidth: Float
        let kitGateIndex: Int
        let gateUpdates: [GateSettingsUpdate]
        let gatesToRemove: [ARFenceCore.Gate]
        let shouldRebuild: Bool
    }

    private var pendingFenceSettingsChangePlan: FenceSettingsChangePlan?

    private var isGateAdjustmentSliderReversed: Bool {
        guard let arView,
              let adjustingGateId,
              let spec = gateSpec(withId: adjustingGateId),
              let context = gateRunContext(for: spec) else {
            return false
        }
        let cameraTransform = arView.cameraTransform.matrix
        let cameraRight = SIMD3<Float>(
            cameraTransform.columns.0.x,
            cameraTransform.columns.0.y,
            cameraTransform.columns.0.z,
        )
        let runDirection = normalize(context.endPosition - context.startPosition)
        return simd_dot(runDirection, cameraRight) < 0
    }
    
    func placePost(at reticleAnchor: AnchorEntity) {
        guard let arView, draggingPostId == nil else { return }
        let currentPostCount = currentPathPostOperations.count
        let postPosition = reticleAnchor.transform.translation
        guard isValidPostPlacement(at: postPosition) else {
            setCanPlacePost(false)
            clearSetupPostPreview()
            return
        }

        switch currentPostCount {
        case 0:
            markAddAPostTipPresented()
        case 1:
            markAddAnotherPostTipPresented()
        default:
            break
        }
        clearSetupPostPreview()

        guard let modelEntity = sceneBuilder.makePostEntity() else { return }
        let anchorEntity = AnchorEntity()
        anchorEntity.transform = {
            var t = Transform()
            t.translation = postPosition
            t.rotation = .init(angle: 0, axis: .init(0, 1, 0))
            return t
        }()
        anchorEntity.addChild(modelEntity)
        arView.scene.addAnchor(anchorEntity)
        
        let postId = UUID()
        if let previous = lastPlacePostOfCurrentPath,
           let previousAnchor = postAnchors[previous.id] {
            let runBuildResult = sceneBuilder.setupFenceRun(
                from: previousAnchor,
                to: anchorEntity,
                startPostId: previous.id,
                endPostId: postId,
            )
            arView.scene.addAnchor(runBuildResult.anchor)
            installSegmentAnchor(
                runBuildResult.anchor,
                for: ARFenceCore.SegmentKey(startPostId: previous.id, endPostId: postId)
            )
        }
        postAnchors[postId] = anchorEntity
        operations.append(.placePost(id: postId, position: postPosition))
        ARCommon.sendMixpanelEvent(ARAppEventARFenceAddPost)
        refreshGatePlacementAvailability()
    }

    func updateSetupPostPreview(to reticleAnchor: AnchorEntity?) {
        guard draggingPostId == nil else { return }
        updatePostPlacementAvailability(to: reticleAnchor)
        if let reticleAnchor, reticleAnchor.isEnabled {
            lookTuner?.makeRoom(at: reticleAnchor.transform.translation)
        }

        guard stage == .setupPost,
              let arView,
              let reticleAnchor, reticleAnchor.isEnabled,
              let previous = lastPlacePostOfCurrentPath else {
            clearSetupPostPreview()
            return
        }

        let startPosition = previous.position
        // Read the just-written transform: AnchorEntity world readbacks can lag a frame behind the anchoring system.
        let endPosition = reticleAnchor.transform.translation
        let distance = simd_distance(startPosition, endPosition)
        guard isValidPostPlacement(at: endPosition) else {
            clearSetupPostPreview()
            return
        }

        let previewLine = setupPostPreviewLine(in: arView)
        updateSetupPostPreviewLine(previewLine, from: startPosition, to: endPosition)
        setupPostPreviewLineAnchor?.isEnabled = true

        setSetupPostDistanceText(onConstructDistanceString(Double(distance)))
    }

    private func updatePostPlacementAvailability(to reticleAnchor: AnchorEntity?) {
        guard stage == .setupPost,
              let reticleAnchor,
              reticleAnchor.isEnabled else {
            setCanPlacePost(false)
            return
        }

        setCanPlacePost(isValidPostPlacement(at: reticleAnchor.transform.translation))
    }

    private func isValidPostPlacement(at position: SIMD3<Float>) -> Bool {
        // Document positions, not raw placePost ops: moved posts must be checked at their current location.
        let placedPositions = ARFenceCore.fold(operations).posts.values.map(\.position)
        guard !placedPositions.isEmpty else { return true }
        return placedPositions.allSatisfy {
            isValidPostSpacing(
                from: $0,
                to: position,
                minimumPostSpacing: minimumPostSpacing,
            )
        }
    }

    private func isValidPostMove(of postId: UUID, to position: SIMD3<Float>, in document: ARFenceCore.Document) -> Bool {
        document.posts.values.allSatisfy {
            $0.id == postId || isValidPostSpacing(from: $0.position, to: position, minimumPostSpacing: minimumPostSpacing)
        }
    }

    private func isValidPostSpacing(
        from start: SIMD3<Float>,
        to end: SIMD3<Float>,
        minimumPostSpacing: Float,
    ) -> Bool {
        let deltaXZ = SIMD2<Float>(end.x - start.x, end.z - start.z)
        return simd_length(deltaXZ) >= minimumPostSpacing
    }

    private func clearSetupPostPreview() {
        clearSetupPostPreviewLine()
        setSetupPostDistanceText(nil)
    }

    private func setSetupPostDistanceText(_ text: String?) {
        guard setupPostDistanceText != text else { return }
        setupPostDistanceText = text
    }

    private func clearSetupPostPreviewLine() {
        setupPostPreviewLineAnchor?.isEnabled = false
    }

    private func setupPostPreviewLine(in arView: ARView) -> ModelEntity {
        if let setupPostPreviewLineEntity {
            return setupPostPreviewLineEntity
        }

        let anchorEntity = AnchorEntity()
        let modelEntity = ModelEntity(
            mesh: .generateBox(width: 1, height: 0.003, depth: 0.003),
            materials: [UnlitMaterial(color: .init(white: 1.3, alpha: 1))],
        )
        anchorEntity.isEnabled = false
        anchorEntity.addChild(modelEntity)
        arView.scene.addAnchor(anchorEntity)

        setupPostPreviewLineAnchor = anchorEntity
        setupPostPreviewLineEntity = modelEntity
        return modelEntity
    }

    private func updateSetupPostPreviewLine(_ entity: ModelEntity, from start: SIMD3<Float>, to end: SIMD3<Float>) {
        let delta = end - start
        let length = simd_length(delta)
        let midpoint = (start + end) / 2
        let direction = normalize(delta)
        entity.scale = .init(length, 1, 1)
        entity.position = midpoint
        entity.orientation = .init(from: .init(1, 0, 0), to: direction)
    }
    
    // MARK: - Post dragging (edit)

    @Published private(set) var draggingPostId: UUID?
    @Published var isPostMoveGateRemovalConfirmationPresented = false
    private var dragOriginalPosition: SIMD3<Float>?
    private var dragHiddenSegmentKeys = [ARFenceCore.SegmentKey]()
    private var dragNeighborPositions = [SIMD3<Float>]()
    private var postDragPreviewAnchor: AnchorEntity?
    private var postDragPreviewBoxes = [GateAdjustmentPreviewBox]()
    private var pendingPostMove: (postId: UUID, position: SIMD3<Float>, gatesToRemove: [ARFenceCore.Gate])?
    private var dragPostHighlights = [PostHighlight]()

    // Generated mid-run posts live under segment anchors and never match postAnchors, so only placed posts are draggable.
    func placedPostId(at point: CGPoint) -> UUID? {
        guard stage == .setupPost, !isTakingSnapshot, !isFenceSelectionPanelPresented, !isPhotoPreviewPanelPresented, draggingPostId == nil,
              let arView,
              let hit = arView.entity(at: point),
              let postRoot = postRootEntity(from: hit) else { return nil }
        var current: Entity? = postRoot
        while let checking = current {
            if let anchor = checking as? AnchorEntity,
               let match = postAnchors.first(where: { $0.value === anchor }) {
                return match.key
            }
            current = checking.parent
        }
        return nil
    }

    func beginPostDrag(_ postId: UUID) {
        guard stage == .setupPost, draggingPostId == nil,
              let anchor = postAnchors[postId] else { return }
        let document = ARFenceCore.fold(operations)
        draggingPostId = postId
        dragOriginalPosition = anchor.transform.translation
        clearSetupPostPreview()
        setCanPlacePost(false)
        dragHiddenSegmentKeys = document.segmentKeys(touching: postId)
        for key in dragHiddenSegmentKeys {
            segmentAnchors[key]?.isEnabled = false
        }
        dragNeighborPositions = dragHiddenSegmentKeys.compactMap { key in
            let neighborId = key.startPostId == postId ? key.endPostId : key.startPostId
            return document.posts[neighborId]?.position
        }
        highlightDraggedPost(anchor)
        ARCommon.playImpactHaptic()
        if let original = dragOriginalPosition {
            updatePostDragPreviewPanels(to: original)
        }
        debugRecorder.record("postDrag.begin", ["postId": postId.uuidString])
    }

    func updatePostDrag(to position: SIMD3<Float>) {
        guard let draggingPostId, let anchor = postAnchors[draggingPostId] else { return }
        anchor.position = position
        updatePostDragPreviewPanels(to: position)
    }

    func endPostDrag() {
        guard let postId = draggingPostId, let anchor = postAnchors[postId] else { return }
        let target = anchor.transform.translation
        let document = ARFenceCore.fold(operations)
        // A press released in place is not a move: no op, no rebuild, just restore.
        guard let original = dragOriginalPosition, simd_distance(target, original) > ARCommon.arFenceEpsilon else {
            cancelPostDrag()
            return
        }
        guard isValidPostMove(of: postId, to: target, in: document) else {
            cancelPostDrag()
            return
        }

        // Anchors already sit at the target, so the anchor-based context reflects post-move geometry.
        let gatesToRemove = document.gates.filter { gate in
            guard gate.spec.startPostId == postId || gate.spec.endPostId == postId else { return false }
            guard let context = gateRunContext(for: gate.spec) else { return true }
            return context.runLengthXZ < gate.spec.gateWidth - gateFitTolerance
        }
        if gatesToRemove.isEmpty {
            commitPostMove(postId, to: target, removingGates: [])
        } else {
            pendingPostMove = (postId, target, gatesToRemove)
            isPostMoveGateRemovalConfirmationPresented = true
        }
    }

    func cancelPostDrag() {
        guard let postId = draggingPostId else { return }
        if let original = dragOriginalPosition {
            postAnchors[postId]?.position = original
        }
        finishPostDragCleanup()
        debugRecorder.record("postDrag.cancel", ["postId": postId.uuidString])
    }

    func confirmPendingPostMoveRemovingGates() {
        guard let pending = pendingPostMove else {
            isPostMoveGateRemovalConfirmationPresented = false
            return
        }
        commitPostMove(pending.postId, to: pending.position, removingGates: pending.gatesToRemove)
    }

    func cancelPendingPostMove() {
        pendingPostMove = nil
        isPostMoveGateRemovalConfirmationPresented = false
        cancelPostDrag()
    }

    private func commitPostMove(_ postId: UUID, to position: SIMD3<Float>, removingGates gates: [ARFenceCore.Gate]) {
        pendingPostMove = nil
        isPostMoveGateRemovalConfirmationPresented = false
        let oldDocument = ARFenceCore.fold(operations)
        if !gates.isEmpty {
            removeGateOperations(gates)
        }
        operations.append(.movePost(id: UUID(), postId: postId, to: position))
        finishPostDragCleanup()

        let document = ARFenceCore.fold(operations)
        rebuild(
            document: document,
            dirtyKeys: ARFenceCore.diff(from: oldDocument, to: document).dirtySegmentKeys,
            rebuildPosts: false,
        )
    }

    private func finishPostDragCleanup() {
        // Unhide on every exit path; a committing rebuild replaces the dirty ones right after.
        for key in dragHiddenSegmentKeys {
            segmentAnchors[key]?.isEnabled = true
        }
        clearPostHighlights(dragPostHighlights)
        dragPostHighlights = []
        draggingPostId = nil
        dragOriginalPosition = nil
        dragHiddenSegmentKeys = []
        dragNeighborPositions = []
        // Boxes are per-drag so the next drag picks up the current bundle material.
        for previewBox in postDragPreviewBoxes {
            previewBox.root.removeFromParent()
        }
        postDragPreviewBoxes = []
        postDragPreviewAnchor?.isEnabled = false
    }

    private func highlightDraggedPost(_ anchor: AnchorEntity) {
        guard let postEntity = anchor.children.first(where: { $0.components[FencePostTagComponent.self] != nil }) else { return }
        dragPostHighlights += [highlightPost(postEntity)].compactMap { $0 }
    }

    private func updatePostDragPreviewPanels(to position: SIMD3<Float>) {
        guard let arView, !dragNeighborPositions.isEmpty else { return }
        lookTuner?.makeRoom(at: position)
        let anchor: AnchorEntity
        if let postDragPreviewAnchor {
            anchor = postDragPreviewAnchor
        } else {
            anchor = AnchorEntity()
            arView.scene.addAnchor(anchor)
            postDragPreviewAnchor = anchor
        }
        while postDragPreviewBoxes.count < dragNeighborPositions.count {
            guard let previewBox = makeAdjustmentPreviewFenceBox() else { return }
            anchor.addChild(previewBox.root)
            postDragPreviewBoxes.append(previewBox)
        }
        for (index, previewBox) in postDragPreviewBoxes.enumerated() {
            if index < dragNeighborPositions.count {
                updateAdjustmentPreviewFenceBox(previewBox, start: dragNeighborPositions[index], end: position)
            } else {
                previewBox.root.isEnabled = false
            }
        }
        anchor.isEnabled = true
    }

    // MARK: - Segment overrides (edit)

    struct SegmentMenuContext {
        let key: ARFenceCore.SegmentKey
        let gate: ARFenceCore.Gate?
        let isOnClosedRun: Bool
        let override: ARFenceCore.SegmentOverride?
    }

    @Published var isSegmentMenuPresented = false {
        didSet { clearSegmentHighlightIfIdle() }
    }
    private(set) var segmentMenuContext: SegmentMenuContext?

    // Overrides and gate config are diagnostics-only, so without diagnostics the press goes straight to deletion.
    func requestSegmentMenu(_ key: ARFenceCore.SegmentKey) {
        guard isDiagnosticsEnabled else {
            requestDeleteSegment(key)
            return
        }
        let document = ARFenceCore.fold(operations)
        guard let runIndex = document.segmentRunIndexes[key] else { return }
        let run = document.runs[runIndex]
        segmentMenuContext = SegmentMenuContext(
            key: key,
            gate: document.gate(on: key),
            isOnClosedRun: run.count > 2 && run.first == run.last,
            override: document.segmentOverrides[key],
        )
        highlightSegment(key)
        ARCommon.playImpactHaptic()
        isSegmentMenuPresented = true
    }

    func toggleSegmentFacing() {
        guard let context = segmentMenuContext else { return }
        var override = context.override ?? ARFenceCore.SegmentOverride()
        override.facingFlipped.toggle()
        applySegmentOverride(override == ARFenceCore.SegmentOverride() ? nil : override, on: context.key)
    }

    func resetSegmentOverride() {
        guard let context = segmentMenuContext, context.override != nil else { return }
        applySegmentOverride(nil, on: context.key)
    }

    // MARK: - Gate config (edit)

    @Published var isGateTooWideAlertPresented = false

    func setKitGate(_ kitGate: ARFenceKit.Gate) {
        setGate(width: kitGate.width, leaf: kitGate.leaf)
    }

    private func setGate(width: Float, leaf: ARFenceCore.GateLeaf) {
        guard let gate = segmentMenuContext?.gate,
              let context = gateRunContext(for: gate.spec) else { return }
        guard width != gate.spec.gateWidth || leaf != gate.spec.leaf else {
            isSegmentMenuPresented = false
            return
        }
        guard width - gateFitTolerance <= context.runLengthXZ else {
            isSegmentMenuPresented = false
            debugRecorder.record("gateConfig.reject", ["gateId": gate.id.uuidString, "gateWidth": width, "runLengthXZ": context.runLengthXZ])
            // Same dismissal race as the delete confirmation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.isGateTooWideAlertPresented = true
            }
            return
        }
        applyGatePatch(ARFenceCore.GatePatch(gateWidth: width, leaf: leaf), to: gate)
    }

    func toggleGateHinge() {
        guard let gate = segmentMenuContext?.gate else { return }
        applyGatePatch(ARFenceCore.GatePatch(hingeFlipped: !gate.spec.hingeFlipped), to: gate)
    }

    func toggleGateFacing() {
        guard let gate = segmentMenuContext?.gate else { return }
        applyGatePatch(ARFenceCore.GatePatch(facingFlipped: !gate.spec.facingFlipped), to: gate)
    }

    private func applyGatePatch(_ patch: ARFenceCore.GatePatch, to gate: ARFenceCore.Gate) {
        isSegmentMenuPresented = false
        let oldDocument = ARFenceCore.fold(operations)
        operations.append(.setGateConfig(id: UUID(), gateId: gate.id, patch: patch))
        let document = ARFenceCore.fold(operations)
        rebuild(
            document: document,
            dirtyKeys: ARFenceCore.diff(from: oldDocument, to: document).dirtySegmentKeys.union([gate.spec.segmentKey]),
            rebuildPosts: false,
        )
    }

    // The delete confirmation cannot present while the menu dialog is still dismissing.
    func requestDeleteSegmentFromMenu() {
        guard let context = segmentMenuContext else { return }
        // Keeps the section lit across the gap between the two dialogs.
        isOpeningDeleteFromMenu = true
        isSegmentMenuPresented = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.isOpeningDeleteFromMenu = false
            self.requestDeleteSegment(context.key)
            self.clearSegmentHighlightIfIdle()
        }
    }

    private func applySegmentOverride(_ override: ARFenceCore.SegmentOverride?, on key: ARFenceCore.SegmentKey) {
        isSegmentMenuPresented = false
        let oldDocument = ARFenceCore.fold(operations)
        guard oldDocument.segmentOverrides[key] != override else { return }
        operations.append(.setSegmentOverride(id: UUID(), key: key, override: override))
        let document = ARFenceCore.fold(operations)
        rebuild(
            document: document,
            dirtyKeys: ARFenceCore.diff(from: oldDocument, to: document).dirtySegmentKeys,
            rebuildPosts: false,
        )
    }

    // MARK: - Segment deletion (edit)

    @Published var isDeleteSegmentConfirmationPresented = false {
        didSet { clearSegmentHighlightIfIdle() }
    }
    private(set) var pendingDeleteSegmentHasGate = false
    private(set) var pendingDeleteSegmentRemovesPosts = false
    private var pendingDeleteSegmentKey: ARFenceCore.SegmentKey?

    func editableSegmentKey(at point: CGPoint) -> ARFenceCore.SegmentKey? {
        guard stage == .setupPost, !isTakingSnapshot, !isFenceSelectionPanelPresented, !isPhotoPreviewPanelPresented, draggingPostId == nil,
              let arView,
              let hit = arView.entity(at: point),
              let panelRoot = panelRootEntity(from: hit),
              let metadata = panelRoot.components[FencePanelMetadataComponent.self] else { return nil }
        let key = ARFenceCore.SegmentKey(startPostId: metadata.startPostId, endPostId: metadata.endPostId)
        guard ARFenceCore.fold(operations).segmentRunIndexes[key] != nil else { return nil }
        return key
    }

    func requestDeleteSegment(_ key: ARFenceCore.SegmentKey) {
        let document = ARFenceCore.fold(operations)
        guard document.segmentRunIndexes[key] != nil else { return }
        pendingDeleteSegmentKey = key
        pendingDeleteSegmentHasGate = document.gate(on: key) != nil
        pendingDeleteSegmentRemovesPosts = ARFenceCore.fold(operations + [.deleteSegment(id: UUID(), key: key)]).posts.count < document.posts.count
        highlightSegment(key)
        ARCommon.playImpactHaptic()
        isDeleteSegmentConfirmationPresented = true
        debugRecorder.record("deleteSegment.request", [
            "startPostId": key.startPostId.uuidString,
            "endPostId": key.endPostId.uuidString,
            "hasGate": pendingDeleteSegmentHasGate,
            "removesPosts": pendingDeleteSegmentRemovesPosts,
        ])
    }

    func confirmPendingDeleteSegment() {
        guard let key = pendingDeleteSegmentKey else {
            isDeleteSegmentConfirmationPresented = false
            return
        }
        pendingDeleteSegmentKey = nil
        isDeleteSegmentConfirmationPresented = false
        let oldDocument = ARFenceCore.fold(operations)
        operations.append(.deleteSegment(id: UUID(), key: key))
        let document = ARFenceCore.fold(operations)
        syncPostAnchors(with: document)
        rebuild(
            document: document,
            dirtyKeys: ARFenceCore.diff(from: oldDocument, to: document).dirtySegmentKeys,
            rebuildPosts: false,
        )
    }

    // Deleting a section drops the posts it isolates and undoing it brings them back; post anchors follow the document.
    private func syncPostAnchors(with document: ARFenceCore.Document) {
        guard let arView else { return }
        let removedPostIds = postAnchors.keys.filter { document.posts[$0] == nil }
        for postId in removedPostIds {
            postAnchors.removeValue(forKey: postId)?.removeFromParent()
        }
        let restoredPosts = document.posts.values.filter { postAnchors[$0.id] == nil }
        for post in restoredPosts {
            let anchor = AnchorEntity()
            anchor.position = post.position
            if let postEntity = sceneBuilder.makePostEntity() {
                anchor.addChild(postEntity)
            }
            arView.scene.addAnchor(anchor)
            postAnchors[post.id] = anchor
        }
        refreshKitPosts()
        guard !removedPostIds.isEmpty || !restoredPosts.isEmpty else { return }
        debugRecorder.record("postSync", ["removed": removedPostIds.count, "restored": restoredPosts.count])
    }

    func cancelPendingDeleteSegment() {
        pendingDeleteSegmentKey = nil
        isDeleteSegmentConfirmationPresented = false
    }

    // MARK: - Segment highlight (edit)

    private var highlightedSegmentKey: ARFenceCore.SegmentKey?
    private var segmentHighlightSnapshots = [(model: ModelEntity, materials: [RealityKit.Material])]()
    private var segmentPostHighlights = [PostHighlight]()
    private var isOpeningDeleteFromMenu = false

    private func highlightSegment(_ key: ARFenceCore.SegmentKey) {
        guard highlightedSegmentKey != key else { return }
        clearSegmentHighlight()
        guard let anchor = segmentAnchors[key] else { return }
        highlightedSegmentKey = key
        highlightSegmentParts(in: anchor)
    }

    // Which kit post stands at a placed post, and which way it faces, follows from the runs and gates around it.
    private func refreshKitPosts() {
        guard !postAnchors.isEmpty else { return }
        for (postId, post) in kit.layout.placedPosts(in: ARFenceCore.fold(operations)) {
            guard let anchor = postAnchors[postId] else { continue }
            let standing = anchor.children.filter { $0.components[ARFenceKitModels.PlacedPostComponent.self] != nil }
            guard standing.first?.components[ARFenceKitModels.PlacedPostComponent.self]?.post != post,
                  let model = kit.makePost(post) else { continue }
            standing.forEach { $0.removeFromParent() }
            anchor.addChild(model)
        }
    }

    private func highlightSegmentParts(in entity: Entity) {
        if entity.components[FencePanelTagComponent.self] != nil {
            guard let panelModel = firstModelEntity(in: entity) else { return }
            forEachModelEntity(in: panelModel) { model in
                guard let modelComponent = model.components[ModelComponent.self] else { return }
                segmentHighlightSnapshots.append((model: model, materials: modelComponent.materials))
            }
            applyHighlightMaterials(root: panelModel)
            return
        }
        if entity.components[FencePostTagComponent.self] != nil {
            segmentPostHighlights += [highlightPost(entity)].compactMap { $0 }
            return
        }
        for child in entity.children {
            highlightSegmentParts(in: child)
        }
    }

    private func clearSegmentHighlightIfIdle() {
        guard !isSegmentMenuPresented, !isDeleteSegmentConfirmationPresented, !isOpeningDeleteFromMenu else { return }
        clearSegmentHighlight()
    }

    private func clearSegmentHighlight() {
        restoreMaterials(segmentHighlightSnapshots)
        segmentHighlightSnapshots = []
        clearPostHighlights(segmentPostHighlights)
        segmentPostHighlights = []
        highlightedSegmentKey = nil
    }

    private struct PostHighlight {
        let post: Entity
        let overlay: Entity
    }

    private func highlightPost(_ post: Entity) -> PostHighlight? {
        guard let parent = post.parent else { return nil }
        let overlay = post.clone(recursive: true)
        overlay.components.remove(FencePostTagComponent.self)
        overlay.components.remove(CollisionComponent.self)
        forEachModelEntity(in: overlay) { model in
            model.components.remove(ARFenceKitModels.PieceComponent.self)
            guard var modelComponent = model.components[ModelComponent.self] else { return }
            modelComponent.materials = modelComponent.materials.map { _ -> RealityKit.Material in Self.highlightBaseMaterial }
            model.components[ModelComponent.self] = modelComponent
        }
        parent.addChild(overlay)
        post.isEnabled = false
        return PostHighlight(post: post, overlay: overlay)
    }

    private func clearPostHighlights(_ highlights: [PostHighlight]) {
        for highlight in highlights {
            highlight.overlay.removeFromParent()
            highlight.post.isEnabled = true
        }
    }

    private func restoreMaterials(_ snapshots: [(model: ModelEntity, materials: [RealityKit.Material])]) {
        for snapshot in snapshots {
            if var modelComponent = snapshot.model.components[ModelComponent.self] {
                modelComponent.materials = snapshot.materials
                snapshot.model.components[ModelComponent.self] = modelComponent
            }
        }
    }

    func isSetupPostRaycastBlocked(by entity: Entity) -> Bool {
        return panelRootEntity(from: entity) != nil || postRootEntity(from: entity) != nil
    }
    
    private func postRootEntity(from entity: Entity) -> Entity? {
        var current: Entity? = entity
        while let checking = current {
            if checking.components[FencePostTagComponent.self] != nil {
                return checking
            }
            current = checking.parent
        }
        return nil
    }
    
    var canClosePath: Bool {
        currentPathPostOperations.count >= 3
    }
    
    func closePath() {
        guard canClosePath, let arView else { return }
        clearPanelHighlight()
        let first = firstPlacePostOfCurrentPath
        let last = lastPlacePostOfCurrentPath
        guard let first, let last,
              let firstAnchor = postAnchors[first.id],
              let lastAnchor = postAnchors[last.id] else { return }
        let runBuildResult = sceneBuilder.setupFenceRun(
            from: lastAnchor,
            to: firstAnchor,
            startPostId: last.id,
            endPostId: first.id,
        )
        arView.scene.addAnchor(runBuildResult.anchor)
        installSegmentAnchor(
            runBuildResult.anchor,
            for: ARFenceCore.SegmentKey(startPostId: last.id, endPostId: first.id)
        )
        operations.append(.closePath(id: UUID(), startPostId: first.id))
        refreshGatePlacementAvailability()
    }
    
    func startNewRun() {
        guard currentPathPostOperations.count >= 2 else { return }
        clearPanelHighlight()
        operations.append(.startNewRun(id: UUID()))
        ARCommon.sendMixpanelEvent(ARAppEventARFenceStartNewRun)
        refreshGatePlacementAvailability()
    }
    
    func undo() {
        guard draggingPostId == nil else { return }
        clearPanelHighlight()
        guard let last = operations.popLast() else { return }
        ARCommon.sendMixpanelEvent(ARAppEventARFenceUndo)
        switch last {
        case .movePost(_, let postId, _):
            let document = ARFenceCore.fold(operations)
            if let position = document.posts[postId]?.position {
                postAnchors[postId]?.position = position
            }
            rebuild(document: document, dirtyKeys: Set(document.segmentKeys(touching: postId)), rebuildPosts: false)
        case .deleteSegment(_, let key):
            let document = ARFenceCore.fold(operations)
            syncPostAnchors(with: document)
            rebuild(document: document, dirtyKeys: [key], rebuildPosts: false)
        case .setSegmentOverride(_, let key, _):
            rebuild(document: ARFenceCore.fold(operations), dirtyKeys: [key], rebuildPosts: false)
        case .setGateConfig(_, let gateId, _):
            let document = ARFenceCore.fold(operations)
            if let key = document.gate(withId: gateId)?.spec.segmentKey {
                rebuild(document: document, dirtyKeys: [key], rebuildPosts: false)
            }
        case .closePath(_, let startPostId):
            removeSegmentAnchors { $0.endPostId == startPostId }
        case .placeGate(let id, let spec):
            if adjustingGateId == id {
                adjustingGateId = nil
                gateAdjustmentPreview = nil
            }
            restoreRunForGateRemoval(spec)
        case .placePost(let id, _):
            postAnchors.removeValue(forKey: id)?.removeFromParent()
            removeSegmentAnchors { $0.startPostId == id || $0.endPostId == id }
        case .takePhoto(_, let photoId, _, _):
            photoImages.removeValue(forKey: photoId)
            savingPhotoIds.remove(photoId)
        default:
            break
        }
        refreshGatePlacementAvailability()
    }
    
    @Published var snapshotImage: UIImage?
    @Published var isAnimatingSnapshot = false
    @Published var flashOpacity: Double = 0
    @Published var isPlanAlertPresented = false
    @Published var isTakingSnapshot = false
    
    func takeSnapshot() {
        guard !isTakingSnapshot, let arView, let frame = arView.session.currentFrame else { return }
        isTakingSnapshot = true
        clearSetupPostPreview()

        withAnimation(.easeOut(duration: 0.08)) {
            flashOpacity = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            withAnimation(.easeIn(duration: 0.12)) {
                self?.flashOpacity = 0
            }
        }

        arView.snapshot(saveToHDR: false) { [weak self] image in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { isTakingSnapshot = false }
                guard let image else { return }
                let photoId = UUID()
                photoImages[photoId] = image
                operations.append(
                    .takePhoto(
                        id: UUID(),
                        photoId: photoId,
                        cameraTransform: frame.camera.transform,
                        cameraIntrinsics: frame.camera.intrinsics,
                    )
                )
                ARCommon.sendMixpanelEvent(ARAppEventARFenceTakeLocationPhoto)
                snapshotImage = image
                isAnimatingSnapshot = false

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self else { return }
                    isAnimatingSnapshot = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        guard let self else { return }
                        snapshotImage = nil
                        isAnimatingSnapshot = false
                    }
                }
            }
        }
    }

    func deletePhoto(_ photo: TakePhoto) {
        operations.removeAll { operation in
            guard case .takePhoto(let id, _, _, _) = operation else { return false }
            return id == photo.id
        }
        photoImages.removeValue(forKey: photo.photoId)
        savingPhotoIds.remove(photo.photoId)
        if photoOperations.isEmpty {
            isPhotoPreviewPanelPresented = false
        }
    }

    func savePhoto(_ photo: TakePhoto) {
        guard !savingPhotoIds.contains(photo.photoId) else { return }

        savingPhotoIds.insert(photo.photoId)
        photoLibrarySaveService.save(photo.image) { [weak self] result in
            guard let self else { return }
            savingPhotoIds.remove(photo.photoId)
            guard photoOperations.contains(where: { $0.id == photo.id }) else { return }
            switch result {
            case .success:
                onShowToast("Photo saved".localized)
            case .failure(let error):
                onShowToast(saveFailureMessage(for: error, isMultiple: false))
            }
        }
    }

    func saveAllPhotos() {
        let photos = photoOperations.filter { !savingPhotoIds.contains($0.photoId) }
        guard !photos.isEmpty else { return }
        savingPhotoIds.formUnion(photos.map(\.photoId))
        photoLibrarySaveService.save(photos.map { $0.image }) { [weak self] result in
            guard let self else { return }
            savingPhotoIds.subtract(photos.map(\.photoId))
            switch result {
            case .success:
                onShowToast(photos.count == 1 ? "Photo saved".localized : "Photos saved".localized)
            case .failure(let error):
                onShowToast(saveFailureMessage(for: error, isMultiple: true))
            }
        }
    }

    private func saveFailureMessage(for error: Error, isMultiple: Bool) -> String {
        if let saveError = error as? ARCommonPhotoLibraryService.SavingError, saveError == .accessDenied {
            return "Allow Photos access to save.".localized
        }
        return (isMultiple ? "Unable to save photos" : "Unable to save photo").localized
    }

    func sharePhoto(_ photo: TakePhoto, sourceRect: CGRect? = nil) {
        guard let url = temporaryShareURL(for: photo, index: 0) else { return }
        onSharePhotos([url], sourceRect)
    }

    func shareAllPhotos(sourceRect: CGRect? = nil) {
        let urls = photoOperations.enumerated().compactMap { index, photo in
            temporaryShareURL(for: photo, index: index)
        }
        guard !urls.isEmpty else { return }
        onSharePhotos(urls, sourceRect)
    }

    private func temporaryShareURL(for photo: TakePhoto, index: Int) -> URL? {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ARFencePhotoShare", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            if let data = photo.image.jpegData(compressionQuality: 0.9) {
                let url = directoryURL.appendingPathComponent("ARFence_Photo_\(index + 1)_\(photo.id.uuidString).jpg")
                try data.write(to: url, options: .atomic)
                return url
            }
            if let data = photo.image.pngData() {
                let url = directoryURL.appendingPathComponent("ARFence_Photo_\(index + 1)_\(photo.id.uuidString).png")
                try data.write(to: url, options: .atomic)
                return url
            }
            return nil
        } catch {
            return nil
        }
    }
    
    func finishAction() {
        if currentPathPostOperations.count == 1 {
            isFinishAlertPresented = true
        } else {
            requestFinishConfirmation()
        }
    }

    func finishIgnoringSingleOpenPost() {
        requestFinishConfirmation()
    }

    private func requestFinishConfirmation() {
        isFinishConfirmationAlertPresented = true
    }

    func finishConfirmed() {
        cancelRestyle()
        debugRecorder.record("finish")
        sendFinishEvent()
        onFinish(outputData)
    }
    
    func confirmAction() {
        let shouldPromptTakePhoto = adjustingGateId != nil && !isTakePhotoTipPresented
        rebuildAdjustingGateWithFullModels()
        adjustingGateId = nil
        gateAdjustmentPreview = nil
        if shouldPromptTakePhoto {
            shouldPresentTakePhotoTipAfterGateAdjustment = true
        }
        stage = .setupPost
    }
    
    private func rebuildAdjustingGateWithFullModels() {
        guard let arView,
              let adjustingGateId,
              let spec = gateSpec(withId: adjustingGateId),
              let context = gateRunContext(for: spec) else { return }
        gateAdjustmentPreview = nil
        let gateAnchor = rebuildGateRunAnchor(context: context, spec: spec, document: ARFenceCore.fold(operations))
        arView.scene.addAnchor(gateAnchor)
        installSegmentAnchor(gateAnchor, for: spec.segmentKey)
        syncGateAdjustmentControls(context: context, spec: spec)
    }
    
    var outputData: ARFenceOutputData {
        let document = ARFenceCore.fold(operations)
        return ARFenceOutputData(
            runs: outputRuns(in: document),
            gates: outputGates(in: document),
            snapshots: ARFenceSnapshot.makeSnapshots(
                from: document.photos.compactMap { record in
                    guard let image = photoImages[record.photoId] else { return nil }
                    return (image, record.cameraTransform)
                }
            ),
        )
    }

    struct DebugSceneCounts {
        let panels: Int
        let posts: Int
        let gates: Int
    }

    var debugSceneCounts: DebugSceneCounts {
        var panels = 0
        var posts = 0
        var gates = 0

        func count(in entity: Entity) {
            if entity.components[FencePostTagComponent.self] != nil {
                posts += 1
            }
            if let metadata = entity.components[FencePanelMetadataComponent.self] {
                if metadata.isGate {
                    gates += 1
                } else {
                    panels += 1
                }
            }
            for child in entity.children {
                count(in: child)
            }
        }

        arView?.scene.anchors.forEach { count(in: $0) }
        return DebugSceneCounts(panels: panels, posts: posts, gates: gates)
    }

    // Single switch for the diagnostics channel: the recorder and the debug controls follow it together.
    var isDiagnosticsEnabled: Bool {
        debugRecorder.isEnabled
    }

    func recordDebugEvent(_ event: String, _ detail: [String: Any]? = nil) {
        debugRecorder.record(event, detail)
    }

    func exportDebugLog(sourceRect: CGRect? = nil, includingExported: Bool = false) {
        let counts = debugSceneCounts
        var summary: [String: Any] = [
            "operationCount": operations.count,
            "sceneCounts": ["panels": counts.panels, "posts": counts.posts, "gates": counts.gates],
            "anchorCounts": ["posts": postAnchors.count, "segments": segmentAnchors.count],
        ]
        if let data = try? JSONEncoder().encode(outputData),
           let object = try? JSONSerialization.jsonObject(with: data) {
            summary["output"] = object
        }
        let urls = debugRecorder.exportURLs(summary: summary, includingExported: includingExported)
        guard !urls.isEmpty else { return }
        onSharePhotos(urls, sourceRect)
    }

    private func outputRuns(in document: ARFenceCore.Document) -> [ARFenceRunData] {
        document.runs.map { run in
            ARFenceRunData(
                fenceStyle: fenceMaterial,
                panelWidth: userPanelWidth,
                panelHeight: userPanelHeight,
                cornerPostPositions: run.compactMap { document.posts[$0]?.position },
                segments: outputSegments(of: run, in: document),
                styleId: kit.kit.styleId,
                color: kit.kit.color,
                heightFt: kit.kit.heightFt,
            )
        }
    }

    // nil until at least one segment on the run carries an override, so default output stays byte-identical.
    private func outputSegments(of run: [UUID], in document: ARFenceCore.Document) -> [ARFenceSegmentData]? {
        guard run.count >= 2 else { return nil }
        let segments = (1..<run.count).map { index -> ARFenceSegmentData in
            let key = ARFenceCore.SegmentKey(startPostId: run[index - 1], endPostId: run[index])
            guard let override = document.segmentOverrides[key] else { return ARFenceSegmentData() }
            return ARFenceSegmentData(
                panelWidth: override.panelWidth,
                panelHeight: override.panelHeight,
                facingFlipped: override.facingFlipped ? true : nil,
            )
        }
        return segments.allSatisfy(\.isEmpty) ? nil : segments
    }

    private func outputGates(in document: ARFenceCore.Document) -> [ARFenceGateData] {
        let segmentRunIndexes = document.segmentRunIndexes
        return document.gates.compactMap { gate in
            guard let context = gateRunContext(for: gate.spec, in: document),
                  let runIndex = segmentRunIndexes[gate.spec.segmentKey] else { return nil }
            return ARFenceGateData(
                position: worldPosition(in: context, alongRunXZ: gateGeometry(context: context, spec: gate.spec).centerAlongRunXZ),
                width: gate.spec.gateWidth,
                runIndex: runIndex,
                doorType: gate.spec.leaf.outputName,
                facingFlipped: gate.spec.facingFlipped,
                hingeFlipped: gate.spec.hingeFlipped,
            )
        }
    }

    func updatePanelHighlightFromCenterRay() {
        guard stage == .setupGate,
              let arView,
              let hitEntity = arView.hitTest(arView.center, query: .nearest, mask: .all).first?.entity,
              let panelRoot = panelRootEntity(from: hitEntity) else {
            clearPanelHighlight()
            return
        }
        if highlightedPanelRoot === panelRoot { return }
        clearPanelHighlight()
        applyPanelHighlight(on: panelRoot)
    }
    
    func placeGate() {
        guard let arView, let gate = selectedKitGate, let context = selectedGatePlacementContext else { return }
        let run = context.run
        let spec = ARFenceCore.GateSpec(
            startPostId: run.startPostId,
            endPostId: run.endPostId,
            placement: context.existingPlacement ?? .from(centerAlongRunXZ: context.initialCenterAlongRunXZ, gateWidth: gate.width, runLengthXZ: run.runLengthXZ, epsilon: ARCommon.arFenceEpsilon),
            gateWidth: gate.width,
            leaf: gate.leaf,
        )
        guard let gatePreview = makeGateAdjustmentPreview(context: run, spec: spec, document: ARFenceCore.fold(operations)) else { return }
        removeExistingGateOperation(
            startPostId: run.startPostId,
            endPostId: run.endPostId,
        )
        let gateAnchor = gatePreview.anchor
        arView.scene.addAnchor(gateAnchor)
        installSegmentAnchor(gateAnchor, for: run.segmentKey)
        let gateId = UUID()
        operations.append(.placeGate(id: gateId, spec: spec))
        ARCommon.sendMixpanelEvent(ARAppEventARFenceAddGate)
        gateAdjustmentPreview = gatePreview
        beginAdjustingGate(gateId: gateId, spec: spec, context: run)
        stage = .adjustGate
        clearPanelHighlight()
        refreshGatePlacementAvailability()
    }
    
    private func panelRootEntity(from entity: Entity) -> Entity? {
        var current: Entity? = entity
        while let checking = current {
            if checking.components[FencePanelTagComponent.self] != nil {
                return checking
            }
            current = checking.parent
        }
        return nil
    }
    
    private func applyPanelHighlight(on panelRoot: Entity) {
        guard let panelModel = firstModelEntity(in: panelRoot) else { return }
        highlightedPanelMaterialSnapshots.removeAll(keepingCapacity: true)
        replacePanelMaterialsForHighlight(root: panelModel)
        highlightedPanelRoot = panelRoot
        refreshGatePlacementAvailability()
    }
    
    private func clearPanelHighlight() {
        restoreMaterials(highlightedPanelMaterialSnapshots)
        highlightedPanelMaterialSnapshots.removeAll(keepingCapacity: true)
        highlightedPanelRoot = nil
        refreshGatePlacementAvailability()
    }
    
    private func replacePanelMaterialsForHighlight(root: Entity) {
        forEachModelEntity(in: root) { model in
            guard let modelComponent = model.components[ModelComponent.self] else { return }
            highlightedPanelMaterialSnapshots.append((model: model, materials: modelComponent.materials))
        }
        applyHighlightMaterials(root: root)
    }

    private static let highlightColor = UIColor(red: 0.89, green: 0.34, blue: 0.11, alpha: 1)

    private static var highlightBaseMaterial: SimpleMaterial {
        SimpleMaterial(
            color: highlightColor,
            roughness: 1,
            isMetallic: false,
        )
    }

    // Also marks a gate its run can no longer hold.
    private func applyHighlightMaterials(root: Entity) {
        let base = Self.highlightBaseMaterial
        forEachModelEntity(in: root) { model in
            model.model?.materials = model.model?.materials.map {
                ARFenceKitModels.highlighted($0, base: base, color: Self.highlightColor)
            } ?? []
        }
    }
    
    private func firstModelEntity(in root: Entity) -> ModelEntity? {
        if let model = root as? ModelEntity, root.components[ModelComponent.self] != nil {
            return model
        }
        for child in root.children {
            if let model = firstModelEntity(in: child) {
                return model
            }
        }
        return nil
    }
    
    private var selectedGatePlacementContext: GatePlacementContext? {
        guard stage == .setupGate,
              let gate = selectedKitGate,
              let highlightedPanelRoot,
              let metadata = highlightedPanelRoot.components[FencePanelMetadataComponent.self],
              let run = gateRunContext(
                startPostId: metadata.startPostId,
                endPostId: metadata.endPostId,
                minimumLengthXZ: gate.width - gateFitTolerance,
              ) else { return nil }
        // Re-placing over an existing gate keeps its placement intent instead of re-deriving it from geometry.
        let existingGate = metadata.isGate ? ARFenceCore.fold(operations).gate(on: run.segmentKey) : nil
        return GatePlacementContext(
            run: run,
            metadata: metadata,
            initialCenterAlongRunXZ: metadata.segmentStartAlongRunXZ + metadata.segmentLengthAlongRunXZ / 2,
            existingPlacement: existingGate?.spec.placement,
        )
    }
    
    private func refreshGatePlacementAvailability() {
        setCanPlaceGate(selectedGatePlacementContext != nil)
    }

    private func setCanPlaceGate(_ canPlaceGate: Bool) {
        guard self.canPlaceGate != canPlaceGate else { return }
        self.canPlaceGate = canPlaceGate
    }
    
    private func worldPosition(in context: GateRunContext, alongRunXZ: Float) -> SIMD3<Float> {
        context.startPosition + context.direction3D * alongRunXZ * context.runLength3D / context.runLengthXZ
    }

    // No minimum length: a gate its run can no longer hold still renders (overhanging, marked) instead of vanishing.
    private func gateRunContext(for spec: ARFenceCore.GateSpec) -> GateRunContext? {
        gateRunContext(
            startPostId: spec.startPostId,
            endPostId: spec.endPostId,
            minimumLengthXZ: nil,
        )
    }

    private func gateRunContext(for spec: ARFenceCore.GateSpec, in document: ARFenceCore.Document) -> GateRunContext? {
        guard let startPosition = document.posts[spec.startPostId]?.position,
              let endPosition = document.posts[spec.endPostId]?.position else { return nil }
        return gateRunContext(
            startPostId: spec.startPostId,
            endPostId: spec.endPostId,
            startPosition: startPosition,
            endPosition: endPosition,
            minimumLengthXZ: nil,
        )
    }

    private func gateRunContext(
        startPostId: UUID,
        endPostId: UUID,
        minimumLengthXZ: Float?,
    ) -> GateRunContext? {
        guard let startAnchor = postAnchors[startPostId],
              let endAnchor = postAnchors[endPostId] else { return nil }
        return gateRunContext(
            startPostId: startPostId,
            endPostId: endPostId,
            startPosition: startAnchor.position(relativeTo: nil),
            endPosition: endAnchor.position(relativeTo: nil),
            minimumLengthXZ: minimumLengthXZ,
        )
    }

    private func gateRunContext(
        startPostId: UUID,
        endPostId: UUID,
        startPosition: SIMD3<Float>,
        endPosition: SIMD3<Float>,
        minimumLengthXZ: Float?,
    ) -> GateRunContext? {
        let delta = endPosition - startPosition
        let runLength3D = simd_length(delta)
        let runLengthXZ = simd_length(SIMD2<Float>(delta.x, delta.z))
        guard runLength3D > ARCommon.arFenceNormalizationEpsilon else { return nil }
        if let minimumLengthXZ, runLengthXZ < minimumLengthXZ { return nil }
        return GateRunContext(
            startPostId: startPostId,
            endPostId: endPostId,
            startPosition: startPosition,
            endPosition: endPosition,
            direction3D: delta / runLength3D,
            runLength3D: runLength3D,
            runLengthXZ: runLengthXZ,
        )
    }

    private func gateAdjustmentRange(context: GateRunContext, gateWidth: Float) -> ClosedRange<Float> {
        let halfGateWidth = gateWidth / 2
        // Never empty: SwiftUI's Slider divides by the range width.
        return halfGateWidth...max(context.runLengthXZ - halfGateWidth, halfGateWidth + ARCommon.arFenceEpsilon)
    }
    
    // A run may be one post footprint shorter than its gate: the gate then fills the opening and the overhang hides inside the posts, so every gate-vs-run check tolerates it.
    private var gateFitTolerance: Float {
        kit.layout.postWidth
    }

    private func gateGeometry(context: GateRunContext, spec: ARFenceCore.GateSpec) -> GateGeometry {
        let resolved = spec.resolve(runLengthXZ: context.runLengthXZ, tolerance: gateFitTolerance)
        let halfGateWidth = spec.gateWidth / 2
        let gateStartAlongRunXZ = resolved.center - halfGateWidth
        let gateEndAlongRunXZ = resolved.center + halfGateWidth
        return GateGeometry(
            runLengthXZ: context.runLengthXZ,
            centerAlongRunXZ: resolved.center,
            fit: resolved.fit,
            gateStartAlongRunXZ: gateStartAlongRunXZ,
            gateEndAlongRunXZ: gateEndAlongRunXZ,
            gateStartPosition: worldPosition(in: context, alongRunXZ: gateStartAlongRunXZ),
            gateEndPosition: worldPosition(in: context, alongRunXZ: gateEndAlongRunXZ),
        )
    }
    
    private func makeGateAdjustmentPreview(
        context: GateRunContext,
        spec: ARFenceCore.GateSpec,
        document: ARFenceCore.Document,
    ) -> GateAdjustmentPreview? {
        let geometry = gateGeometry(context: context, spec: spec)
        let anchor = AnchorEntity()
        let leftBox = makeAdjustmentPreviewFenceBox()
        let rightBox = makeAdjustmentPreviewFenceBox()
        let gateRoot = makeGateRoot(context: context, spec: spec, geometry: geometry, document: document)
        
        if let leftBox {
            anchor.addChild(leftBox.root)
        }
        anchor.addChild(gateRoot)
        if let rightBox {
            anchor.addChild(rightBox.root)
        }
        
        let preview = GateAdjustmentPreview(
            anchor: anchor,
            gateRoot: gateRoot,
            leftBox: leftBox,
            rightBox: rightBox,
        )
        updateGateAdjustmentPreview(preview, context: context, spec: spec)
        return preview
    }

    private func makeGateRoot(
        context: GateRunContext,
        spec: ARFenceCore.GateSpec,
        geometry: GateGeometry,
        document: ARFenceCore.Document,
    ) -> Entity {
        let gateRoot = sceneBuilder(for: context.segmentKey, in: document).makeGateEntity(
            startPostId: context.startPostId,
            endPostId: context.endPostId,
            gateWidth: spec.gateWidth,
            leaf: spec.leaf,
            segmentStartAlongRunXZ: geometry.gateStartAlongRunXZ,
            shearLift: (context.endPosition.y - context.startPosition.y) * spec.gateWidth / context.runLengthXZ,
            hingeFlipped: spec.hingeFlipped,
            facingFlipped: spec.facingFlipped,
        )
        placeGateRoot(gateRoot, context: context, geometry: geometry)
        if geometry.fit == .tooShort, let leafRoot = gateRoot.children.first,
           let model = firstModelEntity(in: leafRoot) {
            applyHighlightMaterials(root: model)
            leafRoot.components.set(TooShortGateComponent())
        }
        return gateRoot
    }

    private func placeGateRoot(_ gateRoot: Entity, context: GateRunContext, geometry: GateGeometry) {
        gateRoot.position = geometry.gateStartPosition
        let delta = context.endPosition - context.startPosition
        gateRoot.orientation = ARFenceKitModels.orientation(along: .init(delta.x, delta.z))
        for leafRoot in gateRoot.children {
            guard var metadata = leafRoot.components[FencePanelMetadataComponent.self] else { continue }
            metadata.segmentStartAlongRunXZ = geometry.gateStartAlongRunXZ
            leafRoot.components.set(metadata)
        }
    }
    
    private func updateGateAdjustmentPreview(_ preview: GateAdjustmentPreview, context: GateRunContext, spec: ARFenceCore.GateSpec) {
        let geometry = gateGeometry(context: context, spec: spec)
        if let leftBox = preview.leftBox {
            if geometry.hasLeftRun {
                updateAdjustmentPreviewFenceBox(leftBox, start: context.startPosition, end: geometry.gateStartPosition)
            } else {
                leftBox.root.isEnabled = false
            }
        }
        placeGateRoot(preview.gateRoot, context: context, geometry: geometry)
        if let rightBox = preview.rightBox {
            if geometry.hasRightRun {
                updateAdjustmentPreviewFenceBox(rightBox, start: geometry.gateEndPosition, end: context.endPosition)
            } else {
                rightBox.root.isEnabled = false
            }
        }
    }

    private func rebuildGateRunAnchor(
        context: GateRunContext,
        spec: ARFenceCore.GateSpec,
        document: ARFenceCore.Document,
    ) -> AnchorEntity {
        let builder = sceneBuilder(for: context.segmentKey, in: document)
        let geometry = gateGeometry(context: context, spec: spec)
        let gateEndAlongRunXZ = geometry.gateEndAlongRunXZ
        let gateStartPosition = geometry.gateStartPosition
        let gateEndPosition = geometry.gateEndPosition
        let gateAnchor = AnchorEntity()
        let runDirectionXZ = normalize(SIMD3<Float>(
            context.endPosition.x - context.startPosition.x,
            0,
            context.endPosition.z - context.startPosition.z,
        ))

        if geometry.hasLeftRun {
            let leftRun = builder.setupFenceRun(
                from: makeTransientAnchor(at: context.startPosition),
                to: makeTransientAnchor(at: gateStartPosition),
                startPostId: context.startPostId,
                endPostId: context.endPostId,
                segmentOffsetAlongRunXZ: 0,
            )
            absorbChildren(from: leftRun.anchor, into: gateAnchor)
        }

        gateAnchor.addChild(makeGateRoot(context: context, spec: spec, geometry: geometry, document: document))

        if geometry.hasRightRun {
            let rightRun = builder.setupFenceRun(
                from: makeTransientAnchor(at: gateEndPosition),
                to: makeTransientAnchor(at: context.endPosition),
                startPostId: context.startPostId,
                endPostId: context.endPostId,
                segmentOffsetAlongRunXZ: gateEndAlongRunXZ,
            )
            absorbChildren(from: rightRun.anchor, into: gateAnchor)
        }
        
        guard geometry.fit == .fits else { return gateAnchor }
        // Nearer to a placed post than this, that post is the gate's (ARFenceKitLayout.placedPosts).
        let direction = SIMD2(runDirectionXZ.x, runDirectionXZ.z)
        if geometry.gateStartAlongRunXZ > kit.layout.postWidth,
           let post = kit.makePost(.init(role: .gate, direction: direction, mirrored: true)) {
            post.position = gateStartPosition
            gateAnchor.addChild(post)
        }
        if context.runLengthXZ - gateEndAlongRunXZ > kit.layout.postWidth,
           let post = kit.makePost(.init(role: .gate, direction: direction, mirrored: false)) {
            post.position = gateEndPosition
            gateAnchor.addChild(post)
        }

        return gateAnchor
    }
    
    // The stand-in box's size, and where it sits against the post axis.
    private func previewBoxShape() -> (height: Float, depth: Float, offset: SIMD3<Float>) {
        let panel = kit.kit.panel
        let depth = max(panel.extents.z, ARCommon.arFenceEpsilon)
        return (max(panel.extents.y, ARCommon.arFenceEpsilon), depth, .init(0, panel.min.y, panel.center.z))
    }

    private func makeAdjustmentPreviewFenceBox() -> GateAdjustmentPreviewBox? {
        do {
            let (boxHeight, boxDepth, boxOffset) = previewBoxShape()
            let box = ModelEntity(
                mesh: try sceneBuilder.makeShearedPreviewBoxMesh(
                    length: ARCommon.arFenceEpsilon,
                    height: boxHeight,
                    depth: boxDepth,
                    lift: 0
                ),
                materials: [gateAdjustmentPreviewBoxMaterial()],
            )
            box.position = boxOffset
            let root = Entity()
            root.isEnabled = false
            root.addChild(box)
            return GateAdjustmentPreviewBox(root: root, box: box)
        } catch {
            print("Failed to create gate adjustment preview box: \(error.localizedDescription)")
            return nil
        }
    }
    
    private func updateAdjustmentPreviewFenceBox(
        _ previewBox: GateAdjustmentPreviewBox,
        start: SIMD3<Float>,
        end: SIMD3<Float>,
    ) {
        let delta = end - start
        let lengthXZ = simd_length(SIMD2<Float>(delta.x, delta.z))
        guard lengthXZ > ARCommon.arFenceEpsilon else {
            previewBox.root.isEnabled = false
            return
        }
        
        do {
            let (boxHeight, boxDepth, _) = previewBoxShape()
            let mesh = try sceneBuilder.makeShearedPreviewBoxMesh(
                length: lengthXZ,
                height: boxHeight,
                depth: boxDepth,
                lift: delta.y
            )
            if var modelComponent = previewBox.box.components[ModelComponent.self] {
                modelComponent.mesh = mesh
                previewBox.box.components[ModelComponent.self] = modelComponent
            }
            previewBox.root.isEnabled = true
            previewBox.root.position = start
            previewBox.root.orientation = ARFenceKitModels.orientation(along: .init(delta.x, delta.z))
        } catch {
            previewBox.root.isEnabled = false
            print("Failed to update gate adjustment preview box: \(error.localizedDescription)")
        }
    }
    

    private func gateAdjustmentPreviewBoxMaterial() -> SimpleMaterial {
        SimpleMaterial(
            color: kit.panelColor.withAlphaComponent(gateAdjustmentPreviewBoxAlpha),
            roughness: 1,
            isMetallic: false,
        )
    }
    
    private func beginAdjustingGate(gateId: UUID, spec: ARFenceCore.GateSpec, context: GateRunContext) {
        adjustingGateId = gateId
        syncGateAdjustmentControls(context: context, spec: spec)
    }

    // Range, thumb, enabled state and distance labels all derive from the resolved geometry.
    private func syncGateAdjustmentControls(context: GateRunContext, spec: ARFenceCore.GateSpec) {
        let range = gateAdjustmentRange(context: context, gateWidth: spec.gateWidth)
        let geometry = gateGeometry(context: context, spec: spec)
        setGateAdjustmentRange(range)
        setGateAdjustmentSliderValue(sliderValue(fromCenterAlongRunXZ: geometry.centerAlongRunXZ, range: range))
        if isGateAdjustmentSliderEnabled != (geometry.fit == .fits) {
            isGateAdjustmentSliderEnabled = geometry.fit == .fits
        }
        updateGateAdjustmentDistanceTexts(context: context, spec: spec)
    }

    private func setGateAdjustmentRange(_ range: ClosedRange<Float>) {
        guard gateAdjustmentRange != range else { return }
        gateAdjustmentRange = range
    }

    private func setGateAdjustmentSliderValue(_ sliderValue: Float) {
        guard gateAdjustmentSliderValue != sliderValue else { return }
        gateAdjustmentSliderValue = sliderValue
    }

    private func updateGateAdjustmentDistanceTexts(context: GateRunContext, spec: ARFenceCore.GateSpec) {
        let geometry = gateGeometry(context: context, spec: spec)
        let distance1: Float
        let distance2: Float
        if isGateAdjustmentSliderReversed {
            distance1 = max(context.runLengthXZ - geometry.gateEndAlongRunXZ, 0)
            distance2 = max(geometry.gateStartAlongRunXZ, 0)
        } else {
            distance1 = max(geometry.gateStartAlongRunXZ, 0)
            distance2 = max(context.runLengthXZ - geometry.gateEndAlongRunXZ, 0)
        }
        let leftText = onConstructDistanceString(Double(distance1))
        let rightText = onConstructDistanceString(Double(distance2))
        guard gateAdjustmentLeftDistanceText != leftText ||
                gateAdjustmentRightDistanceText != rightText else { return }
        gateAdjustmentLeftDistanceText = leftText
        gateAdjustmentRightDistanceText = rightText
    }

    private func clearGateAdjustmentDistanceTexts() {
        guard !gateAdjustmentLeftDistanceText.isEmpty ||
                !gateAdjustmentRightDistanceText.isEmpty else { return }
        gateAdjustmentLeftDistanceText = ""
        gateAdjustmentRightDistanceText = ""
    }

    private func sliderValue(
        fromCenterAlongRunXZ centerAlongRunXZ: Float,
        range: ClosedRange<Float>,
    ) -> Float {
        guard isGateAdjustmentSliderReversed else { return centerAlongRunXZ }
        return range.lowerBound + range.upperBound - centerAlongRunXZ
    }

    private func centerAlongRunXZ(
        fromSliderValue sliderValue: Float,
        range: ClosedRange<Float>,
    ) -> Float {
        guard isGateAdjustmentSliderReversed else { return sliderValue }
        return range.lowerBound + range.upperBound - sliderValue
    }

    func updateAdjustingGateCenter(_ centerAlongRunXZ: Float) {
        guard stage == .adjustGate,
              let arView,
              let adjustingGateId,
              var spec = gateSpec(withId: adjustingGateId),
              let context = gateRunContext(for: spec) else { return }
        let range = gateAdjustmentRange(context: context, gateWidth: spec.gateWidth)
        let clampedCenterAlongRunXZ = min(max(centerAlongRunXZ, range.lowerBound), range.upperBound)
        var candidate = spec
        candidate.placement = .from(centerAlongRunXZ: clampedCenterAlongRunXZ, gateWidth: spec.gateWidth, runLengthXZ: context.runLengthXZ, epsilon: ARCommon.arFenceEpsilon)
        // A filled or overhanging gate cannot show a placement, so the slider leaves the intent alone there.
        if gateGeometry(context: context, spec: candidate).fit == .fits {
            spec = candidate
        }
        let key = spec.segmentKey
        if let gateAdjustmentPreview,
           segmentAnchors[key] === gateAdjustmentPreview.anchor {
            updateGateAdjustmentPreview(gateAdjustmentPreview, context: context, spec: spec)
        } else if let gateAdjustmentPreview = makeGateAdjustmentPreview(
            context: context,
            spec: spec,
            document: ARFenceCore.fold(operations),
        ) {
            arView.scene.addAnchor(gateAdjustmentPreview.anchor)
            installSegmentAnchor(gateAdjustmentPreview.anchor, for: key)
            self.gateAdjustmentPreview = gateAdjustmentPreview
        }
        updateGateSpec(adjustingGateId) { $0.placement = spec.placement }
        syncGateAdjustmentControls(context: context, spec: spec)
    }

    func updateAdjustingGateSliderValue(_ sliderValue: Float) {
        let range = gateAdjustmentRange
        let clampedSliderValue = min(
            max(sliderValue, range.lowerBound),
            range.upperBound,
        )
        setGateAdjustmentSliderValue(clampedSliderValue)
        updateAdjustingGateCenter(centerAlongRunXZ(fromSliderValue: clampedSliderValue, range: range))
    }

    func updateGateAdjustmentSliderFromCamera() {
        guard stage == .adjustGate,
              let adjustingGateId,
              let spec = gateSpec(withId: adjustingGateId),
              let context = gateRunContext(for: spec) else { return }
        syncGateAdjustmentControls(context: context, spec: spec)
    }
    
    private func makeTransientAnchor(at position: SIMD3<Float>) -> AnchorEntity {
        let anchor = AnchorEntity()
        anchor.position = position
        return anchor
    }
    
    private func absorbChildren(from source: Entity, into target: Entity) {
        for child in Array(source.children) {
            target.addChild(child)
        }
    }
    
    private func removeExistingGateOperation(startPostId: UUID, endPostId: UUID) {
        guard let index = operations.lastIndex(where: {
            guard case .placeGate(_, let spec) = $0 else { return false }
            return spec.startPostId == startPostId && spec.endPostId == endPostId
        }) else { return }
        guard case .placeGate(let gateId, let spec) = operations[index] else { return }
        if adjustingGateId == gateId {
            adjustingGateId = nil
            gateAdjustmentPreview = nil
        }
        removeSegmentAnchor(for: spec.segmentKey)
        operations.removeAll { operation in
            switch operation {
            case .placeGate(let id, _), .setGateConfig(_, let id, _):
                return id == gateId
            default:
                return false
            }
        }
    }

    private func restoreRunForGateRemoval(_ spec: ARFenceCore.GateSpec) {
        let key = spec.segmentKey
        // Detach only; the entry stays until the plain run is rebuilt, so gate availability on the failure path matches the pre-index behavior.
        segmentAnchors[key]?.removeFromParent()
        guard let arView,
              let startAnchor = postAnchors[spec.startPostId],
              let endAnchor = postAnchors[spec.endPostId] else { return }
        let runBuildResult = sceneBuilder(for: key, in: ARFenceCore.fold(operations)).setupFenceRun(
            from: startAnchor,
            to: endAnchor,
            startPostId: spec.startPostId,
            endPostId: spec.endPostId,
        )
        arView.scene.addAnchor(runBuildResult.anchor)
        installSegmentAnchor(runBuildResult.anchor, for: key)
    }
    
    private func rebuildFenceGeometry() {
        let document = ARFenceCore.fold(operations)
        var dirtyKeys = Set(segmentAnchors.keys)
        dirtyKeys.formUnion(document.segmentRunIndexes.keys)
        rebuild(document: document, dirtyKeys: dirtyKeys, rebuildPosts: true)
    }

    // Reinstalls only the dirty segments; posts are made anew on style changes only.
    private func rebuild(document: ARFenceCore.Document, dirtyKeys: Set<ARFenceCore.SegmentKey>, rebuildPosts: Bool) {
        guard let arView else { return }
        debugRecorder.record("rebuild", ["dirty": dirtyKeys.count, "posts": rebuildPosts, "segmentAnchors": segmentAnchors.count])
        clearPanelHighlight()
        adjustingGateId = nil
        gateAdjustmentPreview = nil

        if rebuildPosts {
            for anchor in postAnchors.values {
                Array(anchor.children).forEach { $0.removeFromParent() }
            }
            refreshKitPosts()
        }
        let validKeys = Set(document.segmentRunIndexes.keys)
        for key in dirtyKeys {
            removeSegmentAnchor(for: key)
            guard validKeys.contains(key) else { continue }
            installRebuiltRunAnchor(from: key.startPostId, to: key.endPostId, in: arView, document: document)
        }

        refreshGatePlacementAvailability()
    }

    private func installRebuiltRunAnchor(from startPostId: UUID, to endPostId: UUID, in arView: ARView, document: ARFenceCore.Document) {
        guard let anchor = rebuildRunAnchor(from: startPostId, to: endPostId, document: document) else { return }
        arView.scene.addAnchor(anchor)
        installSegmentAnchor(anchor, for: ARFenceCore.SegmentKey(startPostId: startPostId, endPostId: endPostId))
    }

    private func rebuildRunAnchor(from startPostId: UUID, to endPostId: UUID, document: ARFenceCore.Document) -> AnchorEntity? {
        let key = ARFenceCore.SegmentKey(startPostId: startPostId, endPostId: endPostId)
        if let gate = document.gate(on: key), let context = gateRunContext(for: gate.spec) {
            return rebuildGateRunAnchor(context: context, spec: gate.spec, document: document)
        }
        guard let startAnchor = postAnchors[startPostId],
              let endAnchor = postAnchors[endPostId] else { return nil }
        return sceneBuilder(for: key, in: document).setupFenceRun(
            from: startAnchor,
            to: endAnchor,
            startPostId: startPostId,
            endPostId: endPostId,
        ).anchor
    }

    private func forEachModelEntity(in root: Entity, action: (ModelEntity) -> Void) {
        if let model = root as? ModelEntity, root.components[ModelComponent.self] != nil {
            action(model)
        }
        for child in root.children {
            forEachModelEntity(in: child, action: action)
        }
    }
    
    deinit {
        debugRecorder.record("vm.deinit")
#if DEBUG
        print("ARFenceViewModel.deinit()")
#endif
    }
}
