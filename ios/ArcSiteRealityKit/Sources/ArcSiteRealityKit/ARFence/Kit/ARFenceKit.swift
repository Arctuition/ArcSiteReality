//
//  ARFenceKit.swift
//  ArcSiteRealityKit
//
//  Reads a fence kit: one fence style, colour and height as meshes, written by the engine. The format is described in
//  docs/fence-kit.md. Only Foundation and simd may be imported here.
//

import Foundation
import simd

struct ARFenceKit {
    enum Mask: String, Codable, CaseIterable {
        case chainLink = "chain_link"
        case lattice
    }

    struct Material: Decodable {
        let name: String
        let baseColor: SIMD3<Float>  // linear
        let metallic: Float
        let roughness: Float
        let mask: Mask?
        let alphaCutoff: Float
    }

    struct Vertex {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var uv: SIMD2<Float>
    }

    // The triangles of one material.
    struct Part {
        var material: Int
        var vertices: [Vertex]
        var indices: [UInt32]
    }

    // min and max are measured from the vertices, not taken from the file.
    struct Piece {
        let parts: [Part]
        let min: SIMD3<Float>
        let max: SIMD3<Float>

        var extents: SIMD3<Float> { max - min }
        var center: SIMD3<Float> { (min + max) / 2 }
    }

    enum PostRole: String, CaseIterable {
        case line, end, corner, gate
    }

    struct Gate {
        let leaf: ARFenceCore.GateLeaf
        let widthFt: Double
        let width: Float
        let piece: Piece
    }

    let styleId: String
    let material: String
    let color: String
    let heightFt: Double
    let sectionWidth: Float
    let height: Float
    let materials: [Material]
    let panel: Piece
    let posts: [PostRole: Piece]
    let gates: [Gate]

    func post(_ role: PostRole) -> Piece {
        posts[role]!  // init reads every role
    }

    /// The kit's gate a placed gate was made from.
    func gateIndex(leaf: ARFenceCore.GateLeaf, width: Float) -> Int? {
        gates.indices.min { lhs, rhs in
            func distance(_ gate: Gate) -> Float { abs(gate.width - width) + (gate.leaf == leaf ? 0 : 100) }
            return distance(gates[lhs]) < distance(gates[rhs])
        }
    }
}

// MARK: - Reading

public struct ARFenceKitError: LocalizedError {
    let reason: String
    public var errorDescription: String? { "The fence kit cannot be read: \(reason)." }
}

extension ARFenceKit {
    private static let magic = Data("AFK1".utf8)
    // A real kit is around 1 MB. These only keep a broken file from taking the app down.
    private static let maxFileSize = 64 << 20
    private static let maxCoordinate: Float = 100
    private static let maxCount = 4 << 20

    init(contentsOf url: URL) throws {
        let data: Data
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= Self.maxFileSize else { throw ARFenceKitError(reason: "it is too large") }
            data = try Data(contentsOf: url)
        } catch let error as ARFenceKitError {
            throw error
        } catch {
            throw ARFenceKitError(reason: error.localizedDescription)
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        let data = Data(data)  // indices from 0
        guard data.count >= 8, data.prefix(4) == Self.magic else { throw ARFenceKitError(reason: "it is not a fence kit") }
        let jsonLength = (4..<8).reduce(0) { $0 | Int(data[$1]) << (8 * ($1 - 4)) }
        guard jsonLength <= data.count - 8 else { throw ARFenceKitError(reason: "it is cut short") }

        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data.subdata(in: 8..<(8 + jsonLength)))
        } catch {
            throw ARFenceKitError(reason: "its description is not valid (\(error))")
        }
        guard file.version == 1 else { throw ARFenceKitError(reason: "version \(file.version) is not supported") }
        guard (0.1...50).contains(file.sectionWidth), (0.05...50).contains(file.height), file.heightFt.isFinite else {
            throw ARFenceKitError(reason: "its size makes no sense")
        }
        for material in file.materials {
            let values = [material.baseColor.x, material.baseColor.y, material.baseColor.z, material.metallic, material.roughness, material.alphaCutoff]
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw ARFenceKitError(reason: "material \(material.name) is not valid")
            }
        }

        let blob = data.subdata(in: (8 + jsonLength)..<data.count)
        func piece(_ json: File.Piece, _ name: String) throws -> Piece {
            try Self.readPiece(json, name: name, blob: blob, materialCount: file.materials.count)
        }
        styleId = file.styleId
        material = file.material
        color = file.color
        heightFt = file.heightFt
        sectionWidth = file.sectionWidth
        height = file.height
        materials = file.materials
        panel = try piece(file.panel, "panel")
        posts = [
            .line: try piece(file.posts.line, "line post"),
            .end: try piece(file.posts.end, "end post"),
            .corner: try piece(file.posts.corner, "corner post"),
            .gate: try piece(file.posts.gate, "gate post"),
        ]
        gates = try (file.gates ?? []).compactMap { gate in
            // A kind of gate this plugin cannot place is not offered.
            guard let leaf = ARFenceCore.GateLeaf(outputName: gate.type) else { return nil }
            guard (0.1...50).contains(gate.width), gate.widthFt.isFinite else {
                throw ARFenceKitError(reason: "a gate's width makes no sense")
            }
            return Gate(leaf: leaf, widthFt: gate.widthFt, width: gate.width, piece: try piece(gate.piece, "gate"))
        }
    }

    private static func readPiece(_ json: File.Piece, name: String, blob: Data, materialCount: Int) throws -> Piece {
        func fail(_ reason: String) -> ARFenceKitError { ARFenceKitError(reason: "\(name): \(reason)") }

        // Every read goes through here, so no offset or count from the file is used unchecked.
        func read<T: Numeric>(_ type: T.Type, count: Int, at offset: Int) throws -> [T] {
            let byteCount = count * MemoryLayout<T>.stride
            guard offset >= 0, offset <= blob.count, byteCount <= blob.count - offset else {
                throw fail("its data lies outside the file")
            }
            var values = [T](repeating: 0, count: count)
            _ = values.withUnsafeMutableBytes { blob.copyBytes(to: $0, from: offset..<(offset + byteCount)) }
            return values
        }
        func readVectors(count: Int, at offset: Int) throws -> [SIMD3<Float>] {
            let values = try read(Float.self, count: count * 3, at: offset)
            return (0..<count).map { SIMD3(values[$0 * 3], values[$0 * 3 + 1], values[$0 * 3 + 2]) }
        }

        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        let parts = try json.parts.compactMap { part -> Part? in
            guard (0..<materialCount).contains(part.material) else { throw fail("material \(part.material) does not exist") }
            guard (0...maxCount).contains(part.indexCount), (0...maxCount).contains(part.vertexCount), part.indexCount % 3 == 0 else {
                throw fail("its counts make no sense")
            }
            guard part.indexCount > 0 else { return nil }
            let positions = try readVectors(count: part.vertexCount, at: part.positions)
            let normals = try readVectors(count: part.vertexCount, at: part.normals)
            let uvs = try read(Float.self, count: part.vertexCount * 2, at: part.uvs)
            let indices = try read(UInt32.self, count: part.indexCount, at: part.indices)
            guard indices.allSatisfy({ $0 < part.vertexCount }) else { throw fail("an index points past its vertices") }
            guard uvs.allSatisfy(\.isFinite) else { throw fail("a vertex is not valid") }
            let vertices = try positions.indices.map { index -> Vertex in
                let (position, normal) = (positions[index], normals[index])
                for axis in 0..<3 {
                    guard abs(position[axis]) <= maxCoordinate, normal[axis].isFinite else { throw fail("a vertex is not valid") }
                }
                low = simd_min(low, position)
                high = simd_max(high, position)
                return Vertex(position: position, normal: normal, uv: SIMD2(uvs[index * 2], uvs[index * 2 + 1]))
            }
            return Part(material: part.material, vertices: vertices, indices: indices)
        }
        guard !parts.isEmpty else { throw fail("it has no triangles") }
        return Piece(parts: parts, min: low, max: high)
    }

    private struct File: Decodable {
        struct Part: Decodable {
            let material: Int
            let vertexCount: Int
            let indexCount: Int
            let positions: Int
            let normals: Int
            let uvs: Int
            let indices: Int
        }

        struct Piece: Decodable {
            let parts: [Part]
        }

        struct Posts: Decodable {
            let line: Piece
            let end: Piece
            let corner: Piece
            let gate: Piece
        }

        struct Gate: Decodable {
            let type: String
            let widthFt: Double
            let width: Float
            let piece: Piece
        }

        let version: Int
        let styleId: String
        let material: String
        let color: String
        let heightFt: Double
        let sectionWidth: Float
        let height: Float
        let materials: [Material]
        let panel: Piece
        let posts: Posts
        let gates: [Gate]?
    }
}

private extension ARFenceCore.GateLeaf {
    init?(outputName: String) {
        guard let leaf = [Self.single, .double].first(where: { $0.outputName == outputName }) else { return nil }
        self = leaf
    }
}
