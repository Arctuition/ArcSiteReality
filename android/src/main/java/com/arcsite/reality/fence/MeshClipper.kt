package com.arcsite.reality.fence

import kotlin.math.abs
import kotlin.math.sqrt

class ClippedMesh(val positions: FloatArray, val normals: FloatArray, val uvs: FloatArray, val indices: IntArray)

/** Port of ARFenceClipper.swift: keeps model x <= clipX, leaves the cut open (no caps) and returns unshared vertices. */
object MeshClipper {
    private class Vertex(val position: Vec3, val normal: Vec3, val u: Float, val v: Float)

    /** Empty [normals] or [uvs] fall back to +Y and 0. */
    fun clip(positions: FloatArray, normals: FloatArray, uvs: FloatArray, indices: IntArray, clipX: Float): ClippedMesh {
        val output = Accumulator()
        val limit = clipX + FENCE_EPSILON

        fun vertex(index: Int) = Vertex(
            position = Vec3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]),
            normal = if (normals.isEmpty()) UP else Vec3(normals[index * 3], normals[index * 3 + 1], normals[index * 3 + 2]),
            u = if (uvs.isEmpty()) 0f else uvs[index * 2],
            v = if (uvs.isEmpty()) 0f else uvs[index * 2 + 1],
        )

        val polygon = ArrayList<Vertex>(4)
        for (cursor in 0..indices.size - 3 step 3) {
            val triangle = arrayOf(vertex(indices[cursor]), vertex(indices[cursor + 1]), vertex(indices[cursor + 2]))
            polygon.clear()
            var previous = triangle[2]
            var previousInside = previous.position.x <= limit
            for (current in triangle) {
                val currentInside = current.position.x <= limit
                if (currentInside != previousInside) polygon += intersection(previous, current, clipX)
                if (currentInside) polygon += current
                previous = current
                previousInside = currentInside
            }
            for (index in 1 until polygon.size - 1) {
                output.appendTriangle(polygon[0], polygon[index], polygon[index + 1])
            }
        }
        return output.toMesh()
    }

    private fun intersection(start: Vertex, end: Vertex, clipX: Float): Vertex {
        val delta = end.position.x - start.position.x
        if (abs(delta) <= NORMALIZATION_EPSILON) return start
        val t = ((clipX - start.position.x) / delta).coerceIn(0f, 1f)
        val normal = start.normal + (end.normal - start.normal) * t
        val length = normal.length()
        return Vertex(
            position = start.position + (end.position - start.position) * t,
            normal = if (length > 0f && length.isFinite()) normal * (1 / length) else start.normal,
            u = start.u + (end.u - start.u) * t,
            v = start.v + (end.v - start.v) * t,
        )
    }

    private fun faceNormal(a: Vec3, b: Vec3, c: Vec3): Vec3 {
        val p = b - a
        val q = c - a
        val normal = Vec3(p.y * q.z - p.z * q.y, p.z * q.x - p.x * q.z, p.x * q.y - p.y * q.x)
        val length = sqrt(normal.dot(normal))
        return if (length > NORMALIZATION_EPSILON) normal * (1 / length) else UP
    }

    private val UP = Vec3(0f, 1f, 0f)

    private class Accumulator {
        private var vertexCount = 0
        private var positions = FloatArray(3 * 1024)
        private var normals = FloatArray(3 * 1024)
        private var uvs = FloatArray(2 * 1024)

        fun appendTriangle(a: Vertex, b: Vertex, c: Vertex) {
            if ((vertexCount + 3) * 3 > positions.size) {
                positions = positions.copyOf(positions.size * 2)
                normals = normals.copyOf(normals.size * 2)
                uvs = uvs.copyOf(uvs.size * 2)
            }
            append(a, a, b, c)
            append(b, a, b, c)
            append(c, a, b, c)
        }

        private fun append(vertex: Vertex, a: Vertex, b: Vertex, c: Vertex) {
            val own = vertex.normal
            val normal =
                if (own.x.isFinite() && own.y.isFinite() && own.z.isFinite()) own
                else faceNormal(a.position, b.position, c.position)
            val at = vertexCount * 3
            positions[at] = vertex.position.x
            positions[at + 1] = vertex.position.y
            positions[at + 2] = vertex.position.z
            normals[at] = normal.x
            normals[at + 1] = normal.y
            normals[at + 2] = normal.z
            uvs[vertexCount * 2] = vertex.u
            uvs[vertexCount * 2 + 1] = vertex.v
            vertexCount++
        }

        fun toMesh() = ClippedMesh(
            positions.copyOf(vertexCount * 3),
            normals.copyOf(vertexCount * 3),
            uvs.copyOf(vertexCount * 2),
            IntArray(vertexCount) { it },
        )
    }
}
