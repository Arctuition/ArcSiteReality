import AVFoundation
import Flutter
import UIKit

#if canImport(ArcSiteRealityKit)
import ArcSiteRealityKit
#endif

/// Flutter side of ArcSiteReality. Channel "arcsite_reality":
///   isFenceSupported() -> Bool
///   startFence({locationPhotos: Bool, metric: Bool, kitPath: String, styles: [{id, name, heightsFt, defaultHeightFt,
///     colors: [{name, swatch, pictures}]}], tuning: Bool})
///     -> null when cancelled, else {json: String, photos: [[String]]}
///     errors: unsupported, busy, no_presenter, missing_usage_description, camera_denied, bad_kit, encode_failed
/// Calls to Dart: "onAnalyticsEvent" {name, parameters}, and "makeKit" {styleId, color, heightFt} -> the new kit's path,
/// when the user changes the fence's style inside AR.
public final class ArcSiteRealityPlugin: NSObject, FlutterPlugin {
    private let channel: FlutterMethodChannel
    private let registrar: FlutterPluginRegistrar
    private var isFenceRunning = false

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "arcsite_reality", binaryMessenger: registrar.messenger())
        let instance = ArcSiteRealityPlugin(channel: channel, registrar: registrar)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    private init(channel: FlutterMethodChannel, registrar: FlutterPluginRegistrar) {
        self.channel = channel
        self.registrar = registrar
        super.init()
        ArcSiteRealityHost.analyticsHandler = { [weak channel] name, parameters in
            let safeParameters = parameters.flatMap { JSONSerialization.isValidJSONObject($0) ? $0 : nil }
            DispatchQueue.main.async {
                channel?.invokeMethod("onAnalyticsEvent", arguments: ["name": name, "parameters": safeParameters ?? [:]])
            }
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "isFenceSupported":
            result(ARFenceLauncher.isSupported)
        case "startFence":
            startFence(arguments: call.arguments as? [String: Any] ?? [:], result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func startFence(arguments: [String: Any], result: @escaping FlutterResult) {
        guard ARFenceLauncher.isSupported else {
            result(FlutterError(code: "unsupported", message: "This device does not support AR.", details: nil))
            return
        }
        guard !isFenceRunning else {
            result(FlutterError(code: "busy", message: "AR Fence is already open.", details: nil))
            return
        }
        // iOS kills the app when the camera is touched without this key, so fail loudly instead.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            result(FlutterError(
                code: "missing_usage_description",
                message: "Add NSCameraUsageDescription to the app's Info.plist.",
                details: nil
            ))
            return
        }
        let wantsPhotos = arguments["locationPhotos"] as? Bool ?? false
        if wantsPhotos, Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") == nil {
            result(FlutterError(
                code: "missing_usage_description",
                message: "Add NSPhotoLibraryAddUsageDescription to the app's Info.plist, or turn locationPhotos off.",
                details: nil
            ))
            return
        }

        guard let kitPath = arguments["kitPath"] as? String else {
            result(FlutterError(code: "bad_kit", message: "AR Fence needs a fence kit: kitPath is missing.", details: nil))
            return
        }
        let kitURL = URL(fileURLWithPath: kitPath)
        do {
            try ARFenceLauncher.checkKit(at: kitURL)
        } catch {
            result(Self.badKit(error))
            return
        }

        // Ask for the camera here: the AR screen itself shows nothing when access is refused.
        isFenceRunning = true
        let completion = FenceCompletion(result: result) { [weak self] in self?.isFenceRunning = false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            presentFence(kitURL: kitURL, arguments: arguments, completion: completion)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, granted else {
                        completion.finish(Self.cameraDenied)
                        return
                    }
                    self.presentFence(kitURL: kitURL, arguments: arguments, completion: completion)
                }
            }
        default:
            completion.finish(Self.cameraDenied)
        }
    }

    private static var cameraDenied: FlutterError {
        FlutterError(code: "camera_denied", message: "Camera access is off for this app.", details: nil)
    }

    private static func badKit(_ error: Error) -> FlutterError {
        FlutterError(code: "bad_kit", message: error.localizedDescription, details: nil)
    }

    private func presentFence(kitURL: URL, arguments: [String: Any], completion: FenceCompletion) {
        guard let presenter = Self.topViewController() else {
            completion.finish(FlutterError(code: "no_presenter", message: "No view controller to present from.", details: nil))
            return
        }

        let metric = arguments["metric"] as? Bool ?? false
        let options = ARFenceOptions(
            kitURL: kitURL,
            isLocationPhotoEnabled: arguments["locationPhotos"] as? Bool ?? false,
            distanceFormatter: metric ? ARFenceOptions.metricDistance : ARFenceOptions.imperialDistance,
            styles: (arguments["styles"] as? [[String: Any]] ?? []).compactMap(ARFenceStyle.init(arguments:)),
            pictureURL: { [registrar] name in
                Bundle.main.url(forResource: registrar.lookupKey(forAsset: name), withExtension: nil)
            },
            makeKit: { [channel] in try await Self.makeKit(channel, styleId: $0, color: $1, heightFt: $2) },
            isTuningEnabled: arguments["tuning"] as? Bool ?? false
        )
        // The two handlers are the only owners of `completion`. If the screen goes away without calling either
        // (dismissed from outside, or never shown), they are released with it and the call completes as cancelled.
        let controller = ARFenceLauncher.makeViewController(
            options: options,
            onCancel: { completion.finish(nil) },
            onFinish: { outcome in
                switch outcome {
                case .success(let fence):
                    completion.finish(["json": fence.json, "photos": Self.writePhotos(fence.photoGroups)])
                case .failure(let error as ARFenceKitError):
                    completion.finish(Self.badKit(error))
                case .failure(let error):
                    completion.finish(FlutterError(code: "encode_failed", message: error.localizedDescription, details: nil))
                }
            }
        )
        presenter.present(controller, animated: true)
    }

    @MainActor
    private static func makeKit(_ channel: FlutterMethodChannel, styleId: String, color: String, heightFt: Int) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            channel.invokeMethod("makeKit", arguments: ["styleId": styleId, "color": color, "heightFt": heightFt]) { answer in
                if let path = answer as? String {
                    continuation.resume(returning: URL(fileURLWithPath: path))
                } else {
                    continuation.resume(throwing: KitMakingError(errorDescription: (answer as? FlutterError)?.message))
                }
            }
        }
    }

    /// Photos cross the channel as JPEG files in a fresh temporary folder; the Dart side owns them from then on.
    private static func writePhotos(_ groups: [[UIImage]]) -> [[String]] {
        guard groups.contains(where: { !$0.isEmpty }) else { return groups.map { _ in [] } }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("arcsite_reality", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return groups.enumerated().map { groupIndex, images in
            images.enumerated().compactMap { imageIndex, image in
                guard let data = image.jpegData(compressionQuality: 0.9) else { return nil }
                let url = folder.appendingPathComponent("snapshot-\(groupIndex)-\(imageIndex).jpg")
                do {
                    try data.write(to: url)
                    return url.path
                } catch {
                    return nil
                }
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

private struct KitMakingError: LocalizedError {
    let errorDescription: String?
}

private extension ARFenceStyle {
    init?(arguments: [String: Any]) {
        guard let id = arguments["id"] as? String,
              let name = arguments["name"] as? String,
              let heightsFt = arguments["heightsFt"] as? [Int],
              let defaultHeightFt = arguments["defaultHeightFt"] as? Int,
              let colors = arguments["colors"] as? [[String: Any]] else { return nil }
        self.init(id: id, name: name, heightsFt: heightsFt, defaultHeightFt: defaultHeightFt, colors: colors.compactMap { color in
            guard let name = color["name"] as? String, let swatch = color["swatch"] as? String else { return nil }
            return Color(name: name, swatch: swatch, pictures: color["pictures"] as? [String] ?? [])
        })
    }
}

/// Answers the Dart call exactly once, on the main thread, however the AR screen ends.
private final class FenceCompletion {
    private var result: FlutterResult?
    private let onDone: () -> Void

    init(result: @escaping FlutterResult, onDone: @escaping () -> Void) {
        self.result = result
        self.onDone = onDone
    }

    func finish(_ value: Any?) {
        guard let result else { return }
        self.result = nil
        onDone()
        result(value)
    }

    deinit {
        guard let result else { return }
        let onDone = self.onDone
        DispatchQueue.main.async {
            onDone()
            result(nil)
        }
    }
}
