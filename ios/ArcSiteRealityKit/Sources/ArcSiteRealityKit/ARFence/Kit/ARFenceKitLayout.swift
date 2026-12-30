//
//  ARFenceKitLayout.swift
//  ArcSiteRealityKit
//
//  Which kit pieces stand where. Only Foundation and simd may be imported here.
//

import Foundation
import simd

struct ARFenceKitLayout {
    let sectionWidth: Float
    // Along the run. Two posts closer than this would stand in each other.
    let postWidth: Float

    struct Panel: Equatable {
        let start: Float
        let length: Float
    }

    struct Stretch: Equatable {
        var panels = [Panel]()
        var linePosts = [Float]()
    }

    // `direction` is where the piece's +x points, in world x and z. A post's +x side is the side its fence is on;
    // `mirrored` posts have it behind them, which keeps their front in front (a half turn would not).
    struct PlacedPost: Equatable {
        var role: ARFenceKit.PostRole
        var direction: SIMD2<Float>
        var mirrored: Bool
        // No fence on its +x side, so none of the fittings that hold one (chain link's tension bar).
        var isBare = false

        static let alone = PlacedPost(role: .end, direction: .init(1, 0), mirrored: false, isBare: true)
    }

    // A run that turns less than this passes through a line post. Hand-placed posts are never quite in line.
    private static let cornerAngle: Float = 10 * .pi / 180

    // The fence between two posts: whole sections from the start, the last one cut to fit. When less than two post
    // widths are left, a line post would stand against the end post, so the last two sections share the length. Leaving
    // that post out would open a gap: many panels stop at the post's face.
    func stretch(length: Float) -> Stretch {
        let epsilon: Float = 1e-3
        let count = Int((length + epsilon) / sectionWidth)
        var lengths = [Float](repeating: sectionWidth, count: count)
        let left = length - Float(count) * sectionWidth
        if left > epsilon {
            if count > 0, left <= postWidth * 2 {
                lengths[count - 1] = (sectionWidth + left) / 2
                lengths.append(lengths[count - 1])
            } else {
                lengths.append(left)
            }
        }
        var result = Stretch()
        var start: Float = 0
        for panelLength in lengths {
            if start > 0 {
                result.linePosts.append(start)
            }
            result.panels.append(Panel(start: start, length: panelLength))
            start += panelLength
        }
        return result
    }

    // The posts the user placed, by post id.
    func placedPosts(in document: ARFenceCore.Document) -> [UUID: PlacedPost] {
        var result = document.posts.mapValues { _ in PlacedPost.alone }
        for run in document.runs {
            let isClosed = run.count > 2 && run.first == run.last
            for (index, id) in run.enumerated() {
                if isClosed, index == run.count - 1 { continue }
                let previous = index > 0 ? run[index - 1] : (isClosed ? run[run.count - 2] : nil)
                let next = index + 1 < run.count ? run[index + 1] : nil
                result[id] = placedPost(id, previous: previous, next: next, in: document)
            }
        }
        return result
    }

    private func placedPost(_ id: UUID, previous: UUID?, next: UUID?, in document: ARFenceCore.Document) -> PlacedPost {
        let arriving = previous.flatMap { direction(from: $0, to: id, in: document) }
        let leaving = next.flatMap { direction(from: id, to: $0, in: document) }

        // The gate post's fence is on the side away from its gate.
        if let leaving, let next, gateTouches(.init(startPostId: id, endPostId: next), atStart: true, in: document) {
            let hasFence = previous.map { !gateTouches(.init(startPostId: $0, endPostId: id), atStart: false, in: document) } ?? false
            return PlacedPost(role: .gate, direction: arriving ?? leaving, mirrored: true, isBare: !hasFence)
        }
        if let arriving, let previous, gateTouches(.init(startPostId: previous, endPostId: id), atStart: false, in: document) {
            return PlacedPost(role: .gate, direction: leaving ?? arriving, mirrored: false, isBare: leaving == nil)
        }
        switch (arriving, leaving) {
        case (let arriving?, let leaving?):
            let turns = simd_dot(arriving, leaving) < cos(Self.cornerAngle)
            return PlacedPost(role: turns ? .corner : .line, direction: leaving, mirrored: false)
        case (nil, let leaving?):
            return PlacedPost(role: .end, direction: leaving, mirrored: false)
        case (let arriving?, nil):
            return PlacedPost(role: .end, direction: arriving, mirrored: true)
        case (nil, nil):
            return .alone
        }
    }

    private func gateTouches(_ key: ARFenceCore.SegmentKey, atStart: Bool, in document: ARFenceCore.Document) -> Bool {
        guard let spec = document.gate(on: key)?.spec,
              let start = document.posts[key.startPostId]?.position,
              let end = document.posts[key.endPostId]?.position else { return false }
        let length = simd_length(SIMD2(end.x - start.x, end.z - start.z))
        let center = spec.resolve(runLengthXZ: length, tolerance: postWidth).center
        let gap = atStart ? center - spec.gateWidth / 2 : length - center - spec.gateWidth / 2
        return gap <= postWidth
    }

    private func direction(from start: UUID, to end: UUID, in document: ARFenceCore.Document) -> SIMD2<Float>? {
        guard let start = document.posts[start]?.position, let end = document.posts[end]?.position else { return nil }
        let delta = SIMD2(end.x - start.x, end.z - start.z)
        let length = simd_length(delta)
        return length > 1e-6 ? delta / length : nil
    }
}
