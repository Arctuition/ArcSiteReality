package com.arcsite.reality.fence

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** Per-segment values; null falls back to the run-level value. */
data class SegmentOutput(
    val fenceStyle: Int? = null,
    val panelWidth: Float? = null,
    val panelHeight: Float? = null,
    val facingFlipped: Boolean? = null,
) {
    val isEmpty: Boolean get() = this == EMPTY

    private companion object {
        val EMPTY = SegmentOutput()
    }
}

/** The kit a run was drawn with. */
data class KitOutput(val styleId: String, val color: String, val heightFt: Double)

data class RunOutput(
    val fenceStyle: Int,
    val panelWidth: Float,
    val panelHeight: Float,
    val cornerPostPositions: List<Vec3>,
    /** When present, one entry per corner pair. */
    val segments: List<SegmentOutput>? = null,
    val kit: KitOutput? = null,
)

data class GateOutput(
    val position: Vec3,
    val width: Float,
    val runIndex: Int,
    val doorType: String? = null,
    val facingFlipped: Boolean? = null,
    val hingeFlipped: Boolean? = null,
)

/** [photoIds] are the photos taken here; they stay out of the JSON. */
data class SnapshotOutput(val position: Vec3, val forward: Vec3, val photoIds: List<String> = emptyList())

/** Port of ARFenceOutputData.swift; [toJson] writes the keys that ARFenceOutputData.fromJSONString reads. */
data class FenceOutput(
    val runs: List<RunOutput>,
    val gates: List<GateOutput>,
    val snapshots: List<SnapshotOutput>,
) {
    /** Turns the drawing so that mostly right-angled runs line up with the axes; unchanged when they have no common right angle. */
    fun regularized(): FenceOutput {
        val positions = runs.flatMap { openPositions(it.cornerPostPositions) }
        if (positions.isEmpty()) return this
        val angle = -(baseAngle() ?: return this)
        val c = cos(angle)
        val s = sin(angle)
        val pivot = positions.reduce(Vec3::plus) * (1f / positions.size)

        fun turn(v: Vec3) = Vec3(c * v.x - s * v.z, v.y, s * v.x + c * v.z)
        fun point(p: Vec3): Vec3 {
            val turned = turn(Vec3(p.x - pivot.x, p.y, p.z - pivot.z))
            return Vec3(turned.x + pivot.x, p.y, turned.z + pivot.z)
        }

        return FenceOutput(
            runs = runs.map { run -> run.copy(cornerPostPositions = run.cornerPostPositions.map(::point)) },
            gates = gates.map { it.copy(position = point(it.position)) },
            snapshots = snapshots.map { it.copy(position = point(it.position), forward = normalizedOr(turn(it.forward), it.forward)) },
        )
    }

    private fun baseAngle(): Float? {
        var sumX = 0f
        var sumY = 0f
        var totalLength = 0f
        for (run in runs) {
            val corners = openPositions(run.cornerPostPositions)
            if (corners.size < 2) continue
            val segmentCount = if (isClosed(run.cornerPostPositions)) corners.size else corners.size - 1
            for (index in 0 until segmentCount) {
                val delta = corners[(index + 1) % corners.size] - corners[index]
                val length = delta.lengthXZ()
                if (length <= FENCE_EPSILON) continue
                val angle = atan2(delta.z, delta.x)
                sumX += cos(4 * angle) * length
                sumY += sin(4 * angle) * length
                totalLength += length
            }
        }
        if (totalLength <= 0 || sqrt(sumX * sumX + sumY * sumY) / totalLength <= 0.5f) return null
        return 0.25f * atan2(sumY, sumX)
    }

    fun toJson(): String = buildString {
        append('{')
        field("runs", first = true) { array(runs) { writeRun(it) } }
        field("gates") { array(gates) { writeGate(it) } }
        field("snapshots") { array(snapshots) { writeSnapshot(it) } }
        append('}')
    }

    private companion object {
        fun isClosed(positions: List<Vec3>) =
            positions.size >= 3 && (positions.first() - positions.last()).lengthXZ() <= FENCE_EPSILON

        fun openPositions(positions: List<Vec3>) = if (isClosed(positions)) positions.dropLast(1) else positions

        fun StringBuilder.field(name: String, first: Boolean = false, value: StringBuilder.() -> Unit) {
            if (!first) append(',')
            append('"').append(name).append("\":")
            value()
        }

        fun <T> StringBuilder.array(items: List<T>, write: StringBuilder.(T) -> Unit) {
            append('[')
            items.forEachIndexed { index, item ->
                if (index > 0) append(',')
                write(item)
            }
            append(']')
        }

        // JSON has no NaN or infinity; Swift's JSONEncoder throws on them too.
        fun StringBuilder.number(value: Float) {
            require(value.isFinite()) { "not a JSON number: $value" }
            append(value)
        }

        fun StringBuilder.number(value: Double) {
            require(value.isFinite()) { "not a JSON number: $value" }
            if (value == value.toLong().toDouble()) append(value.toLong()) else append(value)
        }

        fun StringBuilder.text(value: String) {
            append('"')
            for (c in value) when {
                c == '"' || c == '\\' -> append('\\').append(c)
                c < ' ' -> append("\\u").append(c.code.toString(16).padStart(4, '0'))
                else -> append(c)
            }
            append('"')
        }

        fun StringBuilder.vector(value: Vec3) {
            append('{')
            field("x", first = true) { number(value.x) }
            field("y") { number(value.y) }
            field("z") { number(value.z) }
            append('}')
        }

        fun StringBuilder.writeRun(run: RunOutput) {
            append('{')
            field("fenceStyle", first = true) { append(run.fenceStyle) }
            field("panelWidth") { number(run.panelWidth) }
            field("panelHeight") { number(run.panelHeight) }
            field("cornerPostPositions") { array(run.cornerPostPositions) { vector(it) } }
            run.segments?.let { segments -> field("segments") { array(segments) { writeSegment(it) } } }
            run.kit?.let {
                field("styleId") { text(it.styleId) }
                field("color") { text(it.color) }
                field("heightFt") { number(it.heightFt) }
            }
            append('}')
        }

        fun StringBuilder.writeSegment(segment: SegmentOutput) {
            val fields = listOfNotNull(
                segment.fenceStyle?.let { "fenceStyle" to it },
                segment.panelWidth?.let { "panelWidth" to it },
                segment.panelHeight?.let { "panelHeight" to it },
                segment.facingFlipped?.let { "facingFlipped" to it },
            )
            append('{')
            fields.forEachIndexed { index, (name, value) ->
                field(name, first = index == 0) { if (value is Float) number(value) else append(value) }
            }
            append('}')
        }

        fun StringBuilder.writeGate(gate: GateOutput) {
            append('{')
            field("position", first = true) { vector(gate.position) }
            field("width") { number(gate.width) }
            field("runIndex") { append(gate.runIndex) }
            gate.doorType?.let { field("doorType") { append('"').append(it).append('"') } }
            gate.facingFlipped?.let { field("facingFlipped") { append(it) } }
            gate.hingeFlipped?.let { field("hingeFlipped") { append(it) } }
            append('}')
        }

        fun StringBuilder.writeSnapshot(snapshot: SnapshotOutput) {
            append('{')
            field("position", first = true) { vector(snapshot.position) }
            field("forward") { vector(snapshot.forward) }
            field("images") { append("[]") }
            append('}')
        }
    }
}

internal fun normalizedOr(vector: Vec3, default: Vec3): Vec3 =
    if (vector.dot(vector) > LENGTH_SQUARED_EPSILON) vector * (1 / vector.length()) else default

object FenceExporter {
    private const val SNAPSHOT_CLUSTER_RADIUS = 0.5f

    /** The output's number for a kit's material, as ARFenceMaterial in the iOS package has them. */
    fun fenceStyle(kitMaterial: String): Int = when (kitMaterial) {
        "wood" -> 1
        "vinyl" -> 2
        "chainlink" -> 3
        else -> 4
    }

    /** Raw world coordinates; the caller applies [FenceOutput.regularized]. */
    fun export(document: FenceCore.Document, layout: FenceLayout, fenceStyle: Int): FenceOutput = FenceOutput(
        runs = document.runs.map { run ->
            RunOutput(
                fenceStyle = fenceStyle,
                panelWidth = layout.panelWidth,
                panelHeight = layout.panelHeight,
                cornerPostPositions = run.mapNotNull { document.posts[it]?.position },
                segments = segments(run, document),
                kit = layout.kit?.let { KitOutput(it.styleId, it.color, it.heightFt) },
            )
        },
        gates = document.gates.mapNotNull { gate ->
            GateOutput(
                position = layout.gateCenter(document, gate) ?: return@mapNotNull null,
                width = gate.spec.gateWidth,
                runIndex = document.segmentRunIndexes[gate.spec.segmentKey] ?: return@mapNotNull null,
                doorType = gate.spec.leaf.outputName,
                facingFlipped = gate.spec.facingFlipped,
                hingeFlipped = gate.spec.hingeFlipped,
            )
        },
        snapshots = snapshots(document.photos),
    )

    // null until at least one segment on the run carries an override, so default output stays the same.
    private fun segments(run: List<String>, document: FenceCore.Document): List<SegmentOutput>? {
        val segments = run.zipWithNext { start, end ->
            val override = document.segmentOverrides[FenceCore.SegmentKey(start, end)] ?: return@zipWithNext SegmentOutput()
            SegmentOutput(
                panelWidth = override.panelWidth,
                panelHeight = override.panelHeight,
                facingFlipped = if (override.facingFlipped) true else null,
            )
        }
        return segments.takeUnless { all -> all.all { it.isEmpty } }
    }

    private class Cluster(position: Vec3, forward: Vec3, photoId: String) {
        val positions = mutableListOf(position)
        val forwards = mutableListOf(forward)
        val photoIds = mutableListOf(photoId)
        var centroid = position

        fun add(position: Vec3, forward: Vec3, photoId: String) {
            positions += position
            forwards += forward
            photoIds += photoId
            centroid = positions.reduce(Vec3::plus) * (1f / positions.size)
        }
    }

    private fun snapshots(photos: List<FenceCore.Photo>): List<SnapshotOutput> {
        val clusters = mutableListOf<Cluster>()
        for (photo in photos) {
            val pose = photo.cameraPose
            val position = Vec3(pose[12], pose[13], pose[14])
            val forward = normalizedOr(Vec3(-pose[8], -pose[9], -pose[10]), Vec3(0f, 0f, -1f))
            val nearest = clusters.minByOrNull { (it.centroid - position).length() }
            if (nearest != null && (nearest.centroid - position).length() <= SNAPSHOT_CLUSTER_RADIUS) {
                nearest.add(position, forward, photo.photoId)
            } else {
                clusters += Cluster(position, forward, photo.photoId)
            }
        }
        return clusters.map { SnapshotOutput(it.centroid, averageAxialForward(it.forwards), it.photoIds) }
    }

    // Opposite views of the same spot share an axis, so angles are doubled before averaging.
    private fun averageAxialForward(forwards: List<Vec3>): Vec3 {
        val first = forwards.first()
        val angles = forwards
            .filter { it.x * it.x + it.z * it.z > LENGTH_SQUARED_EPSILON }
            .map { atan2(it.z, it.x) }
        if (angles.isEmpty()) return normalizedOr(first, Vec3(0f, 0f, -1f))
        val sumX = angles.fold(0f) { sum, angle -> sum + cos(2 * angle) }
        val sumY = angles.fold(0f) { sum, angle -> sum + sin(2 * angle) }
        val angle = if (sumX * sumX + sumY * sumY > LENGTH_SQUARED_EPSILON) 0.5f * atan2(sumY, sumX) else angles.first()
        val x = cos(angle)
        val z = sin(angle)
        val sign = if (x * first.x + z * first.z < 0) -1f else 1f
        val averageY = forwards.fold(0f) { sum, forward -> sum + forward.y } / forwards.size
        return normalizedOr(Vec3(sign * x, averageY, sign * z), Vec3(sign * x, 0f, sign * z))
    }
}
