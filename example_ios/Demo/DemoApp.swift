import ArcSiteRealityKit
import SwiftUI
import UIKit

@main
struct DemoApp: App {
    var body: some Scene {
        WindowGroup {
            DemoView()
        }
    }
}

/// One screen: start AR Fence, then read what it returned.
struct DemoView: View {
    @State private var locationPhotos = true
    @State private var metric = false
    @State private var outcome = "Nothing yet. Start AR Fence, place a few posts and tap Finish."
    @State private var photoCount = 0
    @State private var events: [String] = []

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Toggle("Location photos", isOn: $locationPhotos)
                    Toggle("Metric lengths", isOn: $metric)
                    Button("Start AR Fence", action: start)
                        .disabled(!ARFenceLauncher.isSupported)
                    if !ARFenceLauncher.isSupported {
                        Text("This device does not support AR Fence.")
                            .foregroundColor(.secondary)
                    }
                }
                Section("Result") {
                    if photoCount > 0 {
                        Text("\(photoCount) location photo(s)")
                    }
                    Text(outcome)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    Button("Copy") { UIPasteboard.general.string = outcome }
                }
                Section("Analytics events") {
                    if events.isEmpty {
                        Text("None").foregroundColor(.secondary)
                    }
                    ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                        Text(event).font(.footnote)
                    }
                }
            }
            .navigationTitle("ArcSiteReality")
        }
        .navigationViewStyle(.stack)
        .onAppear {
            ArcSiteRealityHost.analyticsHandler = { name, parameters in
                let line = parameters.map { "\(name) \($0)" } ?? name
                DispatchQueue.main.async { events.append(line) }
            }
        }
    }

    private func start() {
        guard let kitURL = Bundle.main.url(forResource: "cl-res--black--4ft", withExtension: "kit") else {
            outcome = "Failed: the sample fence kit is not in the app."
            return
        }
        let options = ARFenceOptions(
            kitURL: kitURL,
            isLocationPhotoEnabled: locationPhotos,
            distanceFormatter: metric ? ARFenceOptions.metricDistance : ARFenceOptions.imperialDistance
        )
        let controller = ARFenceLauncher.makeViewController(
            options: options,
            onCancel: {
                outcome = "Cancelled."
                photoCount = 0
            },
            onFinish: { result in
                switch result {
                case .success(let fence):
                    outcome = Self.prettyPrinted(fence.json)
                    photoCount = fence.photoGroups.reduce(0) { $0 + $1.count }
                case .failure(let error):
                    outcome = "Failed: \(error.localizedDescription)"
                    photoCount = 0
                }
            }
        )
        Self.topViewController()?.present(controller, animated: true)
    }

    private static func prettyPrinted(_ json: String) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return json
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
