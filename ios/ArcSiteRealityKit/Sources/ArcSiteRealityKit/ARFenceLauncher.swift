//
//  ARFenceLauncher.swift
//  ArcSiteRealityKit
//
//  The module's public entry point for AR Fence.
//

import ARKit
import UIKit

public struct ARFenceOptions {
    /// Offers the location photo button. Photos come back in `ARFenceResult.photoGroups`.
    public var isLocationPhotoEnabled: Bool
    /// Turns a length in metres into the text shown on screen.
    public var distanceFormatter: (Double) -> String
    /// Shows a short message to the user, such as "Photo saved". The default draws it over the AR screen.
    public var showToast: (String) -> Void
    /// The fence kit to draw: one style, colour and height, as a file the engine wrote (docs/fence-kit.md).
    public var kitURL: URL
    /// The styles the whole fence can be changed to inside AR. Needs `makeKit`; empty hides the choice.
    public var styles: [ARFenceStyle]
    /// The file of a picture named in `styles`. Called on a background thread.
    public var pictureURL: (String) -> URL?
    /// Makes the kit of a style, colour and height, and returns its file. The user is shown the `errorDescription` of a
    /// `LocalizedError` it throws. Called on the main thread; an answer that comes after the screen closed is ignored.
    public var makeKit: (@MainActor (_ styleId: String, _ color: String, _ heightFt: Int) async throws -> URL)?
    /// For development: a button that opens a panel to change light, shadow and material in view
    /// (docs/look-tuning.md). Off, the fence has its default look whatever was set before.
    public var isTuningEnabled: Bool

    public init(
        kitURL: URL,
        isLocationPhotoEnabled: Bool = false,
        distanceFormatter: @escaping (Double) -> String = ARFenceOptions.imperialDistance,
        showToast: @escaping (String) -> Void = ARToast.show,
        styles: [ARFenceStyle] = [],
        pictureURL: @escaping (String) -> URL? = { _ in nil },
        makeKit: (@MainActor (_ styleId: String, _ color: String, _ heightFt: Int) async throws -> URL)? = nil,
        isTuningEnabled: Bool = false
    ) {
        self.kitURL = kitURL
        self.isLocationPhotoEnabled = isLocationPhotoEnabled
        self.distanceFormatter = distanceFormatter
        self.showToast = showToast
        self.styles = styles
        self.pictureURL = pictureURL
        self.makeKit = makeKit
        self.isTuningEnabled = isTuningEnabled
    }

    public static func metricDistance(_ metres: Double) -> String {
        String(format: "%.2f m", metres)
    }

    /// Feet and inches, to the nearest inch: 1.6 m reads 5' 3".
    public static func imperialDistance(_ metres: Double) -> String {
        let totalInches = Int((metres / 0.0254).rounded())
        return "\(totalInches / 12)' \(totalInches % 12)\""
    }
}

public struct ARFenceResult {
    /// The finished fence as JSON: runs, gates and snapshots. Lengths are metres in the AR session's coordinates.
    public let json: String
    /// Location photos, one group per snapshot in the JSON, in the same order.
    public let photoGroups: [[UIImage]]
}

public enum ARFenceLauncher {
    /// AR Fence needs ARKit world tracking and more than 2.5 GB of memory, the same gate the ArcSite iOS app applies.
    public static var isSupported: Bool {
        ARCommon.isWorldTrackingSupported && ARCommon.memoryTier.rawValue > DeviceMemoryTier.veryLow.rawValue
    }

    /// Throws `ARFenceKitError` when the fence kit cannot be read. Ask before opening the screen.
    public static func checkKit(at url: URL) throws {
        _ = try ARFenceKit(contentsOf: url)
    }

    /// Makes the full-screen AR Fence screen. Present it modally; it dismisses itself, then calls exactly one of the
    /// two handlers on the main thread. With a kit that cannot be read it closes at once with an `ARFenceKitError`.
    public static func makeViewController(
        options: ARFenceOptions,
        onCancel: @escaping () -> Void,
        onFinish: @escaping (Result<ARFenceResult, Error>) -> Void
    ) -> UIViewController {
        let kit: ARFenceKitModels
        do {
            kit = try ARFenceKitModels(kit: ARFenceKit(contentsOf: options.kitURL))
        } catch {
            return FailedKitViewController { onFinish(.failure(error)) }
        }
        let controller = ARFenceViewController(
            kit: kit,
            isLocationPhotoEnabled: options.isLocationPhotoEnabled,
            onConstructDistanceString: options.distanceFormatter,
            onShowToast: options.showToast
        )
        if options.isTuningEnabled {
            controller.lookTuner = ARFenceLookTuner()
        }
        if let makeKit = options.makeKit {
            controller.kitStyles = ARFenceKitStyles(
                styles: options.styles,
                pictures: ARFenceStylePictures(url: options.pictureURL),
                makeKit: makeKit
            )
        }
        controller.modalPresentationStyle = .fullScreen
        controller.onCancel = onCancel
        controller.onFinish = { outputData in
            onFinish(Result {
                let data = try JSONEncoder().encode(outputData)
                return ARFenceResult(
                    json: String(decoding: data, as: UTF8.self),
                    photoGroups: outputData.snapshots.map(\.images)
                )
            })
        }
        ARCommon.sendMixpanelEvent(ARAppEventARFenceStart, parameters: ["status": "success"])
        return controller
    }
}

private final class FailedKitViewController: UIViewController {
    private let onClose: () -> Void

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        dismiss(animated: false, completion: onClose)
    }
}

/// A short message at the bottom of the front window, above whatever is presented.
public enum ARToast {
    public static func show(_ message: String) {
        DispatchQueue.main.async {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.flatMap(\.windows).first else { return }

            let label = UILabel()
            label.text = message
            label.textColor = .white
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.numberOfLines = 0
            label.textAlignment = .center

            let container = UIView()
            container.backgroundColor = UIColor(white: 0.1, alpha: 0.9)
            container.layer.cornerRadius = 12
            container.isUserInteractionEnabled = false
            container.alpha = 0
            container.addSubview(label)
            window.addSubview(container)

            label.translatesAutoresizingMaskIntoConstraints = false
            container.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
                label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
                label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                container.centerXAnchor.constraint(equalTo: window.centerXAnchor),
                container.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor, constant: -48),
                container.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor, constant: -120),
            ])

            UIView.animate(withDuration: 0.2, animations: { container.alpha = 1 }) { _ in
                UIView.animate(withDuration: 0.3, delay: 2, options: [], animations: { container.alpha = 0 }) { _ in
                    container.removeFromSuperview()
                }
            }
        }
    }
}
