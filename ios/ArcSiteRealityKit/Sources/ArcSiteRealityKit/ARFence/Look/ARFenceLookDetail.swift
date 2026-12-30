//
//  ARFenceLookDetail.swift
//  ArcSiteRealityKit
//
//  Dark board edges and wood grain, drawn over the kit's plain colours until the engine's kits bring their own. Every
//  flat face gets coordinates of its own here; ARFenceLookDetail.metal draws on them.
//

import CoreGraphics
import Foundation
import Metal
import RealityKit
import simd

enum ARFenceLookDetail {
    // Must match ARFenceLookDetail.metal.
    static let unit: Float = 0.002
    static let maximumUnits: Float = 1023

    /// The part with a face's size, and where on it a corner lies, packed in each uv:
    ///   u = units across + (0.25 ... 0.75) + 1024 * (seed 0 ... 7, + 8 when the face is not flat)
    ///   v = units along + (0.25 ... 0.75)
    /// The whole numbers are the same all over a face, so the uvs can be cut, mirrored and sheared like any others.
    static func withFaceCoordinates(_ part: ARFenceKit.Part) -> ARFenceKit.Part {
        var part = part
        for (index, triangles) in faces(of: part).enumerated() {
            let vertices = Set(triangles.map(Int.init)).sorted()
            let positions = vertices.map { part.vertices[$0].position }
            let normal = part.vertices[vertices[0]].normal
            let isFlat = vertices.allSatisfy { simd_dot(part.vertices[$0].normal, normal) > 0.999 }

            // The tightest box around the face has a side along one of its edges.
            var best: (area: Float, corners: [SIMD2<Float>], size: SIMD2<Float>)?
            for start in stride(from: 0, to: triangles.count, by: 3) {
                for corner in 0..<3 {
                    let edge = part.vertices[Int(triangles[start + (corner + 1) % 3])].position - part.vertices[Int(triangles[start + corner])].position
                    guard simd_length(edge) > 1e-5 else { continue }
                    let along = simd_normalize(edge)
                    let across = simd_cross(normal, along)
                    let points = positions.map { SIMD2(simd_dot($0, across), simd_dot($0, along)) }
                    let low = points.reduce(points[0], simd_min)
                    let size = points.reduce(points[0], simd_max) - low
                    if size.x * size.y < best?.area ?? .infinity {
                        best = (size.x * size.y, points.map { $0 - low }, size)
                    }
                }
            }
            guard var (_, corners, size) = best else { continue }
            if size.x > size.y {  // the grain runs along the board
                size = SIMD2(size.y, size.x)
                corners = corners.map { SIMD2($0.y, $0.x) }
            }
            let units = simd_clamp((size / unit).rounded(.toNearestOrEven), SIMD2(repeating: 1), SIMD2(maximumUnits, 4 * maximumUnits))
            let seed = Float(index * 5 % 8 + (isFlat ? 0 : 8))
            for (vertex, corner) in zip(vertices, corners) {
                part.vertices[vertex].uv = units + 0.25 + corner / simd_max(size, SIMD2(repeating: 1e-5)) / 2 + SIMD2(1024 * seed, 0)
            }
        }
        return part
    }

    // Faces share no vertices, so each is the triangles that hang together.
    private static func faces(of part: ARFenceKit.Part) -> [[UInt32]] {
        var parents = Array(part.vertices.indices)
        func root(_ index: UInt32) -> Int {
            var index = Int(index)
            while parents[index] != index {
                parents[index] = parents[parents[index]]
                index = parents[index]
            }
            return index
        }
        for start in stride(from: 0, to: part.indices.count, by: 3) {
            parents[root(part.indices[start + 1])] = root(part.indices[start])
            parents[root(part.indices[start + 2])] = root(part.indices[start])
        }
        var order = [Int: Int]()
        var faces = [[UInt32]]()
        for start in stride(from: 0, to: part.indices.count, by: 3) {
            let face = order[root(part.indices[start])] ?? faces.count
            if face == faces.count {
                order[root(part.indices[start])] = face
                faces.append([])
            }
            faces[face] += part.indices[start..<(start + 3)]
        }
        return faces
    }

    // Made once and then only given other values: RealityKit never lets go of what it makes for a new CustomMaterial,
    // some 200 KB for every step of a slider.
    private static var blank: CustomMaterial?

    static func material(_ base: PhysicallyBasedMaterial, look: ARFenceLook, isWood: Bool) throws -> RealityKit.Material {
        var material = try blank ?? CustomMaterial(
            surfaceShader: .init(named: "lookDetailSurface", in: makeShaderLibrary()),
            lightingModel: .clearcoat
        )
        blank = material
        material.baseColor.tint = base.baseColor.tint
        material.metallic.scale = base.metallic.scale
        material.roughness.scale = base.roughness.scale
        material.specular.scale = base.specular.scale
        material.clearcoat.scale = base.clearcoat.scale
        let grain = isWood ? Self.grain : nil
        material.custom.value = SIMD4(Float(look[.boardEdges]), Float(look[.boardEdgeWidth]) / 1000, grain == nil ? 0 : Float(look[.woodGrain]), 0)
        material.custom.texture = grain.map { .init($0) }
        return material
    }

    enum ShaderError: LocalizedError {
        case noMetalDevice
        case libraryUnavailable

        var errorDescription: String? {
            switch self {
            case .noMetalDevice:
                return "No Metal device."
            case .libraryUnavailable:
                return "The module's metal library is unavailable."
            }
        }
    }

    // Asked for once: the material above is kept.
    static func makeShaderLibrary() throws -> MTLLibrary {
        guard let device = MTLCreateSystemDefaultDevice() else { throw ShaderError.noMetalDevice }
        // The first bundle that has a library is not enough: an app's own library would be found in Bundle.main.
        let library = Bundle.arcsiteRealityMetalCandidates.lazy
            .compactMap { try? device.makeDefaultLibrary(bundle: $0) }
            .first { $0.functionNames.contains("lookDetailSurface") }
        guard let library else { throw ShaderError.libraryUnavailable }
        return library
    }

    // MARK: - Grain

    /// 0.5 m across and 2 m along the board; tiles both ways, middle grey on average.
    private(set) static var grain: TextureResource?
    private static var waitingForGrain = [ObjectIdentifier: () -> Void]()

    /// Calls back on the main thread, once for each owner that asked while it was being made.
    static func makeGrain(for owner: AnyObject, _ completion: @escaping () -> Void) {
        let isMaking = !waitingForGrain.isEmpty
        waitingForGrain[ObjectIdentifier(owner)] = completion
        guard !isMaking else { return }
        Task { @MainActor in
            let image = await Task.detached(priority: .userInitiated) { grainImage() }.value
            grain = image.flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .raw)) }
            let waiting = waitingForGrain.values
            waitingForGrain = [:]
            waiting.forEach { $0() }
        }
    }

    static func grainPixels(width: Int, height: Int) -> [UInt8] {
        var values = [Float](repeating: 0, count: width * height)
        // Smooth noise over a lattice of so many cells, which wraps around.
        func add(_ weight: Float, cells: SIMD2<Int>, seed: UInt64) {
            var random = seed
            let knots = (0..<(cells.x * cells.y)).map { _ -> Float in
                random = random &* 6364136223846793005 &+ 1442695040888963407
                return Float(random >> 40) / Float(1 << 24) * 2 - 1
            }
            func place(_ index: Int, _ count: Int, _ cells: Int) -> (Int, Int, Float) {
                let at = Float(index) / Float(count) * Float(cells)
                let t = at - at.rounded(.down)
                return (Int(at), (Int(at) + 1) % cells, t * t * (3 - 2 * t))
            }
            let columns = (0..<width).map { place($0, width, cells.x) }
            for y in 0..<height {
                let (top, bottom, down) = place(y, height, cells.y)
                for x in 0..<width {
                    let (left, right, across) = columns[x]
                    let upper = knots[top * cells.x + left] * (1 - across) + knots[top * cells.x + right] * across
                    let lower = knots[bottom * cells.x + left] * (1 - across) + knots[bottom * cells.x + right] * across
                    values[y * width + x] += weight * (upper * (1 - down) + lower * down)
                }
            }
        }
        // Year rings, bent by slow noise into the long arches of a flat-sawn board, then fibres.
        add(1.6, cells: [4, 2], seed: 1)
        add(0.35, cells: [11, 6], seed: 2)
        for index in values.indices {
            let rings = 9 * Float(index % width) / Float(width) + values[index]
            let phase = rings - rings.rounded(.down)
            values[index] = 0.5 - 1.3 * pow(phase, 3) * min((1 - phase) * 6, 1)
        }
        add(0.35, cells: [30, 3], seed: 3)
        add(0.3, cells: [130, 9], seed: 4)
        add(0.25, cells: [330, 22], seed: 5)

        let mean = values.reduce(0, +) / Float(values.count)
        let spread = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(values.count)).squareRoot()
        return values.map { UInt8(min(max(0.5 + ($0 - mean) / spread * 0.16, 0), 1) * 255 + 0.5) }
    }

    private static func grainImage() -> CGImage? {
        let (width, height) = (1024, 1024)
        guard let provider = CGDataProvider(data: Data(grainPixels(width: width, height: height)) as CFData),
              let space = CGColorSpace(name: CGColorSpace.linearGray) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
