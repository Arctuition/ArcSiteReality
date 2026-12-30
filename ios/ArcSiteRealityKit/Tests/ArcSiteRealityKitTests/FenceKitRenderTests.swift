import Metal
import RealityKit
import simd
import SwiftUI
import UIKit
import XCTest
@testable import ArcSiteRealityKit

/// Draws fences built from real kits off screen, to be looked at. Only runs when told where the kits are:
///   TEST_RUNNER_FENCE_KITS=/folder/of/kits TEST_RUNNER_FENCE_SHOTS=/folder/for/pictures xcodebuild test ...
@MainActor
final class FenceKitRenderTests: XCTestCase {
    private var kits: [URL] = []
    private var shots = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["FENCE_KITS"], let output = environment["FENCE_SHOTS"] else {
            throw XCTSkip("no FENCE_KITS and FENCE_SHOTS")
        }
        kits = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "kit" }
            .sorted { $0.path < $1.path }
        shots = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    }

    func testDrawFences() throws {
        guard #available(iOS 18.0, *) else { throw XCTSkip("RealityRenderer needs iOS 18") }
        for url in kits {
            let kit = try ARFenceKit(contentsOf: url)
            let name = url.deletingPathExtension().lastPathComponent
            func draw(_ scene: String, from eye: SIMD3<Float>, at target: SIMD3<Float>, _ build: (FenceSession) throws -> Void) throws {
                let session = try FenceSession(kit: kit)
                try build(session)
                try OffscreenPicture.draw(session, from: eye, at: target)
                    .write(to: shots.appendingPathComponent("\(name)_\(scene).png"))
            }
            try draw("straight", from: [1.2, 1.7, 4.5], at: [2.8, 0.8, 0]) { $0.place([0, 0, 0], [6.5, 0, 0]) }
            try draw("back", from: [1.2, 1.7, -4.5], at: [2.8, 0.8, 0]) { $0.place([0, 0, 0], [6.5, 0, 0]) }
            try draw("corner", from: [6, 2.4, 3.2], at: [3.6, 0.7, -1]) { $0.place([0, 0, 0], [4, 0, 0], [4, 0, -4]) }
            try draw("corner-inside", from: [0.6, 2.2, -4], at: [3.6, 0.7, -0.6]) { $0.place([0, 0, 0], [4, 0, 0], [4, 0, -4]) }
            try draw("slope", from: [2.5, 1.9, 6], at: [3.2, 1.2, 0]) { $0.place([0, 0, 0], [6.5, 1.2, 0]) }
            try draw("end", from: [7.6, 1.5, 1.2], at: [6.3, 1, 0]) { $0.place([0, 0, 0], [6.5, 0, 0]) }
            // 5 cm over a section, and a corner with the front on the inside.
            let end = kit.sectionWidth + 0.05
            try draw("tight", from: [end + 0.6, 1.8, 2.2], at: [end - 0.6, 1, 0]) { $0.place([0, 0, 0], [end, 0, 0]) }
            try draw("corner-front-inside", from: [1.5, 2, 2.8], at: [3.8, 0.9, 0.2]) { $0.place([0, 0, 0], [4, 0, 0], [4, 0, 4]) }
            if !kit.gates.isEmpty {
                try draw("gate", from: [2.4, 1.7, 4.5], at: [2.8, 0.8, 0]) {
                    $0.place([0, 0, 0], [6, 0, 0])
                    try $0.addGate(after: 0, placement: .offsetFromStart(3), gate: 1)
                }
                try draw("gate-slope-flush", from: [2, 1.7, 4.8], at: [2.4, 0.9, 0]) {
                    $0.place([0, 0, 0], [5, 0.6, 0])
                    try $0.addGate(after: 0, placement: .flushStart, hingeFlipped: true)
                }
            }
        }
    }

    func testDrawGatePanel() throws {
        let gates = try ARFenceKit(contentsOf: XCTUnwrap(kits.first)).gates
        let window = UIWindow(frame: .init(x: 0, y: 0, width: 390, height: ARFenceKitGatePanel.height))
        window.rootViewController = UIHostingController(rootView: ARFenceKitGatePanel(gates: gates, selectedIndex: 1) { _ in })
        window.isHidden = false
        window.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.5)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
        try XCTUnwrap(image.pngData()).write(to: shots.appendingPathComponent("gate-panel.png"))
    }

    // 30 panels: how long building takes and how much is shared.
    func testThirtyPanels() throws {
        for url in kits {
            let clock = ContinuousClock()
            var kit: ARFenceKit!
            let reading = try clock.measure { kit = try ARFenceKit(contentsOf: url) }
            var session: FenceSession!
            let preparing = try clock.measure { session = try FenceSession(kit: kit) }
            let building = clock.measure { session.place([0, 0, 0], [kit.sectionWidth * 15, 0, 0], [kit.sectionWidth * 15, 0.7, kit.sectionWidth * 15]) }
            let models = session.entities(with: ModelComponent.self).compactMap { $0.components[ModelComponent.self] }
            let meshes = Set(models.map { ObjectIdentifier($0.mesh) })
            let parts = models.reduce(0) { $0 + $1.materials.count }
            let triangles = models.reduce(0) { sum, model in
                sum + model.mesh.contents.models.flatMap { $0.parts.map { ($0.triangleIndices?.count ?? 0) / 3 } }.reduce(0, +)
            }
            XCTAssertEqual(session.entities(with: FencePanelTagComponent.self).count, 30)
            print("KIT \(url.lastPathComponent): read \(reading), prepare \(preparing), build \(building); \(models.count) models, \(meshes.count) meshes, \(parts) draws, \(triangles) triangles")
            XCTAssertLessThan(meshes.count, 10)
        }
    }
}

/// Renders a session's scene with RealityRenderer, which needs no window, camera or app.
@available(iOS 18.0, *)
@MainActor
enum OffscreenPicture {
    static func draw(_ session: FenceSession, from eye: SIMD3<Float>, at target: SIMD3<Float>) throws -> Data {
        let (width, height) = (1200, 800)
        let renderer = try RealityRenderer()
        let root = Entity()
        for anchor in session.anchors where anchor.isEnabled {
            // World anchors stay hidden without a session, so their children are drawn under a plain entity.
            let copy = Entity()
            copy.transform = Transform(matrix: anchor.transformMatrix(relativeTo: nil))
            anchor.children.forEach { copy.addChild($0.clone(recursive: true)) }
            root.addChild(copy)
        }
        let ground = ModelEntity(
            mesh: .generatePlane(width: 40, depth: 40),
            materials: [SimpleMaterial(color: UIColor(red: 0.42, green: 0.55, blue: 0.33, alpha: 1), roughness: 1, isMetallic: false)]
        )
        ground.position.y = -0.002
        root.addChild(ground)
        let sun = DirectionalLight()
        sun.light.intensity = 3000
        sun.shadow = .init(maximumDistance: 20, depthBias: 1)
        sun.look(at: .zero, from: [3, 6, 5], relativeTo: nil)
        root.addChild(sun)
        renderer.entities.append(root)

        let camera = PerspectiveCamera()
        camera.look(at: target, from: eye, relativeTo: nil)
        root.addChild(camera)
        renderer.activeCamera = camera
        renderer.lighting.resource = try sky()
        renderer.lighting.intensityExponent = 0
        renderer.cameraSettings.colorBackground = .color(UIColor(red: 0.75, green: 0.85, blue: 0.95, alpha: 1).cgColor)
        renderer.cameraSettings.antialiasing = .multisample4X

        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        // The first frames may still be waiting for shaders and textures.
        for _ in 0..<4 {
            let done = DispatchSemaphore(value: 0)
            try renderer.updateAndRender(deltaTime: 0.1, cameraOutput: output, onComplete: { _ in done.signal() })
            _ = done.wait(timeout: .now() + 20)
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        return try XCTUnwrap(UIImage(cgImage: image).pngData())
    }

    private static func sky() throws -> EnvironmentResource {
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(white: 0.95, alpha: 1), UIColor(white: 0.8, alpha: 1), UIColor(white: 0.3, alpha: 1)].map(\.cgColor)
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.5, 0.55])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: .drawsAfterEndLocation)
        }
        return try EnvironmentResource(equirectangular: image.cgImage!)
    }
}
