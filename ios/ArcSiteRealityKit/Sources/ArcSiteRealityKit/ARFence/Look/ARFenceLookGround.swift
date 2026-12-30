//
//  ARFenceLookGround.swift
//  ArcSiteRealityKit
//
//  The ground the sun's shadow falls on: a net a little under the fence that follows it up and down. It hides whatever
//  is below it, so it must never lie above the foot of a post.
//

import RealityKit
import simd

struct ARFenceLookGround {
    static let gap: Float = 0.01
    private static let cell: Float = 0.25
    private static let maximumCells: Float = 64

    private struct Line {
        let start: SIMD3<Float>
        let end: SIMD3<Float>

        // The height of its nearest point, and how far that is.
        func nearest(to point: SIMD2<Float>) -> (height: Float, distance: Float) {
            let a = SIMD2(start.x, start.z)
            let along = SIMD2(end.x, end.z) - a
            let length = simd_length_squared(along)
            let t = length > 1e-6 ? simd_clamp(simd_dot(point - a, along) / length, 0, 1) : 0
            return (start.y + (end.y - start.y) * t, simd_distance(point, a + along * t))
        }
    }

    private let lines: [Line]
    private let origin: SIMD2<Float>
    private let step: SIMD2<Float>
    private let columns: Int
    private let rows: Int
    private var heights = [Float]()

    /// nil without a post. `margin` is how far the ground reaches beyond the fence.
    init?(document: ARFenceCore.Document, target: SIMD3<Float>? = nil, margin: Float) {
        var lines = document.posts.values.map { Line(start: $0.position, end: $0.position) }
        guard !lines.isEmpty else { return nil }
        lines += document.segmentRunIndexes.keys.compactMap { key in
            guard let start = document.posts[key.startPostId], let end = document.posts[key.endPostId] else { return nil }
            return Line(start: start.position, end: end.position)
        }
        lines += target.map { [Line(start: $0, end: $0)] } ?? []
        self.lines = lines
        let ends = lines.flatMap { [SIMD2($0.start.x, $0.start.z), SIMD2($0.end.x, $0.end.z)] }
        let low = ends.reduce(ends[0], simd_min) - margin
        let size = ends.reduce(ends[0], simd_max) + margin - low
        let cells = simd_min(simd_max((size / Self.cell).rounded(.up), .one), SIMD2(repeating: Self.maximumCells))
        origin = low
        step = size / cells
        (columns, rows) = (Int(cells.x) + 1, Int(cells.y) + 1)
        heights = (0..<(columns * rows)).map { index in
            Self.height(at: low + SIMD2(Float(index % columns), Float(index / columns)) * step, lines: lines) - Self.gap
        }
        keepBelowTheFence()
    }

    // Mostly the nearest part of the fence, going over softly from one level to another.
    private static func height(at point: SIMD2<Float>, lines: [Line]) -> Float {
        var (sum, weights) = (Float(0), Float(0))
        for line in lines {
            let (height, distance) = line.nearest(to: point)
            let weight = 1 / pow(max(distance, 0.01), 4)
            sum += height * weight
            weights += weight
        }
        return sum / weights
    }

    // Between its knots the net is straight, which in a dip would be too high.
    private mutating func keepBelowTheFence() {
        for line in lines {
            let count = Int((simd_distance(line.start, line.end) / Self.cell * 2).rounded(.up))
            for index in 0...count {
                let point = line.start + (line.end - line.start) * (count > 0 ? Float(index) / Float(count) : 0)
                let above = height(at: SIMD2(point.x, point.z)) - (point.y - Self.gap)
                if above > 0 {
                    corners(around: SIMD2(point.x, point.z)).indices.forEach { heights[$0] -= above }
                }
            }
        }
    }

    private func corners(around point: SIMD2<Float>) -> (indices: [Int], part: SIMD2<Float>) {
        let at = simd_clamp((point - origin) / step, .zero, SIMD2(Float(columns - 1), Float(rows - 1)))
        let column = min(Int(at.x), columns - 2)
        let row = min(Int(at.y), rows - 2)
        let first = row * columns + column
        return ([first, first + 1, first + columns, first + columns + 1], at - SIMD2(Float(column), Float(row)))
    }

    /// The height of the net itself.
    func height(at point: SIMD2<Float>) -> Float {
        let (indices, part) = corners(around: point)
        let h = indices.map { heights[$0] }
        // The two triangles of a cell meet between its second and third corner.
        return part.x + part.y <= 1
            ? h[0] + (h[1] - h[0]) * part.x + (h[2] - h[0]) * part.y
            : h[3] + (h[2] - h[3]) * (1 - part.x) + (h[1] - h[3]) * (1 - part.y)
    }

    func makeMesh() throws -> MeshResource {
        var descriptor = MeshDescriptor(name: "ARFenceLookGround")
        descriptor.positions = MeshBuffer(heights.enumerated().map { index, height in
            let point = origin + SIMD2(Float(index % columns), Float(index / columns)) * step
            return SIMD3(point.x, height, point.y)
        })
        descriptor.normals = MeshBuffer([SIMD3<Float>](repeating: [0, 1, 0], count: heights.count))
        descriptor.primitives = .triangles((0..<(rows - 1)).flatMap { row in
            (0..<(columns - 1)).flatMap { column -> [UInt32] in
                let first = UInt32(row * columns + column)
                let below = first + UInt32(columns)
                return [first, below, first + 1, first + 1, below, below + 1]
            }
        })
        return try MeshResource.generate(from: [descriptor])
    }
}
