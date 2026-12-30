//
//  ARFenceClipper.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/5/10.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import simd

enum ARFenceClipper {
    /// The part of a kit piece's triangles up to clipX, with its material and uvs.
    static func clipped(_ part: ARFenceKit.Part, clipX: Float) -> ARFenceKit.Part {
        var accumulator = MeshAccumulator()
        for start in stride(from: 0, to: part.indices.count - 2, by: 3) {
            let triangle = part.indices[start..<(start + 3)].map { index -> Vertex in
                let vertex = part.vertices[Int(index)]
                return Vertex(position: vertex.position, normal: vertex.normal, uv: vertex.uv)
            }
            accumulator.appendClippedTriangle(triangle, clipX: clipX)
        }
        let vertices = accumulator.positions.indices.map {
            ARFenceKit.Vertex(position: accumulator.positions[$0], normal: accumulator.normals[$0], uv: accumulator.uvs[$0])
        }
        return ARFenceKit.Part(material: part.material, vertices: vertices, indices: accumulator.indices)
    }
}

private struct Vertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var uv: SIMD2<Float>

    func interpolated(to other: Vertex, t: Float) -> Vertex {
        let normalValue = simd_normalize(normal + (other.normal - normal) * t)
        return Vertex(
            position: position + (other.position - position) * t,
            normal: normalValue.allFinite ? normalValue : normal,
            uv: uv + (other.uv - uv) * t
        )
    }
}

private struct MeshAccumulator {
    var positions = [SIMD3<Float>]()
    var normals = [SIMD3<Float>]()
    var uvs = [SIMD2<Float>]()
    var indices = [UInt32]()

    mutating func appendClippedTriangle(_ triangle: [Vertex], clipX: Float) {
        let polygon = clip(polygon: triangle, clipX: clipX)
        guard polygon.count >= 3 else { return }

        for index in 1..<(polygon.count - 1) {
            appendTriangle(polygon[0], polygon[index], polygon[index + 1])
        }
    }

    private func clip(polygon: [Vertex], clipX: Float) -> [Vertex] {
        guard !polygon.isEmpty else { return [] }

        var result = [Vertex]()
        var previous = polygon[polygon.count - 1]
        var previousInside = isInside(previous, clipX: clipX)

        for current in polygon {
            let currentInside = isInside(current, clipX: clipX)

            if currentInside {
                if !previousInside {
                    result.append(intersection(from: previous, to: current, clipX: clipX))
                }
                result.append(current)
            } else if previousInside {
                result.append(intersection(from: previous, to: current, clipX: clipX))
            }

            previous = current
            previousInside = currentInside
        }

        return result
    }

    private func isInside(_ vertex: Vertex, clipX: Float) -> Bool {
        vertex.position.x <= clipX + ARCommon.arFenceEpsilon
    }

    private func intersection(from start: Vertex, to end: Vertex, clipX: Float) -> Vertex {
        let delta = end.position.x - start.position.x
        guard abs(delta) > ARCommon.arFenceNormalizationEpsilon else { return start }
        let t = min(max((clipX - start.position.x) / delta, 0), 1)
        return start.interpolated(to: end, t: t)
    }

    private mutating func appendTriangle(_ a: Vertex, _ b: Vertex, _ c: Vertex) {
        let startIndex = UInt32(positions.count)
        let faceNormal = makeFaceNormal(a.position, b.position, c.position)

        for vertex in [a, b, c] {
            positions.append(vertex.position)
            normals.append(vertex.normal.allFinite ? vertex.normal : faceNormal)
            uvs.append(vertex.uv)
        }

        indices.append(contentsOf: [startIndex, startIndex + 1, startIndex + 2])
    }

    private func makeFaceNormal(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
        let normal = simd_cross(b - a, c - a)
        let length = simd_length(normal)
        return length > ARCommon.arFenceNormalizationEpsilon ? normal / length : .init(0, 1, 0)
    }
}

private extension SIMD3 where Scalar == Float {
    var allFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite
    }
}
