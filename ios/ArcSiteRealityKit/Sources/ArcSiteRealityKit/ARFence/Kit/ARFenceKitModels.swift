//
//  ARFenceKitModels.swift
//  ArcSiteRealityKit
//
//  A fence kit's pieces as RealityKit models. Main thread only, like the other model caches.
//

import CoreGraphics
import ImageIO
import Metal
import RealityKit
import UIKit

final class ARFenceKitModels {
    enum PieceID: Hashable {
        case panel
        case post(ARFenceKit.PostRole)
        case gate(Int)
    }

    // How a piece is changed before it becomes a mesh, in this order. Mirroring and shear are baked in: a negative
    // scale renders inside out in RealityKit.
    struct Shape: Hashable {
        var clipX: Float?
        var mirroredAboutX: Float?
        var mirroredZ = false
        // Rise over run: how far the piece climbs per metre along the run.
        var slope: Float = 0
    }

    struct MeshKey: Hashable {
        let piece: PieceID
        let shape: Shape
        let build: Build
    }

    private struct Model {
        let mesh: MeshResource
        let materialIndices: [Int]
    }

    let kit: ARFenceKit
    let layout: ARFenceKitLayout
    let kitMaterials: [RealityKit.Material]
    private(set) var materials: [RealityKit.Material]
    // Changed in development only (docs/look-tuning.md).
    private(set) var look = ARFenceLook()
    private var models = [MeshKey: Model]()
    // Whole pieces taken apart or with face coordinates, for the look.
    var builtPieces = [MeshKey: ARFenceKit.Piece]()
    // Every sloped section has its own mesh, so moving posts around leaves old ones behind.
    private static let modelCacheLimit = 128

    init(kit: ARFenceKit) throws {
        self.kit = kit
        self.layout = ARFenceKitLayout(sectionWidth: kit.sectionWidth, postWidth: max(kit.post(.gate).extents.x, 0.03))
        self.kitMaterials = try kit.materials.map(Self.makeMaterial)
        self.materials = kitMaterials
    }

    func piece(_ id: PieceID) -> ARFenceKit.Piece {
        switch id {
        case .panel: kit.panel
        case .post(let role): kit.post(role)
        case .gate(let index): kit.gates[index].piece
        }
    }

    func apply(_ look: ARFenceLook) {
        self.look = look
        materials = tunedMaterials()
    }

    func makeModel(_ id: PieceID, shape: Shape = Shape()) throws -> ModelEntity {
        let entity = ModelEntity()
        try setModel(of: entity, to: id, shape: shape)
        return entity
    }

    func setModel(of entity: ModelEntity, to id: PieceID, shape: Shape) throws {
        func set(_ build: Build, on entity: ModelEntity) throws {
            let model = try model(id, shape: shape, build: build)
            entity.model = ModelComponent(mesh: model.mesh, materials: model.materialIndices.map { materials[$0] })
            entity.components.set(PieceComponent(id: id, shape: shape, build: build, materialIndices: model.materialIndices))
        }
        let build = build(for: id)
        try set(build, on: entity)
        Array(entity.children).forEach { $0.removeFromParent() }
        if #available(iOS 18.0, *), build.parts == .withoutWires {
            let wires = ModelEntity()
            try set(Build(parts: .onlyWires), on: wires)
            wires.components.set(DynamicLightShadowComponent(castsShadow: false))
            entity.addChild(wires)
        }
    }

    private func model(_ id: PieceID, shape: Shape, build: Build) throws -> Model {
        let key = MeshKey(piece: id, shape: shape, build: build)
        if let cached = models[key] { return cached }
        let parts = Self.shapedParts(of: piece(id, build: build), shape: shape)
        let model = Model(mesh: try Self.makeMesh(parts), materialIndices: parts.map(\.material))
        // Cut panels are hardly ever equal, so only whole pieces are kept.
        if shape.clipX == nil {
            if models.count >= Self.modelCacheLimit {
                models.removeAll()
            }
            models[key] = model
        }
        return model
    }

    /// Makes what a fence is mostly built of, to know that this kit can be drawn before the old one is taken down.
    func makeWholePieces() throws {
        for id in [.panel] + ARFenceKit.PostRole.allCases.map(PieceID.post) + kit.gates.indices.map(PieceID.gate) {
            _ = try makeModel(id)
        }
    }

    /// Parts left with no triangles by the cut are dropped.
    static func shapedParts(of piece: ARFenceKit.Piece, shape: Shape) -> [ARFenceKit.Part] {
        piece.parts.compactMap { part in
            var part = part
            if let clipX = shape.clipX {
                part = ARFenceClipper.clipped(part, clipX: clipX)
                guard !part.indices.isEmpty else { return nil }
            }
            if (shape.mirroredAboutX != nil) != shape.mirroredZ {
                for start in stride(from: 0, to: part.indices.count - 2, by: 3) {
                    part.indices.swapAt(start + 1, start + 2)
                }
            }
            guard shape.mirroredAboutX != nil || shape.mirroredZ || shape.slope != 0 else { return part }
            part.vertices = part.vertices.map { vertex in
                var vertex = vertex
                if let x = shape.mirroredAboutX {
                    vertex.position.x = 2 * x - vertex.position.x
                    vertex.normal.x = -vertex.normal.x
                }
                if shape.mirroredZ {
                    vertex.position.z = -vertex.position.z
                    vertex.normal.z = -vertex.normal.z
                }
                vertex.position.y += vertex.position.x * shape.slope
                vertex.normal.x -= vertex.normal.y * shape.slope
                let length = simd_length(vertex.normal)
                if length > ARCommon.arFenceNormalizationEpsilon {
                    vertex.normal /= length
                }
                return vertex
            }
            return part
        }
    }

    // One mesh part per kit part; the model's materials are in the same order.
    private static func makeMesh(_ parts: [ARFenceKit.Part]) throws -> MeshResource {
        try MeshResource.generate(from: parts.enumerated().map { index, part in
            var descriptor = MeshDescriptor(name: "ARFenceKitPart\(index)")
            descriptor.positions = MeshBuffer(part.vertices.map(\.position))
            descriptor.normals = MeshBuffer(part.vertices.map(\.normal))
            descriptor.textureCoordinates = MeshBuffer(part.vertices.map(\.uv))
            descriptor.primitives = .triangles(part.indices)
            descriptor.materials = .allFaces(UInt32(index))
            return descriptor
        })
    }

    // MARK: - Materials

    private static func makeMaterial(_ source: ARFenceKit.Material) throws -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(linearRGB: source.baseColor))
        material.metallic = .init(floatLiteral: min(source.metallic, 1))
        material.roughness = .init(floatLiteral: min(source.roughness, 1))
        if let mask = source.mask {
            let texture = try maskTexture(mask, cutoff: source.alphaCutoff)
            material.blending = .transparent(opacity: .init(scale: 1, texture: .init(.__texture(from: texture), sampler: .init(maskSampler))))
            material.opacityThreshold = source.alphaCutoff
            material.faceCulling = .none
        }
        return material
    }

    /// `material` in the highlight colour; a cut-out stays one.
    static func highlighted(_ material: RealityKit.Material, base: RealityKit.Material, color: UIColor) -> RealityKit.Material {
        guard var cutOut = material as? PhysicallyBasedMaterial, cutOut.opacityThreshold != nil else { return base }
        cutOut.baseColor = .init(tint: color)
        cutOut.metallic = 0.0
        cutOut.roughness = 1.0
        return cutOut
    }

    var panelColor: UIColor {
        UIColor(linearRGB: kit.materials[kit.panel.parts[0].material].baseColor)
    }

    private struct MaskKey: Hashable {
        let mask: ARFenceKit.Mask
        let cutoff: Float
    }

    // The pictures are the module's own and few, so what was made of one is kept.
    private static var maskTextures = [MaskKey: MTLTexture]()
    private static let maskLock = NSLock()

    /// Makes the textures of the kit's masks, the slow part of its materials. On any thread.
    static func prepareMasks(of kit: ARFenceKit) throws {
        for material in kit.materials {
            if let mask = material.mask {
                _ = try maskTexture(mask, cutoff: material.alphaCutoff)
            }
        }
    }

    private static func maskTexture(_ mask: ARFenceKit.Mask, cutoff: Float) throws -> MTLTexture {
        maskLock.lock()
        defer { maskLock.unlock() }
        let key = MaskKey(mask: mask, cutoff: cutoff)
        if let texture = maskTextures[key] { return texture }
        let texture = try makeMaskTexture(mask, cutoff: cutoff)
        maskTextures[key] = texture
        return texture
    }

    private static func makeMaskTexture(_ mask: ARFenceKit.Mask, cutoff: Float) throws -> MTLTexture {
        let (alpha, size) = try maskAlpha(mask)
        guard let device = MTLCreateSystemDefaultDevice() else { throw ARFenceKitError(reason: "there is no Metal device") }
        let levels = maskLevels(alpha: alpha, size: size, cutoff: cutoff)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: true)
        descriptor.mipmapLevelCount = levels.count
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw ARFenceKitError(reason: "a texture could not be made") }
        for (level, values) in levels.enumerated() {
            let side = size >> level
            texture.replace(
                region: MTLRegionMake2D(0, 0, side, side),
                mipmapLevel: level,
                withBytes: values.flatMap { [$0, $0, $0, $0] },
                bytesPerRow: side * 4,
            )
        }
        return texture
    }

    private static var maskSampler: MTLSamplerDescriptor {
        let sampler = MTLSamplerDescriptor()
        sampler.sAddressMode = .repeat
        sampler.tAddressMode = .repeat
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.mipFilter = .linear
        sampler.maxAnisotropy = 8
        return sampler
    }

    static func maskAlpha(_ mask: ARFenceKit.Mask) throws -> (alpha: [UInt8], size: Int) {
        let url = Bundle.arcsiteReality.bundleURL.appendingPathComponent("FenceKit/\(mask.rawValue).png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == image.height else {
            throw ARFenceKitError(reason: "the picture \(mask.rawValue) is missing")
        }
        let size = image.width
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            )
            context?.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        return (stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }, size)
    }

    /// Averaging thins the wires out until none passes the cut-off and a far mesh vanishes. So each smaller level is
    /// scaled to let through as much as the full picture does. It stops at 16 pixels, below which nothing of the
    /// pattern is left to scale.
    static func maskLevels(alpha: [UInt8], size: Int, cutoff: Float) -> [[UInt8]] {
        var level = alpha.map { Float($0) / 255 }
        let wanted = Float(level.count { $0 > cutoff }) / Float(level.count)
        var levels = [alpha]
        var side = size
        while side > 16, side % 2 == 0 {
            let half = side / 2
            level = (0..<(half * half)).map { index in
                let (x, y) = (index % half * 2, index / half * 2)
                return (level[y * side + x] + level[y * side + x + 1] + level[(y + 1) * side + x] + level[(y + 1) * side + x + 1]) / 4
            }
            side = half
            let samples = filtered(level, side: side).sorted(by: >)
            let faintest = samples[min(Int(wanted * Float(samples.count)), samples.count - 1)]
            let scale = cutoff / max(faintest, 1 / 255)
            levels.append(level.map { UInt8(min($0 * scale, 1) * 255) })
        }
        return levels
    }

    /// What the texture unit reads between the pixels of a tiling picture, three samples each way per pixel.
    static func filtered(_ level: [Float], side: Int) -> [Float] {
        (0..<(side * side * 9)).map { index in
            let (column, row) = (index % (side * 3), index / (side * 3))
            let (x, y) = (column / 3, row / 3)
            let (right, below) = ((x + 1) % side, (y + 1) % side)
            let (u, v) = (Float(column % 3) / 3, Float(row % 3) / 3)
            let top = level[y * side + x] * (1 - u) + level[y * side + right] * u
            let bottom = level[below * side + x] * (1 - u) + level[below * side + right] * u
            return top * (1 - v) + bottom * v
        }
    }
}

extension UIColor {
    // RealityKit takes tints as sRGB and linearises them itself.
    convenience init(linearRGB color: SIMD3<Float>) {
        func encoded(_ value: Float) -> CGFloat {
            let value = min(max(value, 0), 1)
            return CGFloat(value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)
        }
        self.init(red: encoded(color.x), green: encoded(color.y), blue: encoded(color.z), alpha: 1)
    }
}

// MARK: - Scene

extension ARFenceKitModels {
    // Turning about the vertical only: simd_quatf(from:to:) may roll the piece over when a run points along -x.
    static func orientation(along direction: SIMD2<Float>) -> simd_quatf {
        simd_quatf(angle: atan2(-direction.y, direction.x), axis: .init(0, 1, 0))
    }

    // Remembers what a post was made as, so an unchanged post is left alone.
    struct PlacedPostComponent: Component {
        let post: ARFenceKitLayout.PlacedPost
    }

    func makePost(_ post: ARFenceKitLayout.PlacedPost) -> ModelEntity? {
        do {
            let piece = piece(.post(post.role))
            // The post itself reaches as far to both sides; fittings stand further out on +x.
            let shape = Shape(clipX: post.isBare ? -piece.min.x : nil, mirroredAboutX: post.mirrored ? 0 : nil)
            let model = try makeModel(.post(post.role), shape: shape)
            model.orientation = Self.orientation(along: post.direction)
            model.components.set(FencePostTagComponent())
            model.components.set(PlacedPostComponent(post: post))
            // At least a finger wide to touch.
            let size = SIMD3<Float>(max(piece.extents.x, 0.12), piece.extents.y, max(piece.extents.z, 0.12))
            var center = piece.center
            center.x = post.mirrored ? -center.x : center.x
            model.components.set(CollisionComponent(shapes: [.generateBox(size: size).offsetBy(translation: center)]))
            return model
        } catch {
            print("Failed to make kit post: \(error.localizedDescription)")
            return nil
        }
    }

    // A panel or gate as the rest of the screen knows it: tagged root, touch box, one model.
    func makeSection(
        _ id: PieceID,
        shape: Shape,
        length: Float,
        startPostId: UUID,
        endPostId: UUID,
        startAlongRunXZ: Float,
    ) -> Entity? {
        do {
            let piece = piece(id)
            let model = try makeModel(id, shape: shape)
            let root = Entity()
            root.components.set(FencePanelTagComponent())
            root.components.set(
                FencePanelMetadataComponent(
                    startPostId: startPostId,
                    endPostId: endPostId,
                    isGate: id != .panel,
                    baseSegmentLengthXZ: id == .panel ? kit.sectionWidth : length,
                    segmentStartAlongRunXZ: startAlongRunXZ,
                    segmentLengthAlongRunXZ: length,
                )
            )
            let touchBox = Entity()
            touchBox.components.set(
                CollisionComponent(shapes: [.generateBox(size: .init(length, piece.extents.y, max(piece.extents.z, 0.02)))])
            )
            touchBox.position = .init(length / 2, piece.center.y + shape.slope * length / 2, piece.center.z * (shape.mirroredZ ? -1 : 1))
            root.addChild(touchBox)
            root.addChild(model)
            return root
        } catch {
            print("Failed to make kit section: \(error.localizedDescription)")
            return nil
        }
    }

    /// The panels and line posts between two points. The posts at the ends are the caller's.
    func makeStretch(
        from start: SIMD3<Float>,
        to end: SIMD3<Float>,
        startPostId: UUID,
        endPostId: UUID,
        offsetAlongRunXZ: Float,
        facingFlipped: Bool,
    ) -> FenceRunBuildResult {
        let anchor = AnchorEntity()
        let delta = end - start
        let length = simd_length(SIMD2(delta.x, delta.z))
        guard length > ARCommon.arFenceEpsilon else {
            return FenceRunBuildResult(anchor: anchor, panelRoots: [], generatedPosts: [])
        }
        let direction = SIMD2(delta.x, delta.z) / length
        let slope = delta.y / length
        let stretch = layout.stretch(length: length)

        let panels = stretch.panels.compactMap { panel -> Entity? in
            let isCut = panel.length < kit.sectionWidth
            let root = makeSection(
                .panel,
                shape: Shape(clipX: isCut ? panel.length : nil, mirroredZ: facingFlipped, slope: slope),
                length: panel.length,
                startPostId: startPostId,
                endPostId: endPostId,
                startAlongRunXZ: offsetAlongRunXZ + panel.start,
            )
            root?.position = start + delta * (panel.start / length)
            root?.orientation = Self.orientation(along: direction)
            return root
        }
        let posts = stretch.linePosts.compactMap { along -> ModelEntity? in
            let post = makePost(.init(role: .line, direction: direction, mirrored: false))
            post?.position = start + delta * (along / length)
            return post
        }
        (panels + posts).forEach { anchor.addChild($0) }
        return FenceRunBuildResult(anchor: anchor, panelRoots: panels, generatedPosts: posts)
    }

    /// A gate at its true width, from the gate's start along +x.
    func makeGate(
        index: Int,
        startPostId: UUID,
        endPostId: UUID,
        startAlongRunXZ: Float,
        slope: Float,
        hingeFlipped: Bool,
        facingFlipped: Bool,
    ) -> Entity {
        let root = Entity()
        let width = kit.gates[index].width
        let shape = Shape(mirroredAboutX: hingeFlipped ? width / 2 : nil, mirroredZ: facingFlipped, slope: slope)
        if let gate = makeSection(
            .gate(index),
            shape: shape,
            length: width,
            startPostId: startPostId,
            endPostId: endPostId,
            startAlongRunXZ: startAlongRunXZ,
        ) {
            root.addChild(gate)
        }
        return root
    }
}
