//
//  HostSupport.swift
//  ArcSiteRealityKit
//
//  What the AR code used to take from the ArcSite iOS app, provided here so the module builds on its own.
//

import RealityKit
import SwiftUI
import UIKit

// Analytics event names, the same as in the ArcSite iOS app.
let ARAppEventARFenceStart = "AR Fence Start"
let ARAppEventARFenceCameraPermissionNotGranted = "AR Fence Camera Permission Not Granted"
let ARAppEventARFenceConfirmFenceType = "AR Fence Confirm Fence Type"
let ARAppEventARFenceAddPost = "AR Fence Add Post"
let ARAppEventARFenceAddGate = "AR Fence Add Gate"
let ARAppEventARFenceTakeLocationPhoto = "AR Fence Take Location Photo"
let ARAppEventARFenceStartNewRun = "AR Fence Start New Run"
let ARAppEventARFenceUndo = "AR Fence Undo"
let ARAppEventARFenceCloseDiscard = "AR Fence Close/Discard"
let ARAppEventARFenceFinish = "AR Fence Finish"

/// Hooks the host app fills in. Every hook is optional; with none set the module runs silently.
public enum ArcSiteRealityHost {
    /// Receives each analytics event, on a background queue.
    public static var analyticsHandler: ((_ eventName: String, _ parameters: [String: Any]?) -> Void)?
    /// With location photos off, the ArcSite iOS app keeps the photo button and answers a tap with its "Plan Upgrade
    /// Needed" alert. Off by default: the button is simply not shown.
    public static var showsPlanUpgradePrompt = false
    /// Bundle that holds translations for the module's English-keyed strings. Defaults to the app's main bundle.
    public static var localizationBundle: Bundle = .main
}

private final class ARModuleBundleToken {}

extension Bundle {
    /// The module's own resources: asset catalogues and the pictures of the fence kits' masks.
    static let arcsiteReality: Bundle = {
        #if SWIFT_PACKAGE
        return .module
        #else
        // CocoaPods: the podspec packs the resources into ArcSiteRealityKit.bundle inside the pod's framework.
        let host = Bundle(for: ARModuleBundleToken.self)
        if let url = host.url(forResource: "ArcSiteRealityKit", withExtension: "bundle"), let bundle = Bundle(url: url) {
            return bundle
        }
        return host
        #endif
    }()

    /// Where the compiled Metal library can be: beside the resources (Swift package) or in the framework itself (CocoaPods).
    static var arcsiteRealityMetalCandidates: [Bundle] {
        [.arcsiteReality, Bundle(for: ARModuleBundleToken.self), .main]
    }
}

enum ARModuleResources {
    static func image(named name: String) -> UIImage? {
        UIImage(named: name, in: .arcsiteReality, compatibleWith: nil)
    }
}

extension UIColor {
    convenience init(hexInt: Int, alpha: CGFloat = 1.0) {
        let red = CGFloat((hexInt >> 16) & 0xFF) / 255.0
        let green = CGFloat((hexInt >> 8) & 0xFF) / 255.0
        let blue = CGFloat(hexInt & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

/// The placement reticle.
enum ARReticle {
    static func createReticleModel(forReferencePlane: Bool = false) -> ModelEntity? {
        guard let material = createReticleMaterial(forReferencePlane: forReferencePlane) else { return nil }
        let mesh = createReticleMesh(forReferencePlane: forReferencePlane)
        return ModelEntity(mesh: mesh, materials: [material])
    }

    private static func createReticleMesh(forReferencePlane: Bool = false) -> MeshResource {
        let size: Float = forReferencePlane ? 0.36 : 0.18
        return MeshResource.generatePlane(width: size, depth: size)
    }

    private static func createReticleImage(forReferencePlane: Bool) -> UIImage {
        let size = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: size, format: .default())

        return renderer.image { context in
            UIColor.clear.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let cgContext = context.cgContext
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius: CGFloat = 90

            if forReferencePlane {
                UIColor(red: 0.02, green: 0.71, blue: 0.04, alpha: 0.15).setFill()
                let fillRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                )
                cgContext.fillEllipse(in: fillRect)
            }

            UIColor.white.setFill()
            let dotSize: CGFloat = 16
            let dotRect = CGRect(
                x: center.x - dotSize / 2,
                y: center.y - dotSize / 2,
                width: dotSize,
                height: dotSize
            )
            cgContext.fillEllipse(in: dotRect)

            UIColor.white.setStroke()
            cgContext.setLineWidth(12)
            cgContext.setLineCap(.round)
            cgContext.addArc(
                center: center,
                radius: radius,
                startAngle: 0,
                endAngle: .pi * 2,
                clockwise: false
            )
            cgContext.strokePath()
        }
    }

    private static func createReticleMaterial(forReferencePlane: Bool = false) -> UnlitMaterial? {
        guard let cgImage = createReticleImage(forReferencePlane: forReferencePlane).cgImage,
              let texture = try? TextureResource.generate(from: cgImage, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .init(white: 1.3, alpha: 1), texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        return material
    }
}
