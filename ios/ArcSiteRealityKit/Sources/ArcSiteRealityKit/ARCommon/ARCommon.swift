//
//  ARCommon.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/2/13.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import ARKit
import Photos
import SwiftUI

@objc enum DeviceMemoryTier: Int {
    case veryLow, low, mid, high
}

@objc class ARCommon: NSObject {
    static let arFenceEpsilon: Float = 1e-4
    static let arFenceNormalizationEpsilon: Float = 1e-6
    static let arFenceLengthSquaredEpsilon: Float = 1e-8

    private static let mixpanelEventEnvironmentLock = NSLock()
    private static var mixpanelEventEnvironments = [String: [String: Any]]()
    private static var mixpanelEventEnvironmentOrder = [String]()

    @objc static var memoryTier: DeviceMemoryTier {
        let memoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1024 / 1024 / 1024
        if memoryGB < 2.5 { return .veryLow }
        if memoryGB < 3.5 { return .low }
        if memoryGB < 5.5 { return .mid }
        return .high
    }
    
    @objc static var isWorldTrackingSupported: Bool {
        ARWorldTrackingConfiguration.isSupported
    }
    
    @objc static var isLiDARSupported: Bool {
        ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    }
    
    @objc static func registerMixpanelEventEnvironment(_ identifier: String, parameters: [String: Any]) {
        mixpanelEventEnvironmentLock.lock()
        defer { mixpanelEventEnvironmentLock.unlock() }
        mixpanelEventEnvironmentOrder.removeAll { $0 == identifier }
        mixpanelEventEnvironmentOrder.append(identifier)
        mixpanelEventEnvironments[identifier] = parameters
    }

    @objc static func unregisterMixpanelEventEnvironment(_ identifier: String) {
        mixpanelEventEnvironmentLock.lock()
        defer { mixpanelEventEnvironmentLock.unlock() }
        mixpanelEventEnvironments.removeValue(forKey: identifier)
        mixpanelEventEnvironmentOrder.removeAll { $0 == identifier }
    }

    @objc static func playImpactHaptic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @objc static func unregisterAllMixpanelEventEnvironments() {
        mixpanelEventEnvironmentLock.lock()
        defer { mixpanelEventEnvironmentLock.unlock() }
        mixpanelEventEnvironments.removeAll()
        mixpanelEventEnvironmentOrder.removeAll()
    }

    @objc static func sendMixpanelEvent(
        _ eventName: String,
        parameters: [String: Any]? = nil,
        dispatchQueue: DispatchQueue? = nil,
    ) {
        let parameters = mixpanelEventParameters(merging: parameters)
        let dispatchQueue = dispatchQueue ?? .global(qos: .utility)
        dispatchQueue.async {
            ArcSiteRealityHost.analyticsHandler?(eventName, parameters)
        }
    }

    private static func mixpanelEventParameters(merging parameters: [String: Any]?) -> [String: Any]? {
        mixpanelEventEnvironmentLock.lock()
        var mergedParameters = mixpanelEventEnvironmentOrder.reduce(into: [String: Any]()) { result, identifier in
            guard let environment = mixpanelEventEnvironments[identifier] else { return }
            result.merge(environment) { _, newValue in newValue }
        }
        mixpanelEventEnvironmentLock.unlock()

        if let parameters {
            mergedParameters.merge(parameters) { _, eventValue in eventValue }
        }
        return mergedParameters.isEmpty ? nil : mergedParameters
    }
}

final class ARCommonPhotoLibraryService {
    enum SavingError: Error, Equatable {
        case accessDenied
        case saveFailed
        case missingAssetIdentifier
    }
    
    func save(_ image: UIImage, completion: @escaping (Result<String, Error>) -> Void) {
        save([image]) { result in
            switch result {
            case .success(let identifiers):
                if let identifier = identifiers.first {
                    completion(.success(identifier))
                } else {
                    completion(.failure(SavingError.missingAssetIdentifier))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func save(_ images: [UIImage], completion: @escaping (Result<[String], Error>) -> Void) {
        guard !images.isEmpty else {
            DispatchQueue.main.async {
                completion(.success([]))
            }
            return
        }

        requestAddOnlyAuthorization { isAuthorized in
            guard isAuthorized else {
                DispatchQueue.main.async {
                    completion(.failure(SavingError.accessDenied))
                }
                return
            }

            var placeholders = [PHObjectPlaceholder]()
            PHPhotoLibrary.shared().performChanges {
                placeholders = images.compactMap { image in
                    let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
                    return request.placeholderForCreatedAsset
                }
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    guard success else {
                        completion(.failure(error ?? SavingError.saveFailed))
                        return
                    }

                    let identifiers = placeholders.map(\.localIdentifier)
                    guard identifiers.count == images.count else {
                        completion(.failure(SavingError.missingAssetIdentifier))
                        return
                    }
                    completion(.success(identifiers))
                }
            }
        }
    }

    private func requestAddOnlyAuthorization(completion: @escaping (Bool) -> Void) {
        switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited:
            completion(true)
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                completion(status == .authorized || status == .limited)
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }
}

extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
    
    @ViewBuilder
    func applyIf<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

extension HorizontalAlignment {
    private enum SomeHorizontalCenterAlignment: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat {
            d[HorizontalAlignment.center]
        }
    }

    static let someHorizontalCenter = HorizontalAlignment(SomeHorizontalCenterAlignment.self)
}

extension VerticalAlignment {
    private enum SomeVerticalCenterAlignment: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat {
            d[VerticalAlignment.center]
        }
    }

    static let someVerticalCenter = VerticalAlignment(SomeVerticalCenterAlignment.self)
}

struct ARCommonTooltip: View, DeviceCompatibility {
    let message: String

    var text: some View {
        Text(LocalizedStringKey(message))
            .font(.system(size: 13))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundColor(.white)
            .background(.black.opacity(0.6))
            .cornerRadius(4)
    }

    var body: some View {
        if isPad() {
            HStack(spacing: 0) {
                text
                Image("arcommon-tip-arrow-right", bundle: .arcsiteReality)
            }
        } else {
            VStack(spacing: 0) {
                text
                Image("arcommon-tip-arrow-down", bundle: .arcsiteReality)
            }
        }
    }
}

struct ARCommonFeatureName: View, DeviceCompatibility {
    static let contentHeight: CGFloat = 34

    private static let sideChromeClearance: CGFloat = 112

    let featureName: String
    let topPadding: CGFloat?

    init(featureName: String, topPadding: CGFloat? = nil) {
        self.featureName = featureName
        self.topPadding = topPadding
    }

    var body: some View {
        VStack {
            VStack(spacing: 0) {
                Text(verbatim: "ArcSite")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.75))
                Text(LocalizedStringKey(featureName))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .shadow(color: .black.opacity(0.45), radius: 3, x: 0, y: 1)
            Spacer()
        }
        .padding(.top, topPadding ?? (isPad() ? 16 : 2))
        .padding(.horizontal, Self.sideChromeClearance)
    }
}

struct RoundedCorner: Shape {
    var radius: CGFloat = 0.0
    var corners: UIRectCorner = .allCorners
    
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

extension String {
    var localized: String {
        NSLocalizedString(self, bundle: ArcSiteRealityHost.localizationBundle, comment: "")
    }
}

protocol DeviceCompatibility {
    func isPad() -> Bool
}

extension DeviceCompatibility {
    func isPad() -> Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}

extension UIViewController {
    func runOnMainIfNeeded(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async {
                block()
            }
        }
    }
    
    @objc func presentARKitExpSheet() {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        let isReleasePreviewOn = UserDefaults.standard.bool(forKey: Constants.ARFence.releasePreviewKey)
        sheet.addAction(.init(title: "AR Fence Release Preview: \(isReleasePreviewOn ? "On" : "Off")", style: .default, handler: { [weak self] _ in
            self?.presentARFenceReleasePreviewSheet()
        }))
        sheet.addAction(.init(title: "Reset Tips", style: .default, handler: { _ in
            let userDefaults = UserDefaults.standard
            [
                Constants.ARMeasure.isHelpViewPresentedKey,
                Constants.ARMeasure.isClosePathTipPresentedKey,
                Constants.ARMeasure.isAddAPointTipPresentedKey,
                Constants.ARFence.isAddAPostTipPresentedKey,
                Constants.ARFence.isAddAnotherPostTipPresentedKey,
                Constants.ARFence.isPlaceGateTipPresentedKey,
                Constants.ARFence.isTakePhotoTipPresentedKey,
            ].forEach { userDefaults.set(false, forKey: $0) }
            userDefaults.synchronize()
        }))
        sheet.addAction(.init(title: "Cancel", style: .cancel))
        
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
            popover.permittedArrowDirections = .any
        }
        
        present(sheet, animated: true)
    }

    // Release preview turns the AR Fence diagnostics channel off so an internal build shows what ships.
    private func presentARFenceReleasePreviewSheet() {
        let isOn = UserDefaults.standard.bool(forKey: Constants.ARFence.releasePreviewKey)
        let sheet = UIAlertController(
            title: "AR Fence Release Preview",
            message: "Hides the debug controls and the diagnostics-only section edits. Applies the next time AR Fence opens.",
            preferredStyle: .actionSheet,
        )
        for (title, value) in [("On", true), ("Off", false)] {
            sheet.addAction(.init(title: value == isOn ? "✓ \(title)" : title, style: .default, handler: { _ in
                UserDefaults.standard.set(value, forKey: Constants.ARFence.releasePreviewKey)
            }))
        }
        sheet.addAction(.init(title: "Cancel", style: .cancel))

        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
            popover.permittedArrowDirections = .any
        }

        present(sheet, animated: true)
    }
}

extension UIImage {
    func arCommonTinted(with color: Color) -> UIImage {
        withTintColor(UIColor(color), renderingMode: .alwaysTemplate)
    }
}

struct Constants {
    struct RoomPlan {
        static let fillColorHighlightBrand = Color(red: 1, green: 0.95, blue: 0.92)
        static let fillColorHighlightAction = Color(red: 0.92, green: 0.96, blue: 1)
        static let fillGrayHighlightHighlightTransparency = Color.black.opacity(0.06)
        static let labelColorActionPrimary = Color(red: 0.22, green: 0.54, blue: 0.91)
        static let labelColorActionQuaternary = Color(red: 0.83, green: 0.91, blue: 1)
        static let labelColorBrandPrimary = Color(red: 0.89, green: 0.34, blue: 0.11)
        static let labelGrayPrimary = Color.black.opacity(0.85)
        static let labelGraySecondary = Color.white.opacity(0.55)
        
        static let shouldDisableVoiceInstructionKey = "RoomPlan.shouldDisableVoiceInstruction"
        static let latestCapturedDataKey = "RoomPlan.latestCapturedDataKey"
    }
    
    struct ARMeasure {
        static let colorLabelActionPrimary = Color(red: 0.22, green: 0.54, blue: 0.91)
        static let colorFillHighlightActionLight = Color(red: 0.92, green: 0.96, blue: 1)
        static let colorLabelGrayTransparencySecondary = Color.black.opacity(0.55)
        static let colorLabelGrayTransparencyQuaternary = Color.black.opacity(0.15)
        static let colorFillHighlightGrayTransparencyLight = Color.white.opacity(0.25)
        static let colorFillHighlightGrayOpaqueLight = Color(red: 0.94, green: 0.94, blue: 0.94)
        static let colorLabelGrayOpaqueQuaternary = Color(red: 0.2, green: 0.2, blue: 0.2)
        static let labelGrayPrimary = Color.black.opacity(0.85)
        
        static let isHelpViewPresentedKey = "ARMeasure.isHelpViewPresented"
        static let isClosePathTipPresentedKey = "ARMeasure.isClosePathTipPresented"
        static let isAddAPointTipPresentedKey = "ARMeasure.isAddAPointTipPresentedKey"
    }
    
    struct ARFence {
        static let colorLabelActionPrimary = Color(red: 0.22, green: 0.54, blue: 0.91)
        static let isAddAPostTipPresentedKey = "ARFence.isAddAPostTipPresentedKey"
        static let isAddAnotherPostTipPresentedKey = "ARFence.isAddAnotherPostTipPresentedKey"
        static let isPlaceGateTipPresentedKey = "ARFence.isPlaceGateTipPresentedKey"
        static let isTakePhotoTipPresentedKey = "ARFence.isTakePhotoTipPresentedKey"
        static let releasePreviewKey = "ARFence.releasePreviewKey"
    }
}
