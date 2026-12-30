//
//  ARFenceLookTuner.swift
//  ArcSiteRealityKit
//
//  Holds the tuned look, keeps it between sessions and applies it to the screen: its light, camera picture, sun and
//  ground. The kit's materials and meshes follow in ARFenceKitModels. As long as nothing is changed it touches nothing.
//  Main thread only.
//

import ARKit
import RealityKit
import UIKit

final class ARFenceLookTuner: ObservableObject {
    static let defaultsKey = "ARFenceLookTuning"

    private static let options: [(ARFenceLook.Key, ARView.RenderOptions)] = [
        (.hdrRendering, .disableHDR), (.cameraGrain, .disableCameraGrain), (.motionBlur, .disableMotionBlur),
    ]
    private static let sessionKeys: [ARFenceLook.Key] = [.environmentTexturing, .hdrEnvironment, .lightEstimation]
    private static let sunKeys: [ARFenceLook.Key] = [
        .sun, .sunStrength, .sunHeading, .sunHeight, .sunWarmth, .fenceShadow, .groundShadow,
    ]

    @Published private(set) var look = ARFenceLook()
    private let defaults: UserDefaults
    private weak var arView: ARView?
    private var document: () -> ARFenceCore.Document = { .init() }
    private var fenceHeight: () -> Float = { 0 }
    private var onSessionChange: () -> Void = {}
    private var onKitChange: () -> Void = {}

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// `onSessionChange` runs the session again, `onKitChange` redraws the fence.
    func start(
        in arView: ARView,
        document: @escaping () -> ARFenceCore.Document,
        fenceHeight: @escaping () -> Float,
        onSessionChange: @escaping () -> Void,
        onKitChange: @escaping () -> Void
    ) {
        self.arView = arView
        self.document = document
        self.fenceHeight = fenceHeight
        // ARView turns some of these off by itself, which is then this device's default.
        let initials = Self.options.map { ($0.0, arView.renderOptions.contains($0.1) ? 0.0 : 1.0) }
        let initial = ARFenceLook(initials: .init(uniqueKeysWithValues: initials))
        look = initial
        look.read(defaults.dictionary(forKey: Self.defaultsKey) ?? [:])
        apply(from: initial)
        // The session has not run yet and the kit is not drawn.
        self.onSessionChange = onSessionChange
        self.onKitChange = onKitChange
    }

    func set(_ key: ARFenceLook.Key, _ value: Double) {
        change { $0[key] = value }
    }

    func reset(_ key: ARFenceLook.Key) {
        change { $0.reset(key) }
    }

    func resetAll() {
        change { $0.resetAll() }
    }

    private func change(_ change: (inout ARFenceLook) -> Void) {
        let old = look
        var new = look
        change(&new)
        guard new != old else { return }
        look = new
        if new.changed.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(new.stored, forKey: Self.defaultsKey)
        }
        apply(from: old)
    }

    private func apply(from old: ARFenceLook) {
        if look.differs(from: old, in: [.environmentLight]) {
            arView?.environment.lighting.intensityExponent = Float(look[.environmentLight])
        }
        for (key, option) in Self.options where look.differs(from: old, in: [key]) {
            if look.isOn(key) {
                arView?.renderOptions.remove(option)
            } else {
                arView?.renderOptions.insert(option)
            }
        }
        if look.differs(from: old, in: Self.sunKeys) {
            updateSun()
        }
        if look.differs(from: old, in: [.sun, .sunHeight, .groundShadow]) {
            updateGround()
        }
        if look.differs(from: old, in: Self.sessionKeys) {
            onSessionChange()
        }
        if look[.woodGrain] > 0, ARFenceLookDetail.grain == nil {
            ARFenceLookDetail.makeGrain(for: self) { [weak self] in self?.onKitChange() }
        }
        if ARFenceKitModels.isKitChange(from: old, to: look) {
            onKitChange()
        }
    }

    /// Leaves a kit alone while the look is the default one. Otherwise it is given again even if it has not changed: the
    /// grain may have been made since.
    func applyIfChanged(to kit: ARFenceKitModels) {
        if ARFenceKitModels.isKitChange(from: kit.look, to: look) || ARFenceKitModels.isKitChange(from: ARFenceLook(), to: look) {
            kit.apply(look)
        }
    }

    /// For every run of the session, so an interrupted one comes back the same.
    func adjust(_ configuration: ARWorldTrackingConfiguration) {
        if !look.isOn(.environmentTexturing) {
            configuration.environmentTexturing = .none
        }
        if !look.isOn(.hdrEnvironment) {
            configuration.wantsHDREnvironmentTextures = false
        }
        if !look.isOn(.lightEstimation) {
            configuration.isLightEstimationEnabled = false
        }
    }

    // MARK: - Sun

    // Its own anchor: the fence's come and go.
    private var sunAnchor: AnchorEntity?
    private let sunLight = DirectionalLight()
    private let fillLight = DirectionalLight()
    private var ground: ARFenceLookGround?
    private var groundEntity: ModelEntity?
    // Where a post may be put next.
    private var target: SIMD3<Float>?
    private var targetTime: TimeInterval = 0

    // Heading 0 is along the session's -z and grows clockwise from above; the light comes from there.
    static func directionToSun(heading: Double, height: Double) -> SIMD3<Float> {
        let (heading, height) = (Float(heading) * .pi / 180, Float(height) * .pi / 180)
        return SIMD3(sin(heading) * cos(height), sin(height), -cos(heading) * cos(height))
    }

    private func updateSun() {
        guard look.isOn(.sun), let arView else {
            removeSun()
            return
        }
        let anchor = sunAnchor ?? AnchorEntity()
        if sunAnchor == nil {
            anchor.addChild(sunLight)
            arView.scene.addAnchor(anchor)
            sunAnchor = anchor
        }
        let strength = Float(look[.sunStrength])
        let color = UIColor(kelvin: look[.sunWarmth])
        let (onFence, onGround) = (look.isOn(.fenceShadow), look.isOn(.groundShadow))
        let toSun = Self.directionToSun(heading: look[.sunHeading], height: look[.sunHeight])

        // Only a light that stands in for the real sun darkens the ground's OcclusionMaterial, whatever its strength;
        // without a shadow of its own such a light draws the fence black.
        sunLight.light.color = color
        sunLight.light.isRealWorldProxy = onGround
        sunLight.light.intensity = onGround && !onFence ? min(strength, 1) : strength
        sunLight.shadow = onGround || onFence ? .init(maximumDistance: 20, depthBias: 1) : nil
        sunLight.look(at: .zero, from: toSun, relativeTo: nil)

        // Shadow on the ground alone: a second light without a shadow lights the fence. It comes from as far below the
        // horizon, which is the same to upright faces, and leaves the ground alone: lit by it the ground turns white.
        if onGround, !onFence {
            let height = max(look[.sunHeight], 30)  // or it would reach a sloping ground
            let below = Self.directionToSun(heading: look[.sunHeading], height: -min(height, 89))
            fillLight.light.color = color
            fillLight.light.intensity = strength * simd_length(SIMD2(toSun.x, toSun.z)) / simd_length(SIMD2(below.x, below.z))
            fillLight.look(at: .zero, from: below, relativeTo: nil)
            anchor.addChild(fillLight)
        } else {
            fillLight.removeFromParent()
        }
    }

    private func removeSun() {
        sunAnchor?.removeFromParent()
        sunAnchor = nil
        ground = nil
        groundEntity?.removeFromParent()
        groundEntity = nil
    }

    func tearDown() {
        removeSun()
    }

    // MARK: - Ground

    func fenceChanged() {
        target = nil
        updateGround()
    }

    /// The ground hides what is below it, so it makes way for a post that is about to stand there.
    func makeRoom(at position: SIMD3<Float>) {
        guard let ground, ground.height(at: SIMD2(position.x, position.z)) > position.y - ARFenceLookGround.gap / 2,
              CACurrentMediaTime() - targetTime > 0.1 else { return }
        targetTime = CACurrentMediaTime()
        target = position
        updateGround()
    }

    private func updateGround() {
        guard let sunAnchor else { return }
        ground = nil
        if look.isOn(.groundShadow) {
            let reach = fenceHeight() / tan(Float(look[.sunHeight]) * .pi / 180)
            ground = ARFenceLookGround(document: document(), target: target, margin: min(reach, 12) + 1)
        }
        guard let ground, let mesh = try? ground.makeMesh() else {
            groundEntity?.removeFromParent()
            groundEntity = nil
            return
        }
        if let groundEntity {
            groundEntity.model?.mesh = mesh
        } else {
            let entity = ModelEntity(mesh: mesh, materials: [OcclusionMaterial(receivesDynamicLighting: true)])
            sunAnchor.addChild(entity)
            groundEntity = entity
        }
    }

    // MARK: - Copying

    func copy(kit: ARFenceKit?) {
        UIPasteboard.general.string = look.json(device: Self.deviceModel, kit: kit)
    }

    private static var deviceModel: String {
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
    }
}

private extension UIColor {
    // Tanner Helland's fit of the black-body colours.
    convenience init(kelvin: Double) {
        let t = kelvin / 100
        func channel(_ value: Double) -> CGFloat { min(max(value / 255, 0), 1) }
        self.init(
            red: t <= 66 ? 1 : channel(329.7 * pow(t - 60, -0.1332)),
            green: channel(t <= 66 ? 99.47 * log(t) - 161.12 : 288.12 * pow(t - 60, -0.0755)),
            blue: t >= 66 ? 1 : channel(138.52 * log(t - 10) - 305.04),
            alpha: 1
        )
    }
}
