//
//  ARFenceViewController.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/3/16.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import ARKit
import Combine
import RealityKit
import SwiftUI
import UIKit

class ARFenceViewController: UIViewController, ARSessionDelegate, UIGestureRecognizerDelegate, DeviceCompatibility {
    let isLocationPhotoEnabled: Bool
    @objc let onConstructDistanceString: ((Double) -> String)
    @objc let onShowToast: ((String) -> Void)
    @objc var onCancel: (() -> Void)?
    @objc var onFinish: ((ARFenceOutputData) -> Void)?
    private let kit: ARFenceKitModels
    // Set before the view loads.
    var kitStyles: ARFenceKitStyles?
    var lookTuner: ARFenceLookTuner?
    
    init(
        kit: ARFenceKitModels,
        isLocationPhotoEnabled: Bool,
        onConstructDistanceString: @escaping ((Double) -> String),
        onShowToast: @escaping ((String) -> Void),
    ) {
        self.kit = kit
        self.isLocationPhotoEnabled = isLocationPhotoEnabled
        self.onConstructDistanceString = onConstructDistanceString
        self.onShowToast = onShowToast
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Life Cycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupARView()
        setupFenceView()
        bindViewModel()
        // On the root view so touches over the SwiftUI overlay still reach it.
        view.addGestureRecognizer(postDragGestureRecognizer)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        setupARSession()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        arView.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }
    
    deinit {
        /* Last-resort teardown for exits that skip cancel/finish; entities must release before the view dealloc cascade reaches the ARView. */
        if isViewLoaded {
            fenceViewModel.tearDownScene()
        }
#if DEBUG
        print("ARFenceViewController.deinit()")
#endif
    }
    
    // MARK: - Setups
    
    private lazy var arView: ARView = {
        let view = ARView(frame: view.bounds)
        view.environment.lighting.intensityExponent = 2
        view.automaticallyConfigureSession = false
        return view
    }()
    
    private lazy var coachingView: ARCoachingOverlayView = {
        let view = ARCoachingOverlayView()
        view.session = arView.session
        view.goal = .tracking
        return view
    }()
    
    private func setupARView() {
        arView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(arView)
        NSLayoutConstraint.activate([
            arView.topAnchor.constraint(equalTo: view.topAnchor),
            arView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            arView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            arView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        
        coachingView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(coachingView)
        NSLayoutConstraint.activate([
            coachingView.topAnchor.constraint(equalTo: view.topAnchor),
            coachingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            coachingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            coachingView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
    
    private lazy var fenceViewModel = ARFenceViewModel(
        isLocationPhotoEnabled: isLocationPhotoEnabled,
        onCancel: { [weak self] in
            self?.cancelAction()
        },
        onFinish: { [weak self] outputData in
            self?.finishAction(outputData)
        },
        onPlacePost: { [weak self] in
            self?.addMeasurementAnchor()
        },
        onConstructDistanceString: { [weak self] distance -> String in
            return self?.onConstructDistanceString(distance) ?? ""
        },
        onSharePhotos: { [weak self] items, sourceRect in
            self?.presentPhotoShareSheet(with: items, sourceRect: sourceRect)
        },
        onShowToast: { [weak self] message in
            self?.onShowToast(message)
        },
        arView: arView,
        kit: kit,
        kitStyles: kitStyles,
        lookTuner: lookTuner,
    )
    
    private lazy var fenceView = ARFenceView(viewModel: fenceViewModel)
    private lazy var fenceViewHostingController = UIHostingController(rootView: fenceView)

    private func presentPhotoShareSheet(with items: [Any], sourceRect: CGRect? = nil) {
        guard !items.isEmpty else { return }

        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        let presenter = topPresentedViewController()
        if isPad(), let popover = activityVC.popoverPresentationController {
            guard let sourceView = presenter.viewIfLoaded ?? view else { return }
            popover.sourceView = sourceView
            popover.sourceRect = popoverSourceRect(sourceRect, in: sourceView)
            popover.permittedArrowDirections = .any
        }
        presenter.present(activityVC, animated: true)
    }

    private func popoverSourceRect(_ sourceRect: CGRect?, in sourceView: UIView) -> CGRect {
        let fallback = CGRect(
            x: sourceView.bounds.midX,
            y: sourceView.bounds.midY,
            width: 1,
            height: 1,
        )
        guard let sourceRect, sourceRect.width > 0, sourceRect.height > 0 else { return fallback }
        if sourceView.bounds.intersects(sourceRect) {
            return sourceRect
        }

        let convertedRect = sourceView.convert(sourceRect, from: nil)
        return sourceView.bounds.intersects(convertedRect) ? convertedRect : fallback
    }

    private func topPresentedViewController() -> UIViewController {
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        return presenter
    }

    private func setupFenceView() {
        addChild(fenceViewHostingController)
        fenceViewHostingController.view.backgroundColor = .clear
        fenceViewHostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(fenceViewHostingController.view)
        NSLayoutConstraint.activate([
            fenceViewHostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            fenceViewHostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            fenceViewHostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            fenceViewHostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        fenceViewHostingController.didMove(toParent: self)
    }
    
    private var cancellables = Set<AnyCancellable>()
    
    private func bindViewModel() {
        fenceViewModel.$isTakingSnapshot
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] isTakingSnapshot in
                guard let self else { return }
                guard isTakingSnapshot else {
                    updatePreviewReticle()
                    return
                }
                reticleAnchor?.isEnabled = false
                fenceViewModel.updateSetupPostPreview(to: nil)
            }
            .store(in: &cancellables)
    }
    
    private func setupARSession() {
        fenceViewModel.runSession(resetTracking: true)
        arView.session.delegate = self
        coachingView.setActive(true, animated: true)
    }

    // MARK: - Interactions
    
    private func cancelAction() {
        dismiss(animated: true) { [weak self] in
            self?.fenceViewModel.tearDownScene()
            self?.onCancel?()
        }
    }

    private func finishAction(_ outputData: ARFenceOutputData) {
        dismiss(animated: true) { [weak self] in
            self?.fenceViewModel.tearDownScene()
            self?.onFinish?(outputData.rectangularRegularized)
        }
    }
    
    // Off for now: only the long press on a section is ignored; the menu and everything it does are still there.
    private static let opensSegmentMenu = false

    private lazy var postDragGestureRecognizer: UILongPressGestureRecognizer = {
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handlePostDragGesture(_:)))
        gesture.minimumPressDuration = 0.3
        gesture.cancelsTouchesInView = false
        gesture.delegate = self
        return gesture
    }()

    // Engage only over a placed post or panel and never over a SwiftUI control (fence geometry can sit behind a button), so slow presses on buttons are never swallowed.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === postDragGestureRecognizer else { return true }
        let location = touch.location(in: arView)
        guard !fenceViewModel.controlFrames.contains(where: { $0.contains(location) }) else { return false }
        return fenceViewModel.placedPostId(at: location) != nil ||
            (Self.opensSegmentMenu && fenceViewModel.editableSegmentKey(at: location) != nil)
    }

    @objc private func handlePostDragGesture(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: arView)
        switch gesture.state {
        case .began:
            // The finger is stationary at recognition, so the hit test lands where the user pressed.
            if let postId = fenceViewModel.placedPostId(at: location) {
                fenceViewModel.beginPostDrag(postId)
            } else if Self.opensSegmentMenu, let key = fenceViewModel.editableSegmentKey(at: location) {
                fenceViewModel.requestSegmentMenu(key)
            }
        case .changed:
            guard fenceViewModel.draggingPostId != nil,
                  let result = arView.raycast(from: location, allowing: .estimatedPlane, alignment: .horizontal).first else { return }
            let transform = result.worldTransform
            fenceViewModel.updatePostDrag(to: .init(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z))
        case .ended:
            fenceViewModel.endPostDrag()
        case .cancelled, .failed:
            fenceViewModel.cancelPostDrag()
        default:
            break
        }
    }

    private func addMeasurementAnchor() {
        switch fenceViewModel.stage {
        case .setupPost:
            guard let reticleAnchor, reticleAnchor.isEnabled else { return }
            fenceViewModel.placePost(at: reticleAnchor)
        case .setupGate:
            fenceViewModel.placeGate()
        case .adjustGate:
            break
        }
    }
    
    // MARK: - ARSessionDelegate
    
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        updatePreviewReticle()
        fenceViewModel.updatePanelHighlightFromCenterRay()
        fenceViewModel.updateGateAdjustmentSliderFromCamera()
    }
    
    private lazy var reticleModel = ARReticle.createReticleModel()
    private lazy var reticleAnchor: AnchorEntity? = {
        guard let reticleModel else { return nil }
        let anchorEntity = AnchorEntity()
        anchorEntity.addChild(reticleModel)
        arView.scene.addAnchor(anchorEntity)
        return anchorEntity
    }()
    
    private func updatePreviewReticle() {
        guard fenceViewModel.stage == .setupPost, let reticleAnchor else {
            reticleAnchor?.isEnabled = false
            fenceViewModel.updateSetupPostPreview(to: nil)
            return
        }
        
        guard !fenceViewModel.isTakingSnapshot, fenceViewModel.draggingPostId == nil else {
            reticleAnchor.isEnabled = false
            fenceViewModel.updateSetupPostPreview(to: nil)
            return
        }
        
        if let hitEntity = arView.entity(at: arView.center) {
            if fenceViewModel.isSetupPostRaycastBlocked(by: hitEntity) {
                reticleAnchor.isEnabled = false
                fenceViewModel.updateSetupPostPreview(to: nil)
                return
            }
        }
        
        guard let result = arView.raycast(from: arView.center, allowing: .estimatedPlane, alignment: .horizontal).first else {
            reticleAnchor.isEnabled = false
            fenceViewModel.updateSetupPostPreview(to: nil)
            return
        }
        reticleAnchor.isEnabled = true
        reticleAnchor.transform.matrix = result.worldTransform
        fenceViewModel.updateSetupPostPreview(to: reticleAnchor)
    }
    
    func sessionInterruptionEnded(_ session: ARSession) {
        fenceViewModel.recordDebugEvent("session.interruptionEnded")
        setupARSession()
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        fenceViewModel.recordDebugEvent("session.error", ["code": (error as NSError).code])
        if (error as NSError).code == 103 {
            ARCommon.sendMixpanelEvent(ARAppEventARFenceCameraPermissionNotGranted)
        }
    }
}
