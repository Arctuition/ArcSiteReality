//
//  ARFenceView.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/3/16.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import ARKit
import RealityKit
import SwiftUI

private struct ARFenceControlFramesKey: PreferenceKey {
    static var defaultValue = [CGRect]()

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value += nextValue()
    }
}

private extension View {
    // Reports the control's screen frame so the post-drag long press can avoid it; SwiftUI buttons are not UIViews, so hit-testing cannot tell them apart.
    func reportsFenceControlFrame() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: ARFenceControlFramesKey.self, value: [proxy.frame(in: .global)])
        })
    }

    // Floats over the view and takes no room, so a tip never pushes the buttons apart.
    func floatingAbove<Content: View>(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) -> some View {
        let content = content()
        return overlay(alignment: .top) {
            content
                .fixedSize()
                .alignmentGuide(.top) { $0[.bottom] + spacing }
        }
    }
}

struct ARFenceView: View, DeviceCompatibility {
    struct IconButton: View {
        @Binding var disabled: Bool
        let iconName: String
        let backgroundColor: Color
        let font: Font
        let action: () -> Void
        
        var body: some View {
            Button(action: action) {
                ZStack {
                    Rectangle()
                        .fill(backgroundColor)
                        .background(.ultraThinMaterial)
                    
                    let enabledColor = Constants.ARMeasure.colorLabelGrayTransparencySecondary
                    let disabledColor = Constants.ARMeasure.colorLabelGrayTransparencyQuaternary
                    if UIImage(systemName: iconName) != nil {
                        Image(systemName: iconName)
                            .foregroundColor(disabled ? disabledColor : enabledColor)
                            .font(font)
                    } else if let image = ARModuleResources.image(named: iconName) {
                        if let disabledImage = ARModuleResources.image(named: iconName + "-disabled") {
                            Image(uiImage: disabled ? disabledImage : image)
                        } else {
                            Image(uiImage: disabled ? image.arCommonTinted(with: disabledColor) : image)
                        }
                    }
                }
            }
            .disabled(disabled)
            .reportsFenceControlFrame()
        }
    }
    
    struct DebugControls: View {
        @ObservedObject var viewModel: ARFenceViewModel

        var body: some View {
            IconButton(
                disabled: .constant(false),
                iconName: "ladybug",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                font: .body,
            ) {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let data = try? encoder.encode(viewModel.outputData) {
                    UIPasteboard.general.string = String(data: data, encoding: .utf8)
                }
                viewModel.exportDebugLog()
            }
            .frame(width: 44, height: 44)
            .cornerRadius(8)
            // Long press = full export ignoring the dedup manifest, for recovering a lost transfer.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    viewModel.exportDebugLog(includingExported: true)
                }
            )

            DebugSceneInfoView(counts: viewModel.debugSceneCounts, arView: viewModel.arView)
        }
    }

    struct DebugSceneInfoView: View {
        let counts: ARFenceViewModel.DebugSceneCounts
        let arView: ARView?
        @State private var hasReceivedMemoryWarning = false

        private func toggleARDebugStatistics() {
            guard let arView else { return }
            if arView.debugOptions.contains(.showStatistics) {
                arView.debugOptions.remove(.showStatistics)
            } else {
                arView.debugOptions.insert(.showStatistics)
            }
        }

        @ViewBuilder
        private func row(_ title: String, _ value: Int) -> some View {
            HStack(spacing: 1) {
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(value)")
                    .frame(width: 12, alignment: .trailing)
            }
        }

        var body: some View {
            Button(action: toggleARDebugStatistics) {
                VStack(alignment: .leading, spacing: 1) {
                    row("Panel", counts.panels)
                    row("Post", counts.posts)
                    row("Gate", counts.gates)
                }
                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 3)
                .frame(width: 44, height: 44, alignment: .center)
                .background(
                    Rectangle()
                        .fill(hasReceivedMemoryWarning ? .yellow.opacity(0.25) : .black.opacity(0.25))
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .reportsFenceControlFrame()
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                hasReceivedMemoryWarning = true
            }
        }
    }
    
    // The style, size and gate picker. With a kit: the app's styles, or only the gate when it gave none.
    struct FenceSettings: View {
        @ObservedObject var viewModel: ARFenceViewModel
        var bottomInset: CGFloat = 0

        var body: some View {
            let kit = viewModel.kit.kit
            if let selection = viewModel.styleSelection, let pictures = viewModel.kitStyles?.pictures {
                ARFenceKitStylePanel(
                    selection: selection,
                    pictures: pictures,
                    gates: kit.gates,
                    selectedGateIndex: viewModel.selectedKitGateIndex,
                    isBusy: viewModel.isMakingKit,
                    bottomInset: bottomInset,
                    onConfirm: viewModel.confirmKitSettings(_:gateIndex:),
                )
            } else {
                ARFenceKitGatePanel(gates: kit.gates, selectedIndex: viewModel.selectedKitGateIndex) { index in
                    if viewModel.confirmKitGate(at: index) {
                        viewModel.isFenceSelectionPanelPresented.toggle()
                    }
                }
            }
        }
    }

    struct TopLeft: View, DeviceCompatibility {
        @ObservedObject var viewModel: ARFenceViewModel
        @State private var isDiscardScansActionSheetPresented = false
        
        private var fenceSettingsHeight: CGFloat {
            viewModel.styleSelection == nil ? ARFenceKitGatePanel.height : 640
        }

        var topLeftIconName: String {
            switch viewModel.stage {
            case .setupPost: "xmark"
            case .setupGate: "chevron.backward"
            case .adjustGate: "chevron.backward"
            }
        }
        
        var body: some View {
            HStack() {
                VStack(spacing: 16) {
                    if viewModel.stage != .adjustGate {
                        IconButton(
                            disabled: .constant(false),
                            iconName: topLeftIconName,
                            backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                            font: .body,
                        ) {
                            switch viewModel.stage {
                            case .setupPost:
                                if viewModel.hasDiscardableScans {
                                    isDiscardScansActionSheetPresented = true
                                } else {
                                    viewModel.cancelAction()
                                }
                            case .setupGate:
                                viewModel.stage = .setupPost
                            case .adjustGate:
                                break
                            }
                        }
                        .frame(width: 44, height: 44)
                        .cornerRadius(8)
                        .actionSheet(isPresented: $isDiscardScansActionSheetPresented) {
                            ActionSheet(
                                title: Text("Do you want to discard all scans and exit?"),
                                message: Text("Data of all scans will be deleted; You cannot undo this action."),
                                buttons: [
                                    .destructive(Text("Discard"), action: viewModel.cancelAction),
                                    .cancel(Text("No")),
                                ]
                            )
                        }
                    }
                    
                    if viewModel.stage == .setupPost, viewModel.offersGates || viewModel.styleSelection != nil {
                        IconButton(
                            disabled: .constant(false),
                            iconName: "slider.horizontal.3",
                            backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                            font: .body,
                        ) {
                            withAnimation {
                                viewModel.isFenceSelectionPanelPresented.toggle()
                            }
                        }
                        .frame(width: 44, height: 44)
                        .cornerRadius(8)
                        .applyIf(isPad()) {
                            $0.popover(isPresented: $viewModel.isFenceSelectionPanelPresented) {
                                FenceSettings(viewModel: viewModel)
                                .frame(width: viewModel.styleSelection == nil ? 360 : 420, height: fenceSettingsHeight)
                                .cornerRadius(8)
                            }
                        }
                    }
                    
                    if viewModel.stage == .setupPost, viewModel.lookTuner != nil {
                        IconButton(
                            disabled: .constant(false),
                            iconName: "sun.max",
                            backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                            font: .body,
                        ) {
                            withAnimation {
                                viewModel.isLookPanelPresented.toggle()
                            }
                        }
                        .frame(width: 44, height: 44)
                        .cornerRadius(8)
                        .accessibilityLabel(Text("Tune the look"))
                    }

                    if viewModel.isDiagnosticsEnabled {
                        DebugControls(viewModel: viewModel)
                    }
                    
                    Spacer()
                }
                
                Spacer()
            }
            .padding(.leading, 16)
            .padding(.top, isPad() ? 16 : 2)
        }
    }
    
    struct Main: View, DeviceCompatibility {
        let sceneReconstructionEnabled = false
        @ObservedObject var viewModel: ARFenceViewModel
        let onOpenPhoto: (ARFenceViewModel.TakePhoto) -> Void
        @State private var isMoreMenuPresented = false

        private enum TipTarget: Equatable {
            case addPost
            case addAnotherPost
            case placeGate

            var message: String {
                switch self {
                case .addPost:
                    "Add a Post"
                case .addAnotherPost:
                    "Add a Corner or End Post"
                case .placeGate:
                    "Place a Gate"
                }
            }

            var defaultsKey: String {
                switch self {
                case .addPost:
                    Constants.ARFence.isAddAPostTipPresentedKey
                case .addAnotherPost:
                    Constants.ARFence.isAddAnotherPostTipPresentedKey
                case .placeGate:
                    Constants.ARFence.isPlaceGateTipPresentedKey
                }
            }
        }
        
        var addPointButtonDisabled: Bool {
            switch viewModel.stage {
            case .setupPost:
                !viewModel.canPlacePost
            case .setupGate:
                !viewModel.canPlaceGate
            case .adjustGate:
                true
            }
        }
        
        var addPointButton: some View {
            IconButton(
                disabled: .constant(addPointButtonDisabled),
                iconName: "plus",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayOpaqueLight,
                font: .system(size: 36, weight: .bold),
                action: viewModel.onPlacePost,
            )
            .frame(width: 72, height: 72)
            .clipShape(Circle())
        }

        private var activeTip: TipTarget? {
            guard viewModel.stage == .setupPost else { return nil }
            switch viewModel.currentPathPostOperations.count {
            case 0:
                return viewModel.isAddAPostTipPresented ? nil : .addPost
            case 1:
                return viewModel.isAddAnotherPostTipPresented ? nil : .addAnotherPost
            case 2:
                return canStartGatePlacement && !viewModel.isPlaceGateTipPresented ? .placeGate : nil
            default:
                return nil
            }
        }

        private var addPostTipTarget: TipTarget? {
            switch activeTip {
            case .addPost, .addAnotherPost:
                activeTip
            default:
                nil
            }
        }

        @ViewBuilder
        private func tipView(for target: TipTarget) -> some View {
            ARCommonTooltip(message: target.message)
                .onAppear {
                    viewModel.rememberTip(target.defaultsKey)
                }
        }

        @ViewBuilder
        private func buttonWithTip<ButtonContent: View>(
            _ target: TipTarget?,
            @ViewBuilder button: () -> ButtonContent,
        ) -> some View {
            if isPad() {
                HStack {
                    if let target {
                        tipView(for: target)
                    }

                    button()
                        .alignmentGuide(.someHorizontalCenter) { d in
                            d[HorizontalAlignment.center]
                        }
                }
            } else {
                button().floatingAbove {
                    if let target {
                        tipView(for: target)
                    }
                }
            }
        }

        var addPostButton: some View {
            buttonWithTip(addPostTipTarget) {
                addPointButton
            }
        }
        
        var canStartGatePlacement: Bool {
            viewModel.hasFencePanels && viewModel.offersGates
        }
        
        var gateIconButton: some View {
            IconButton(
                disabled: .constant(!canStartGatePlacement),
                iconName: "fence-gate-button",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                font: .body,
            ) {
                viewModel.markPlaceGateTipPresented()
                viewModel.stage = .setupGate
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
        }

        @ViewBuilder
        var gateButton: some View {
            if viewModel.offersGates {
                buttonWithTip(activeTip == .placeGate ? .placeGate : nil) {
                    gateIconButton
                }
            } else {
                Color.clear.frame(width: 48, height: 48)
            }
        }
        
        var canStartNewRun: Bool {
            viewModel.currentPathPostOperations.count >= 2
        }

        var canToggleSceneReconstruction: Bool {
            sceneReconstructionEnabled && ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        }
        
        var moreButtonDisabled: Bool {
            !(canStartNewRun || viewModel.canClosePath || canToggleSceneReconstruction)
        }
        
        var moreButton: some View {
            IconButton(
                disabled: .constant(moreButtonDisabled),
                iconName: "ellipsis",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                font: .body,
            ) {
                isMoreMenuPresented.toggle()
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
            .confirmationDialog("", isPresented: $isMoreMenuPresented, titleVisibility: .hidden) {
                if canStartNewRun {
                    Button("Start a New Fence Run", action: viewModel.startNewRun)
                }
                if viewModel.canClosePath {
                    Button("Close Path", action: viewModel.closePath)
                }
                if canToggleSceneReconstruction {
                    Button(
                        viewModel.isSceneReconstructionEnabled ? "Perspective Disabled" : "Perspective Enabled",
                        action: viewModel.toggleSceneReconstruction,
                    )
                }
                Button("Cancel", role: .cancel) { }
            }
        }
        
        var undoButton: some View {
            IconButton(
                disabled: .constant(viewModel.operations.isEmpty),
                iconName: "arrow.uturn.backward",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                font: .body,
                action: viewModel.undo,
            )
            .frame(width: 48, height: 48)
            .clipShape(Circle())
        }

        var body: some View {
            if isPad() {
                HStack {
                    Spacer()
                    VStack(alignment: .someHorizontalCenter, spacing: 32) {
                        switch viewModel.stage {
                        case .setupPost:
                            Color.clear.frame(width: 48, height: 48)
                            moreButton
                            addPostButton
                            gateButton
                            undoButton
                        case .setupGate:
                            addPointButton
                        case .adjustGate:
                            EmptyView()
                        }
                    }
                }
                .padding(.trailing, 37)
            } else {
                VStack() {
                    Spacer()
                    HStack(spacing: 0) {
                        switch viewModel.stage {
                        case .setupPost:
                            undoButton
                            Spacer(minLength: 0)
                            moreButton
                            Spacer(minLength: 0)
                            addPostButton
                            Spacer(minLength: 0)
                            gateButton
                            Spacer(minLength: 0)
                            if viewModel.offersPhotos {
                                Snapshot(viewModel: viewModel, onOpenPhoto: onOpenPhoto)
                            } else {
                                Color.clear.frame(width: 48, height: 48)
                            }
                        case .setupGate:
                            addPointButton
                        case .adjustGate:
                            EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }
    
    struct Finish: View, DeviceCompatibility {
        @ObservedObject var viewModel: ARFenceViewModel
        
        var body: some View {
            HStack {
                Spacer()
                VStack {
                    Button(action: viewModel.finishAction) {
                        HStack(spacing: 4) {
                            Text("Finish")
                                .font(.system(size: 17))
                                .foregroundColor(Constants.ARMeasure.colorLabelGrayOpaqueQuaternary)
                                .applyIf(isPad()) {
                                    $0.frame(width: 104)
                                }
                            
                            Image(systemName: "checkmark")
                                .foregroundColor(Constants.ARMeasure.colorLabelGrayOpaqueQuaternary)
                        }
                    }
                    .frame(height: 44)
                    .padding(.horizontal, 16)
                    .reportsFenceControlFrame()
                    .background {
                        Rectangle()
                            .fill(Constants.ARMeasure.colorFillHighlightGrayOpaqueLight)
                            .background(.ultraThinMaterial)
                            .cornerRadius(8)
                    }
                    Spacer()
                }
            }
            .padding(.top, isPad() ? 16 : 2)
            .padding(.trailing, 16)
        }
    }
    
    struct GateAdjustment: View, DeviceCompatibility {
        @ObservedObject var viewModel: ARFenceViewModel

        var slider: some View {
            Slider(
                value: Binding(
                    get: {
                        viewModel.gateAdjustmentSliderValue
                    },
                    set: { value in
                        viewModel.updateAdjustingGateSliderValue(value)
                    },
                ),
                in: viewModel.gateAdjustmentRange,
            )
            .disabled(!viewModel.isGateAdjustmentSliderEnabled)
            .accentColor(Constants.ARFence.colorLabelActionPrimary)
            .frame(height: 44)
        }

        var instructionText: some View {
            Text("Move the slider to adjust the position of the gate.")
                .font(.system(size: isPad() ? 20 : 15, weight: .regular))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }

        var distanceText: some View {
            HStack(spacing: 16) {
                Text(viewModel.gateAdjustmentLeftDistanceText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(viewModel.gateAdjustmentRightDistanceText)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: isPad() ? 20 : 15, weight: .regular))
            .foregroundColor(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }

        var adjustmentControls: some View {
            VStack(spacing: isPad() ? 16 : 12) {
                instructionText

                slider
                    .padding(.horizontal, isPad() ? 48 : 20)

                distanceText
                    .padding(.horizontal, isPad() ? 48 : 20)
            }
            .padding(.top, isPad() ? 24 : 18)
            .padding(.bottom, isPad() ? 24 : 18)
        }

        var okButton: some View {
            Button(action: viewModel.confirmAction) {
                Text("OK")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundColor(.white)
                    .frame(width: isPad() ? 128 : 96, height: isPad() ? 52 : 44)
                    .background {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Constants.ARFence.colorLabelActionPrimary)
                    }
            }
            .buttonStyle(.plain)
        }

        var adjustmentPanel: some View {
            HStack(spacing: 0) {
                adjustmentControls
                    .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(.white.opacity(0.08))
                    .frame(width: 1, height: isPad() ? 140 : 112)

                okButton
                    .frame(width: isPad() ? 160 : 120)
            }
            .fixedSize(horizontal: false, vertical: true)
            .background {
                RoundedRectangle(cornerRadius: isPad() ? 30 : 24, style: .continuous)
                    .fill(Color.black.opacity(0.72))
                    .overlay {
                        RoundedRectangle(cornerRadius: isPad() ? 30 : 24, style: .continuous)
                            .stroke(Constants.ARFence.colorLabelActionPrimary.opacity(0.45), lineWidth: 2)
                    }
            }
        }

        var body: some View {
            GeometryReader { p in
                let horizontalPadding: CGFloat = isPad() ? 64 : 16
                let maxPanelWidth: CGFloat = isPad() ? 760 : .infinity
                let panelWidth = min(p.size.width - horizontalPadding * 2, maxPanelWidth)

                VStack {
                    Spacer()
                    adjustmentPanel
                        .frame(width: panelWidth)
                        .padding(.bottom, isPad() ? 32 : 24)
                }
                .frame(width: p.size.width, height: p.size.height, alignment: .center)
            }
        }
    }

    struct PhotoPreviewPanel: View {
        @ObservedObject var viewModel: ARFenceViewModel
        let onOpenPhoto: (ARFenceViewModel.TakePhoto) -> Void

        var body: some View {
            ARFencePhotoPreviewPanel(
                photos: viewModel.photoOperations,
                onDeletePhoto: { viewModel.deletePhoto($0) },
                onSavePhoto: { viewModel.savePhoto($0) },
                onSharePhoto: { photo, sourceRect in viewModel.sharePhoto(photo, sourceRect: sourceRect) },
                onSaveAllPhotos: viewModel.saveAllPhotos,
                onSharePhotos: { sourceRect in viewModel.shareAllPhotos(sourceRect: sourceRect) },
                onOpenPhoto: onOpenPhoto,
            )
        }
    }
    
    struct Snapshot: View, DeviceCompatibility {
        @ObservedObject var viewModel: ARFenceViewModel
        let onOpenPhoto: (ARFenceViewModel.TakePhoto) -> Void

        private var isTakePhotoTipActive: Bool {
            !viewModel.isTakePhotoTipPresented &&
                (
                    viewModel.currentPathPostOperations.count >= 3 ||
                    viewModel.shouldPresentTakePhotoTipAfterGateAdjustment
                )
        }

        private var takePhotoTip: some View {
            ARCommonTooltip(message: "Take Photo")
                .onAppear {
                    viewModel.rememberTip(Constants.ARFence.isTakePhotoTipPresentedKey)
                }
        }
        
        var snapshotButton: some View {
            IconButton(
                disabled: .constant(false),
                iconName: "camera",
                backgroundColor: Constants.ARMeasure.colorFillHighlightGrayTransparencyLight,
                font: .body,
            ) {
                viewModel.markTakePhotoTipPresented()
                if viewModel.isLocationPhotoEnabled {
                    viewModel.takeSnapshot()
                } else {
                    viewModel.isPlanAlertPresented.toggle()
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(Circle())
        }

        @ViewBuilder
        private var latestPhoto: some View {
            let photos = viewModel.photoOperations
            if let takePhoto = photos.last {
                Button {
                    withAnimation {
                        viewModel.isFenceSelectionPanelPresented = false
                        viewModel.isPhotoPreviewPanelPresented = true
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Rectangle()
                            .foregroundColor(.clear)
                            .frame(width: 54, height: 36)
                            .reportsFenceControlFrame()
                            .background(
                                Image(uiImage: takePhoto.image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 54, height: 36)
                            )
                            .cornerRadius(4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .inset(by: 0.75)
                                    .stroke(.white, lineWidth: 1.5)
                            )
                        
                        Text("\(photos.count)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(minWidth: 22)
                            .frame(height: 22)
                            .background(.black.opacity(0.3))
                            .cornerRadius(4)
                            .offset(x: -4, y:-3)
                    }
                }
                .buttonStyle(.plain)
                .applyIf(isPad()) {
                    $0.popover(isPresented: $viewModel.isPhotoPreviewPanelPresented) {
                        PhotoPreviewPanel(viewModel: viewModel) { photo in
                            viewModel.isPhotoPreviewPanelPresented = false
                            onOpenPhoto(photo)
                        }
                            .frame(width: 420, height: 520)
                            .cornerRadius(8)
                    }
                }
            }
        }

        // On iPhone the last of the buttons in Main; on iPad in the corner on its own.
        var body: some View {
            if isPad() {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Spacer()
                        latestPhoto
                        if isTakePhotoTipActive {
                            takePhotoTip
                        }
                        snapshotButton
                    }
                }
                .padding(.trailing, 49)
                .padding(.bottom, 55)
            } else {
                snapshotButton.floatingAbove(spacing: 12) {
                    VStack(spacing: 12) {
                        latestPhoto
                        if isTakePhotoTipActive {
                            takePhotoTip
                        }
                    }
                }
            }
        }
    }
    
    struct MessageView: View, DeviceCompatibility {
        let content: String
        let minWidth: CGFloat?
        
        init(content: String, minWidth: CGFloat? = nil) {
            self.content = content
            self.minWidth = minWidth
        }
        
        var body: some View {
            VStack {
                Text(LocalizedStringKey(content))
                    .font(.system(size: 17, weight: .medium))
                    .padding(16)
                    .applyIf(minWidth != nil) {
                        $0.frame(minWidth: minWidth)
                    }
                    .foregroundColor(.white.opacity(0.59))
                    .background(.black.opacity(0.4))
                    .cornerRadius(14)
                Spacer()
            }
            .padding(.top, isPad() ? 16 + ARCommonFeatureName.contentHeight + 8 : 60)
        }
    }
    
    @ObservedObject var viewModel: ARFenceViewModel
    @State private var enlargedPhoto: ARFenceViewModel.TakePhoto?

    private func fenceSettingsHeight(in size: CGSize) -> CGFloat {
        if viewModel.styleSelection != nil {
            return size.height * (size.width > size.height ? 0.92 : 0.8)
        }
        return ARFenceKitGatePanel.height
    }
    
    var body: some View {
        GeometryReader { p in
            ZStack {
                ARCommonFeatureName(featureName: "AR Fence")

                switch viewModel.stage {
                case .setupPost:
                    if let setupPostDistanceText = viewModel.setupPostDistanceText {
                        MessageView(content: setupPostDistanceText, minWidth: 104)
                    }
                    TopLeft(viewModel: viewModel)
                    if let lookTuner = viewModel.lookTuner, viewModel.isLookPanelPresented {
                        // In place of the buttons at the bottom, with nothing over the camera.
                        ARFenceLookPanel(tuner: lookTuner, kit: viewModel.kit.kit, bottomInset: p.safeAreaInsets.bottom) {
                            withAnimation {
                                viewModel.isLookPanelPresented = false
                            }
                        }
                        .frame(maxWidth: 560)
                        .frame(height: (p.size.height + p.safeAreaInsets.top + p.safeAreaInsets.bottom) * 0.45)
                        .cornerRadius(10, corners: [.topLeft, .topRight])
                        .reportsFenceControlFrame()
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .ignoresSafeArea(edges: .bottom)
                        .transition(.move(edge: .bottom))
                    } else {
                        Main(viewModel: viewModel) { enlargedPhoto = $0 }
                    }
                    Finish(viewModel: viewModel)
                    if isPad(), !viewModel.isLookPanelPresented, viewModel.offersPhotos {
                        Snapshot(viewModel: viewModel) { enlargedPhoto = $0 }
                    }
                    
                    if viewModel.isFenceSelectionPanelPresented {
                        if isPad() {
                            Color.black.opacity(0.3)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation {
                                        viewModel.isFenceSelectionPanelPresented.toggle()
                                    }
                                }
                        } else {
                            ZStack {
                                Color.black.opacity(0.3)
                                    .ignoresSafeArea()
                                    .onTapGesture {
                                        withAnimation {
                                            viewModel.isFenceSelectionPanelPresented.toggle()
                                        }
                                    }
                                
                                GeometryReader { p in
                                    VStack{
                                        Spacer()
                                        FenceSettings(viewModel: viewModel, bottomInset: p.safeAreaInsets.bottom)
                                        .frame(height: fenceSettingsHeight(in: p.size) + p.safeAreaInsets.bottom)
                                        .cornerRadius(10, corners: [.topLeft, .topRight])
                                    }
                                    .ignoresSafeArea(edges: .bottom)
                                }
                            }
                            .animation(.easeInOut, value: viewModel.isFenceSelectionPanelPresented)
                        }
                    }

                    if viewModel.isPhotoPreviewPanelPresented && !isPad() {
                        ZStack {
                            Color.black.opacity(0.3)
                                .ignoresSafeArea()
                                .onTapGesture {
                                    withAnimation {
                                        viewModel.isPhotoPreviewPanelPresented = false
                                    }
                                }

                            PhotoPreviewPanel(viewModel: viewModel) { photo in
                                enlargedPhoto = photo
                            }
                        }
                        .animation(.easeInOut, value: viewModel.isPhotoPreviewPanelPresented)
                    }
                case .setupGate:
                    TopLeft(viewModel: viewModel)
                    Main(viewModel: viewModel) { enlargedPhoto = $0 }
                    MessageView(content: "Place the gate")
                case .adjustGate:
                    GateAdjustment(viewModel: viewModel)
                }
            }
            .overlay { // snapshot
                if let image = viewModel.snapshotImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: UIScreen.main.bounds.width, height: UIScreen.main.bounds.height)
                        .ignoresSafeArea()
                        .scaleEffect(viewModel.isAnimatingSnapshot ? 0.2 : 1.0, anchor: .bottomTrailing)
                        .opacity(viewModel.isAnimatingSnapshot ? 0 : 1)
                        .animation(.easeInOut(duration: 0.25), value: viewModel.isAnimatingSnapshot)
                }

                Color.white
                    .opacity(viewModel.flashOpacity)
                    .ignoresSafeArea()
            }
            .overlay {
                if enlargedPhoto != nil {
                    ARFencePhotoEnlargedView(
                        photos: viewModel.photoOperations,
                        selectedPhoto: $enlargedPhoto,
                        onDeletePhoto: { viewModel.deletePhoto($0) },
                        onSavePhoto: { viewModel.savePhoto($0) },
                        onSharePhoto: { photo, sourceRect in viewModel.sharePhoto(photo, sourceRect: sourceRect) },
                    )
                    .transition(.opacity)
                }
            }
            .alert("Finish AR Session", isPresented: $viewModel.isFinishAlertPresented) {
                Button("Cancel", role: .cancel) { }
                Button("Finish", action: viewModel.finishIgnoringSingleOpenPost)
            } message: {
                Text("A fence run requires at least 2 posts. The single open post won't be included when finishing.")
            }
            .alert("Finish AR Session", isPresented: $viewModel.isFinishConfirmationAlertPresented) {
                Button("Cancel", role: .cancel) { }
                Button("Finish", role: .destructive, action: viewModel.finishConfirmed)
            } message: {
                Text("Finishing will discard this AR scene. Take any needed screenshots first.")
            }
            .alert(
                viewModel.pendingRestyleHasNoGates ? LocalizedStringKey("This style has no gates") : LocalizedStringKey("Some gates are too wide"),
                isPresented: $viewModel.isGateWidthRemovalConfirmationPresented,
            ) {
                Button("Cancel", role: .cancel, action: viewModel.cancelPendingFenceSettingsChange)
                Button("Continue", role: .destructive, action: viewModel.confirmPendingFenceSettingsChangeRemovingIncompatibleGates)
            } message: {
                Text(viewModel.pendingRestyleHasNoGates
                    ? LocalizedStringKey("Continuing will remove the gates from the AR scene.")
                    : LocalizedStringKey("The new gate width is wider than one or more fence sections that already contain a gate. Continuing will remove those gates from the AR scene."))
            }
            .alert("Some gates are too wide", isPresented: $viewModel.isPostMoveGateRemovalConfirmationPresented) {
                Button("Cancel", role: .cancel, action: viewModel.cancelPendingPostMove)
                Button("Continue", role: .destructive, action: viewModel.confirmPendingPostMoveRemovingGates)
            } message: {
                Text("Moving this post leaves too little room for one or more gates on the connected sections. Continuing will remove those gates from the AR scene.")
            }
            .confirmationDialog("Fence Section", isPresented: $viewModel.isSegmentMenuPresented, titleVisibility: .visible) {
                if let context = viewModel.segmentMenuContext {
                    if !context.isOnClosedRun, context.gate == nil {
                        Button(context.override?.facingFlipped == true ? "Unflip Facing" : "Flip Facing") {
                            viewModel.toggleSegmentFacing()
                        }
                    }
                    if context.override != nil {
                        Button("Reset Section Overrides") { viewModel.resetSegmentOverride() }
                    }
                    if let gate = context.gate {
                        let kitGates = viewModel.kit.kit.gates
                        ForEach(kitGates.indices, id: \.self) { index in
                            Button("Gate Width \(kitGates[index].title)") { viewModel.setKitGate(kitGates[index]) }
                        }
                        Button("Flip Hinge Side") { viewModel.toggleGateHinge() }
                        Button(gate.spec.facingFlipped ? "Unflip Swing" : "Flip Swing") { viewModel.toggleGateFacing() }
                    }
                    Button("Delete Section…", role: .destructive) { viewModel.requestDeleteSegmentFromMenu() }
                }
            }
            .alert("Gate is too wide", isPresented: $viewModel.isGateTooWideAlertPresented) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("This fence section is shorter than the selected gate width.")
            }
            .alert("Delete this fence section?", isPresented: $viewModel.isDeleteSegmentConfirmationPresented) {
                Button("Cancel", role: .cancel, action: viewModel.cancelPendingDeleteSegment)
                Button("Delete", role: .destructive, action: viewModel.confirmPendingDeleteSegment)
            } message: {
                Text(viewModel.pendingDeleteSegmentHasGate
                    ? LocalizedStringKey("The section and the gate on it will be removed from the AR scene.")
                    : LocalizedStringKey("The section will be removed from the AR scene."))
                + Text(" ")
                + Text(viewModel.pendingDeleteSegmentRemovesPosts
                    ? LocalizedStringKey("Any post left without a section will also be removed.")
                    : LocalizedStringKey("The fence run will split at this point."))
            }
            .alert("Plan Upgrade Needed", isPresented: $viewModel.isPlanAlertPresented) {
                Button("Got It", role: .cancel) { }
            } message: {
                Text("To take location based photos, please upgrade to Draw Pro plan or above.")
            }
            .onPreferenceChange(ARFenceControlFramesKey.self) { frames in
                viewModel.controlFrames = frames
            }
        }
    }
}
