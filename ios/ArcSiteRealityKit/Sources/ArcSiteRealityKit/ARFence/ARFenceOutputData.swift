//
//  ARFenceOutputData.swift
//  ArcSite
//
//  Created by Joey Zhu on 2026/5/16.
//  Copyright © 2026 Arctuition, Inc. All rights reserved.
//

import RealityKit
import SceneKit

@objc(ARFenceOutputMaterial)
enum ARFenceMaterial: Int {
    case unknown
    case wood
    case vinyl
    case chainlink
    case other
    
    var appEventValue: String {
        switch self {
        case .unknown:
            return "unknown"
        case .wood:
            return "wood"
        case .vinyl:
            return "vinyl"
        case .chainlink:
            return "chainlink"
        case .other:
            return "other"
        }
    }

    // The engine's name for a fence material.
    init(kitMaterial: String) {
        switch kitMaterial {
        case "wood": self = .wood
        case "vinyl": self = .vinyl
        case "chainlink": self = .chainlink
        default: self = .other
        }
    }
}

@objcMembers
final class ARFenceSnapshot: NSObject {
    /// Use `position.SCNVector3Value`.
    let position: NSValue
    /// Use `forward.SCNVector3Value`.
    let forward: NSValue
    let images: [UIImage]
    
    @nonobjc init(position: SIMD3<Float>, forward: SIMD3<Float>, images: [UIImage]) {
        self.position = NSValue(scnVector3: SCNVector3(position.x, position.y, position.z))
        self.forward = NSValue(scnVector3: SCNVector3(forward.x, forward.y, forward.z))
        self.images = images
    }

    @nonobjc static func makeSnapshots(
        from snapshots: [(UIImage, simd_float4x4)],
        clusterRadius: Float = 0.5,
    ) -> [ARFenceSnapshot] {
        struct Cluster {
            var positions: [SIMD3<Float>]
            var forwards: [SIMD3<Float>]
            var images: [UIImage]
            var centroid: SIMD3<Float>
        }

        var clusters = [Cluster]()
        for (image, transform) in snapshots {
            let position = SIMD3<Float>(
                transform.columns.3.x,
                transform.columns.3.y,
                transform.columns.3.z
            )
            let forward = Self.cameraForward(from: transform)
            let best = clusters
                .enumerated()
                .map { index, cluster in (index: index, distance: simd_distance(cluster.centroid, position)) }
                .min { $0.distance < $1.distance }

            if let best, best.distance <= clusterRadius {
                let index = best.index
                clusters[index].positions.append(position)
                clusters[index].forwards.append(forward)
                clusters[index].images.append(image)
                clusters[index].centroid = clusters[index].positions.reduce(.zero, +) / Float(clusters[index].positions.count)
            } else {
                clusters.append(
                    Cluster(positions: [position], forwards: [forward], images: [image], centroid: position)
                )
            }
        }

        return clusters.map { cluster in
            ARFenceSnapshot(
                position: cluster.centroid,
                forward: averageAxialForward(cluster.forwards),
                images: cluster.images,
            )
        }
    }

    private static func cameraForward(from transform: simd_float4x4) -> SIMD3<Float> {
        let rawForward = -SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
        return normalizedOrDefault(rawForward, defaultValue: .init(0, 0, -1))
    }

    private static func averageAxialForward(_ forwards: [SIMD3<Float>]) -> SIMD3<Float> {
        guard let first = forwards.first else { return .init(0, 0, -1) }

        var doubledAngleSum = SIMD2<Float>.zero
        var projectedForwards = [SIMD2<Float>]()
        for forward in forwards {
            let projected = SIMD2<Float>(forward.x, forward.z)
            guard simd_length_squared(projected) > ARCommon.arFenceLengthSquaredEpsilon else { continue }
            let normalized = simd_normalize(projected)
            projectedForwards.append(normalized)
            let angle = atan2(normalized.y, normalized.x)
            doubledAngleSum += .init(cos(2 * angle), sin(2 * angle))
        }

        guard !projectedForwards.isEmpty else {
            return normalizedOrDefault(first, defaultValue: .init(0, 0, -1))
        }

        let axis: SIMD2<Float>
        if simd_length_squared(doubledAngleSum) > ARCommon.arFenceLengthSquaredEpsilon {
            let angle = 0.5 * atan2(doubledAngleSum.y, doubledAngleSum.x)
            axis = .init(cos(angle), sin(angle))
        } else {
            axis = projectedForwards[0]
        }

        let firstProjected = SIMD2<Float>(first.x, first.z)
        let signedAxis = simd_dot(axis, firstProjected) < 0 ? -axis : axis
        let averageY = forwards.reduce(Float(0)) { $0 + $1.y } / Float(forwards.count)
        return normalizedOrDefault(
            .init(signedAxis.x, averageY, signedAxis.y),
            defaultValue: .init(signedAxis.x, 0, signedAxis.y)
        )
    }

    private static func normalizedOrDefault(_ vector: SIMD3<Float>, defaultValue: SIMD3<Float>) -> SIMD3<Float> {
        guard simd_length_squared(vector) > ARCommon.arFenceLengthSquaredEpsilon else { return defaultValue }
        return simd_normalize(vector)
    }

}

@objcMembers
final class ARFenceGateData: NSObject {
    /// Use `position.SCNVector3Value`.
    let position: NSValue
    let width: Float
    // Deprecated: no consumer; the importer re-derives the host run geometrically.
    let runIndex: Int
    // Optional additive fields; nil keeps pre-R4 behavior.
    let doorType: String?
    let facingFlipped: NSNumber?
    let hingeFlipped: NSNumber?

    @nonobjc init(
        position: SIMD3<Float>,
        width: Float,
        runIndex: Int,
        doorType: String? = nil,
        facingFlipped: Bool? = nil,
        hingeFlipped: Bool? = nil,
    ) {
        self.position = NSValue(scnVector3: SCNVector3(position.x, position.y, position.z))
        self.width = width
        self.runIndex = runIndex
        self.doorType = doorType
        self.facingFlipped = facingFlipped.map { NSNumber(value: $0) }
        self.hingeFlipped = hingeFlipped.map { NSNumber(value: $0) }
    }

    /* Copy-with-position: every non-position field must be carried here; transformed(by:) relies on it, so a new field omitted here is silently dropped by regularization. */
    @nonobjc func withPosition(_ position: SIMD3<Float>) -> ARFenceGateData {
        ARFenceGateData(
            position: position,
            width: width,
            runIndex: runIndex,
            doorType: doorType,
            facingFlipped: facingFlipped?.boolValue,
            hingeFlipped: hingeFlipped?.boolValue,
        )
    }
}

// Per-segment values; every field is optional and falls back to the run-level value.
@objcMembers
final class ARFenceSegmentData: NSObject {
    let fenceStyle: NSNumber?
    let panelWidth: NSNumber?
    let panelHeight: NSNumber?
    let facingFlipped: NSNumber?

    @nonobjc init(
        fenceStyle: ARFenceMaterial? = nil,
        panelWidth: Float? = nil,
        panelHeight: Float? = nil,
        facingFlipped: Bool? = nil,
    ) {
        self.fenceStyle = fenceStyle.map { NSNumber(value: $0.rawValue) }
        self.panelWidth = panelWidth.map { NSNumber(value: $0) }
        self.panelHeight = panelHeight.map { NSNumber(value: $0) }
        self.facingFlipped = facingFlipped.map { NSNumber(value: $0) }
    }

    @nonobjc var isEmpty: Bool {
        fenceStyle == nil && panelWidth == nil && panelHeight == nil && facingFlipped == nil
    }
}

@objcMembers
final class ARFenceRunData: NSObject {
    let fenceStyle: ARFenceMaterial
    let panelWidth: Float
    let panelHeight: Float
    /// Use `element.SCNVector3Value`.
    let cornerPostPositions: [NSValue]
    // Optional; when present, count == cornerPostPositions.count - 1 and segments[i] overrides run-level values for the i-th corner pair.
    let segments: [ARFenceSegmentData]?
    // From the fence kit.
    let styleId: String?
    let color: String?
    let heightFt: NSNumber?

    @nonobjc init(
        fenceStyle: ARFenceMaterial,
        panelWidth: Float,
        panelHeight: Float,
        cornerPostPositions: [SIMD3<Float>],
        segments: [ARFenceSegmentData]? = nil,
        styleId: String? = nil,
        color: String? = nil,
        heightFt: Double? = nil,
    ) {
        self.fenceStyle = fenceStyle
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
        self.cornerPostPositions = cornerPostPositions.map {
            NSValue(scnVector3: SCNVector3($0.x, $0.y, $0.z))
        }
        self.segments = segments
        self.styleId = styleId
        self.color = color
        self.heightFt = heightFt.map { NSNumber(value: $0) }
    }

    /* Copy-with-positions: every non-position field must be carried here; transformed(by:) relies on it, so a new field omitted here is silently dropped by regularization. */
    @nonobjc func withCornerPostPositions(_ positions: [SIMD3<Float>]) -> ARFenceRunData {
        ARFenceRunData(
            fenceStyle: fenceStyle,
            panelWidth: panelWidth,
            panelHeight: panelHeight,
            cornerPostPositions: positions,
            segments: segments,
            styleId: styleId,
            color: color,
            heightFt: heightFt?.doubleValue,
        )
    }
}

@objcMembers
final class ARFenceOutputData: NSObject {
    let runs: [ARFenceRunData]
    let gates: [ARFenceGateData]
    let snapshots: [ARFenceSnapshot]

    var rectangularRegularized: ARFenceOutputData {
        Self.rectangularRegularized(from: self)
    }

    @nonobjc init(runs: [ARFenceRunData], gates: [ARFenceGateData], snapshots: [ARFenceSnapshot]) {
        self.runs = runs
        self.gates = gates
        self.snapshots = snapshots
    }
}

// MARK: - Codable

extension ARFenceMaterial: Codable {}

private struct ARFenceCodableVector3: Codable {
    let x: Float
    let y: Float
    let z: Float

    init(_ vector: SIMD3<Float>) {
        self.x = vector.x
        self.y = vector.y
        self.z = vector.z
    }

    init(_ vector: SCNVector3) {
        self.x = vector.x
        self.y = vector.y
        self.z = vector.z
    }

    var simdValue: SIMD3<Float> {
        SIMD3<Float>(x, y, z)
    }
}

extension ARFenceSnapshot: Codable {
    private enum CodingKeys: String, CodingKey {
        case position
        case forward
        case images
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let position = try container.decode(ARFenceCodableVector3.self, forKey: .position)
        let forward = try container.decode(ARFenceCodableVector3.self, forKey: .forward)
        self.init(position: position.simdValue, forward: forward.simdValue, images: [])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ARFenceCodableVector3(position.scnVector3Value), forKey: .position)
        try container.encode(ARFenceCodableVector3(forward.scnVector3Value), forKey: .forward)
        try container.encode([String](), forKey: .images)
    }
}

extension ARFenceGateData: Codable {
    private enum CodingKeys: String, CodingKey {
        case position
        case width
        case runIndex
        case doorType
        case facingFlipped
        case hingeFlipped
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let position = try container.decode(ARFenceCodableVector3.self, forKey: .position)
        let width = try container.decode(Float.self, forKey: .width)
        let runIndex = try container.decode(Int.self, forKey: .runIndex)
        let doorType = try container.decodeIfPresent(String.self, forKey: .doorType)
        let facingFlipped = try container.decodeIfPresent(Bool.self, forKey: .facingFlipped)
        let hingeFlipped = try container.decodeIfPresent(Bool.self, forKey: .hingeFlipped)
        self.init(
            position: position.simdValue,
            width: width,
            runIndex: runIndex,
            doorType: doorType,
            facingFlipped: facingFlipped,
            hingeFlipped: hingeFlipped,
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ARFenceCodableVector3(position.scnVector3Value), forKey: .position)
        try container.encode(width, forKey: .width)
        try container.encode(runIndex, forKey: .runIndex)
        try container.encodeIfPresent(doorType, forKey: .doorType)
        try container.encodeIfPresent(facingFlipped?.boolValue, forKey: .facingFlipped)
        try container.encodeIfPresent(hingeFlipped?.boolValue, forKey: .hingeFlipped)
    }
}

extension ARFenceSegmentData: Codable {
    private enum CodingKeys: String, CodingKey {
        case fenceStyle
        case panelWidth
        case panelHeight
        case facingFlipped
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fenceStyle = try container.decodeIfPresent(ARFenceMaterial.self, forKey: .fenceStyle)
        let panelWidth = try container.decodeIfPresent(Float.self, forKey: .panelWidth)
        let panelHeight = try container.decodeIfPresent(Float.self, forKey: .panelHeight)
        let facingFlipped = try container.decodeIfPresent(Bool.self, forKey: .facingFlipped)
        self.init(
            fenceStyle: fenceStyle,
            panelWidth: panelWidth,
            panelHeight: panelHeight,
            facingFlipped: facingFlipped,
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(fenceStyle.flatMap { ARFenceMaterial(rawValue: $0.intValue) }, forKey: .fenceStyle)
        try container.encodeIfPresent(panelWidth?.floatValue, forKey: .panelWidth)
        try container.encodeIfPresent(panelHeight?.floatValue, forKey: .panelHeight)
        try container.encodeIfPresent(facingFlipped?.boolValue, forKey: .facingFlipped)
    }
}

extension ARFenceRunData: Codable {
    private enum CodingKeys: String, CodingKey {
        case fenceStyle
        case panelWidth
        case panelHeight
        case cornerPostPositions
        case segments
        case styleId
        case color
        case heightFt
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fenceStyle = try container.decode(ARFenceMaterial.self, forKey: .fenceStyle)
        let panelWidth = try container.decode(Float.self, forKey: .panelWidth)
        let panelHeight = try container.decode(Float.self, forKey: .panelHeight)
        let cornerPostPositions = try container
            .decode([ARFenceCodableVector3].self, forKey: .cornerPostPositions)
            .map(\.simdValue)
        let segments = try container.decodeIfPresent([ARFenceSegmentData].self, forKey: .segments)
        self.init(
            fenceStyle: fenceStyle,
            panelWidth: panelWidth,
            panelHeight: panelHeight,
            cornerPostPositions: cornerPostPositions,
            segments: segments,
            styleId: try container.decodeIfPresent(String.self, forKey: .styleId),
            color: try container.decodeIfPresent(String.self, forKey: .color),
            heightFt: try container.decodeIfPresent(Double.self, forKey: .heightFt),
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fenceStyle, forKey: .fenceStyle)
        try container.encode(panelWidth, forKey: .panelWidth)
        try container.encode(panelHeight, forKey: .panelHeight)
        try container.encode(
            cornerPostPositions.map { ARFenceCodableVector3($0.scnVector3Value) },
            forKey: .cornerPostPositions
        )
        try container.encodeIfPresent(segments, forKey: .segments)
        try container.encodeIfPresent(styleId, forKey: .styleId)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(heightFt?.doubleValue, forKey: .heightFt)
    }
}

extension ARFenceOutputData: Codable {
    private enum CodingKeys: String, CodingKey {
        case runs
        case gates
        case snapshots
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let runs = try container.decode([ARFenceRunData].self, forKey: .runs)
        let gates = try container.decode([ARFenceGateData].self, forKey: .gates)
        let snapshots = try container.decode([ARFenceSnapshot].self, forKey: .snapshots)
        self.init(runs: runs, gates: gates, snapshots: snapshots)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(runs, forKey: .runs)
        try container.encode(gates, forKey: .gates)
        try container.encode(snapshots, forKey: .snapshots)
    }
}

extension ARFenceOutputData {
    @objc static func fromJSONString(_ jsonString: String) -> ARFenceOutputData? {
        guard let data = jsonString.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ARFenceOutputData.self, from: data)
    }
}

// MARK: - Regularization

private extension ARFenceOutputData {
    static func rectangularRegularized(from data: ARFenceOutputData) -> ARFenceOutputData {
        guard let transform = rectangularRegularizationTransform(from: data.runs) else { return data }

        return ARFenceOutputData(
            runs: data.runs.map { $0.transformed(by: transform) },
            gates: data.gates.map { $0.transformed(by: transform) },
            snapshots: data.snapshots.map { $0.transformed(by: transform) },
        )
    }

    static func rectangularRegularizationTransform(from runs: [ARFenceRunData]) -> simd_float4x4? {
        let positions = runs.flatMap { regularizationPositions(from: $0.cornerPostPositions.map(\.simd3Value)) }
        guard let pivot = centroid(of: positions),
              let baseAngle = rectangularRegularizationBaseAngle(from: runs) else { return nil }
        return translationMatrix(pivot) * yRotationMatrix(-baseAngle) * translationMatrix(-pivot)
    }

    static func rectangularRegularizationBaseAngle(from runs: [ARFenceRunData]) -> Float? {
        var weightedFourthAngleSum = SIMD2<Float>.zero
        var totalLength: Float = 0

        for run in runs {
            let positions = run.cornerPostPositions.map(\.simd3Value)
            for segment in regularizationSegments(from: positions) {
                weightedFourthAngleSum += SIMD2<Float>(cos(4 * segment.angle), sin(4 * segment.angle)) * segment.length
                totalLength += segment.length
            }
        }

        guard totalLength > 0, simd_length(weightedFourthAngleSum) / totalLength > 0.5 else { return nil }
        return 0.25 * atan2(weightedFourthAngleSum.y, weightedFourthAngleSum.x)
    }

    static func regularizationSegments(from positions: [SIMD3<Float>]) -> [RegularizationSegment] {
        let workingPositions = regularizationPositions(from: positions)
        let closePath = isClosed(positions)
        guard workingPositions.count >= 2 else { return [] }

        let xzPositions = workingPositions.map { SIMD2<Float>($0.x, $0.z) }
        let segmentCount = closePath ? xzPositions.count : xzPositions.count - 1
        let minimumSegmentLength = ARCommon.arFenceEpsilon
        var segments = [RegularizationSegment]()

        for index in 0..<segmentCount {
            let nextIndex = (index + 1) % xzPositions.count
            let delta = xzPositions[nextIndex] - xzPositions[index]
            let length = simd_length(delta)
            guard length > minimumSegmentLength else { continue }
            segments.append(RegularizationSegment(angle: atan2(delta.y, delta.x), length: length))
        }

        return segments
    }

    static func regularizationPositions(from positions: [SIMD3<Float>]) -> [SIMD3<Float>] {
        isClosed(positions) ? Array(positions.dropLast()) : positions
    }

    static func isClosed(_ positions: [SIMD3<Float>]) -> Bool {
        let closeTolerance = ARCommon.arFenceEpsilon
        return positions.count >= 3 && xzDistance(positions[0], positions[positions.count - 1]) <= closeTolerance
    }

    static func xzDistance(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        simd_distance(SIMD2<Float>(lhs.x, lhs.z), SIMD2<Float>(rhs.x, rhs.z))
    }

    static func centroid(of positions: [SIMD3<Float>]) -> SIMD3<Float>? {
        guard !positions.isEmpty else { return nil }
        let sum = positions.reduce(SIMD3<Float>.zero, +)
        let average = sum / Float(positions.count)
        return SIMD3<Float>(average.x, 0, average.z)
    }

    static func translationMatrix(_ translation: SIMD3<Float>) -> simd_float4x4 {
        var matrix = matrix_identity_float4x4
        matrix.columns.3 = SIMD4<Float>(translation.x, translation.y, translation.z, 1)
        return matrix
    }

    static func yRotationMatrix(_ angle: Float) -> simd_float4x4 {
        let c = cos(angle)
        let s = sin(angle)
        return simd_float4x4(
            SIMD4<Float>(c, 0, s, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(-s, 0, c, 0),
            SIMD4<Float>(0, 0, 0, 1),
        )
    }
}

private struct RegularizationSegment {
    let angle: Float
    let length: Float
}

/* Regularization is a rigid rotation with no mirroring, so handedness fields (facing/hinge) copy through unchanged via the copy-with-positions helpers. */
private extension ARFenceRunData {
    func transformed(by matrix: simd_float4x4) -> ARFenceRunData {
        withCornerPostPositions(cornerPostPositions.map { matrix.transformPoint($0.simd3Value) })
    }
}

private extension ARFenceGateData {
    func transformed(by matrix: simd_float4x4) -> ARFenceGateData {
        withPosition(matrix.transformPoint(position.simd3Value))
    }
}

private extension ARFenceSnapshot {
    func transformed(by matrix: simd_float4x4) -> ARFenceSnapshot {
        ARFenceSnapshot(
            position: matrix.transformPoint(position.simd3Value),
            forward: matrix.transformDirection(forward.simd3Value),
            images: images,
        )
    }
}

private extension simd_float4x4 {
    func transformPoint(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let transformed = self * SIMD4<Float>(point.x, point.y, point.z, 1)
        return SIMD3<Float>(transformed.x, transformed.y, transformed.z)
    }

    func transformDirection(_ direction: SIMD3<Float>) -> SIMD3<Float> {
        let transformed = self * SIMD4<Float>(direction.x, direction.y, direction.z, 0)
        let result = SIMD3<Float>(transformed.x, transformed.y, transformed.z)
        guard simd_length_squared(result) > ARCommon.arFenceLengthSquaredEpsilon else { return direction }
        return simd_normalize(result)
    }
}

private extension NSValue {
    var simd3Value: SIMD3<Float> {
        let vector = scnVector3Value
        return SIMD3<Float>(vector.x, vector.y, vector.z)
    }
}
