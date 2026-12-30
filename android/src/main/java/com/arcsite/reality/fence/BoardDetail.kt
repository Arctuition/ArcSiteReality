package com.arcsite.reality.fence

import java.util.IdentityHashMap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Dark edges and wood grain for a kit's boards, until the kits bring their own. Every flat face gets its own place in one
 * grey texture that is multiplied with the kit's colour, so nothing else about the meshes changes.
 */
class BoardDetail(private val kit: FenceKit) {
    data class Look(val edges: Float, val edgeWidthMm: Float, val grain: Float)

    /** One byte per pixel, linear. The colour times [brightness] looks as bright on average as without the picture. */
    class Picture(val pixels: ByteArray, val brightness: Float)

    /** A connected piece of triangles, laid flat: [x] is across the board and [y] along it, in millimetres from a corner. */
    private class Face(val vertices: List<Int>, val x: FloatArray, val y: FloatArray, val outline: List<FloatArray>) {
        val width = x.max()
        val length = y.max()

        /** Faces that look the same share their tiles. A round one has no [outline], for it has no edges to darken. */
        val shape = listOf(width.roundToInt(), length.roundToInt()) + outline.flatMap { it.map(Float::roundToInt) }.sorted()
    }

    private class Tile(val face: Face, val seed: Int) {
        var left = 0
        var top = 0
        var columns = 0
        var rows = 0

        /** How much of what one sees of the fence is drawn with this tile. */
        var share = 0f
    }

    private var pixelMm = 1.5f
    var width = 0
        private set
    var height = 0
        private set
    private val uvs = IdentityHashMap<KitMesh, FloatArray>()
    private val tiles = ArrayList<Tile>()

    // Per pixel, so that a moved slider only has to mix them again.
    private val distances: ByteArray // To the edge, in quarter millimetres.
    private val grains: ByteArray

    init {
        val byShape = LinkedHashMap<List<Int>, MutableList<Pair<KitMesh, Face>>>()
        for (mesh in kit.meshes()) if (isBoard(kit.materials[mesh.material])) {
            faces(mesh).forEach { byShape.getOrPut(it.shape) { ArrayList() } += mesh to it }
        }
        val variants = if (hasGrain(kit)) 6 else 1
        val placed = ArrayList<Triple<KitMesh, Face, Tile>>()
        for (same in byShape.values) {
            val own = List(min(variants, same.size)) { Tile(same[0].second, tiles.size + it) }
            tiles += own
            same.forEachIndexed { i, (mesh, face) ->
                val tile = own[((i * -0x61c88647) ushr 16) * own.size ushr 16] // In an order that does not show.
                tile.share += face.width * face.width * face.length // Narrow sides are mostly hidden between the boards.
                placed += Triple(mesh, face, tile)
            }
        }
        if (tiles.size > MAX_TILES) tiles.clear()
        while (!pack()) pixelMm *= 1.25f
        if (tiles.isNotEmpty()) for ((mesh, face, tile) in placed) {
            val uv = uvs.getOrPut(mesh) { FloatArray(mesh.uvs.size) }
            face.vertices.forEachIndexed { i, vertex ->
                uv[vertex * 2] = (tile.left + PAD + face.x[i] / pixelMm) / width
                uv[vertex * 2 + 1] = (tile.top + PAD + face.y[i] / (pixelMm * STRETCH)) / height
            }
        }
        distances = ByteArray(width * height) { -1 }
        grains = ByteArray(width * height)
        tiles.parallelStream().forEach(::measure) // The slow part: about 0.1 s in all.
    }

    /** Null for what keeps its own, such as wire. */
    fun uvs(mesh: KitMesh): FloatArray? = uvs[mesh]

    fun paint(look: Look): Picture {
        val grain = look.grain * GRAIN_CONTRAST / 127
        val top = 1 + look.grain * GRAIN_CONTRAST
        val shade = FloatArray(256) {
            val t = (it / 4f / look.edgeWidthMm).coerceAtMost(1f)
            (1 - look.edges * EDGE_CONTRAST * (1 - t * t * (3 - 2 * t))) / top * 255
        }
        val pixels = ByteArray(width * height) { shade[255].roundToInt().toByte() } // Black would seep in from around the tiles.
        var light = 0.0
        var shares = 0.0
        for (tile in tiles) {
            var sum = 0L
            for (row in 0 until tile.rows) {
                val start = (tile.top + row) * width + tile.left
                val inside = row in PAD until tile.rows - PAD
                for (i in start until start + tile.columns) {
                    val value = (shade[distances[i].toInt() and 0xFF] * (1 + grains[i] * grain)).roundToInt()
                    pixels[i] = value.toByte()
                    if (inside && i - start in PAD until tile.columns - PAD) sum += value
                }
            }
            light += tile.share * sum / 255.0 / ((tile.rows - 2 * PAD) * (tile.columns - 2 * PAD))
            shares += tile.share
        }
        return Picture(pixels, if (light > 0) (shares / light).toFloat() else 1f)
    }

    // ---- texture ----

    /** Side by side in shelves, the longest first. False when it does not fit at this scale. */
    private fun pack(): Boolean {
        for (tile in tiles) {
            tile.columns = max(1, ceil(tile.face.width / pixelMm).toInt()) + 2 * PAD
            tile.rows = max(1, ceil(tile.face.length / (pixelMm * STRETCH)).toInt()) + 2 * PAD
        }
        tiles.sortByDescending { it.rows }
        var left = 0
        var top = 0
        var shelf = 0
        for (tile in tiles) {
            if (tile.columns > SIZE) return false
            if (left + tile.columns > SIZE) {
                left = 0
                top += shelf
                shelf = 0
            }
            tile.left = left
            tile.top = top
            left += tile.columns
            shelf = max(shelf, tile.rows)
        }
        width = SIZE
        height = max(1, (top + shelf + 15) / 16) * 16
        return height <= 2 * SIZE
    }

    private fun measure(tile: Tile) {
        val wood = if (hasGrain(kit)) Wood(tile.seed, tile.face.width) else null
        val outline = tile.face.outline
        for (row in 0 until tile.rows) {
            // Around the face its rim goes on, for the smaller mipmaps.
            val y = ((row - PAD + 0.5f) * pixelMm * STRETCH).coerceIn(0f, tile.face.length)
            for (column in 0 until tile.columns) {
                val x = ((column - PAD + 0.5f) * pixelMm).coerceIn(0f, tile.face.width)
                val i = (tile.top + row) * width + tile.left + column
                var nearest = 63.75f
                for (edge in outline) nearest = min(nearest, distance(x, y, edge))
                distances[i] = (nearest * 4).roundToInt().toByte()
                if (wood != null) grains[i] = (wood.at(x, y) * 127).roundToInt().toByte()
            }
        }
    }

    private fun distance(x: Float, y: Float, edge: FloatArray): Float {
        val (ax, ay, bx, by) = edge
        val dx = bx - ax
        val dy = by - ay
        val t = (((x - ax) * dx + (y - ay) * dy) / max(dx * dx + dy * dy, 1e-6f)).coerceIn(0f, 1f)
        return hypot(x - ax - dx * t, y - ay - dy * t)
    }

    /** A board sawn along the trunk: rings that run nearly straight at its sides and in long arches in the middle. */
    private class Wood(private val seed: Int, width: Float) {
        private val heart = width * (0.5f + 0.35f * random(1, 0))
        private val depth = 35f + 20f * random(2, 0)
        private val tone = random(3, 0)

        /** -1 for dark to 1 for light, about 0 on average. */
        fun at(x: Float, y: Float): Float {
            val bend = 7 * noise(x / 70, y / 450, 4) + 2 * noise(x / 25, y / 160, 5)
            val ring = (hypot(x - heart, depth) + y * 0.014f + bend) / 8
            val phase = ring - floor(ring)
            val rings = if (phase < 0.75f) 1 - 2 * phase / 0.75f else 2 * (phase - 0.75f) / 0.25f - 1
            val fibres = 0.6f * noise(x / 2.5f, y / 140, 6) + 0.4f * noise(x / 6, y / 400, 7)
            return (0.4f * rings + 0.35f * fibres + 0.4f * tone + 0.25f * noise(x / 90, y / 700, 8)).coerceIn(-1f, 1f)
        }

        private fun noise(x: Float, y: Float, layer: Int): Float {
            val column = floor(x).toInt()
            val row = floor(y).toInt()
            fun smooth(t: Float) = t * t * (3 - 2 * t)
            fun between(a: Float, b: Float, t: Float) = a + (b - a) * t
            val u = smooth(x - column)
            fun line(row: Int) = between(random(column * 8 + layer, row), random(column * 8 + 8 + layer, row), u)
            return between(line(row), line(row + 1), smooth(y - row))
        }

        /** -1 to 1, always the same for the same numbers. */
        private fun random(a: Int, b: Int): Float {
            var h = seed * 374761393 + a * 668265263 + b * -2048144777
            h = (h xor (h ushr 13)) * 1274126177
            return ((h xor (h ushr 16)) and 0xFFFF) / 32767.5f - 1
        }
    }

    companion object {
        private const val SIZE = 1024
        private const val MAX_TILES = 1000

        /** Pixels around a tile, so that its neighbours do not show in smaller mipmaps; good for [LEVELS]. */
        private const val PAD = 8
        const val LEVELS = 5

        /** Wood changes slowly along the grain, so pixels are longer than wide. */
        private const val STRETCH = 2.5f

        // What 1 in the panel stands for.
        private const val GRAIN_CONTRAST = 0.45f
        private const val EDGE_CONTRAST = 0.8f

        /** Not metal, whose tubes have no edges to darken, and not wire or lattice, which have a texture already. */
        fun isBoard(material: KitMaterial) = material.mask == null && material.metallic == 0f
        fun hasBoards(kit: FenceKit) = kit.materials.any(::isBoard)
        fun hasGrain(kit: FenceKit) = kit.material == "wood" && hasBoards(kit)

        private fun FenceKit.meshes(): Collection<KitMesh> {
            val all = IdentityHashMap<KitMesh, Unit>()
            val inOrder = ArrayList<KitMesh>()
            for (piece in listOf(panel) + posts.values + gates.map { it.piece }) {
                for (mesh in piece.parts) if (all.put(mesh, Unit) == null) inOrder += mesh
            }
            return inOrder
        }

        private fun faces(mesh: KitMesh): List<Face> {
            val parent = IntArray(mesh.positions.size / 3) { it }
            fun root(vertex: Int): Int {
                var at = vertex
                while (parent[at] != at) {
                    parent[at] = parent[parent[at]]
                    at = parent[at]
                }
                return at
            }
            for (i in mesh.indices.indices step 3) {
                parent[root(mesh.indices[i + 1])] = root(mesh.indices[i])
                parent[root(mesh.indices[i + 2])] = root(mesh.indices[i])
            }
            val pieces = LinkedHashMap<Int, ArrayList<Int>>()
            for (i in mesh.indices.indices step 3) pieces.getOrPut(root(mesh.indices[i])) { ArrayList() } += mesh.indices.slice(i until i + 3)
            return pieces.values.map { face(mesh, it) }
        }

        private fun face(mesh: KitMesh, corners: List<Int>): Face {
            fun vector(of: FloatArray, i: Int) = Vec3(of[i * 3], of[i * 3 + 1], of[i * 3 + 2])
            fun point(i: Int) = vector(mesh.positions, i) * 1000f
            fun unit(v: Vec3) = v.length().let { if (it > 1e-6f) v * (1 / it) else null }
            fun cross(a: Vec3, b: Vec3) = Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)

            val vertices = corners.distinct()
            val normals = vertices.map { vector(mesh.normals, it) }
            val normal = unit(normals.reduce { a, b -> a + b }) ?: normals[0]
            // The sides that only one triangle has are the outline, and its longest one says where the board runs.
            val sides = LinkedHashMap<Set<Int>, Int>()
            for (i in corners.indices step 3) for (k in 0..2) sides.merge(setOf(corners[i + k], corners[i + (k + 1) % 3]), 1, Int::plus)
            val outline = sides.filterValues { it == 1 }.keys.filter { it.size == 2 }.map { it.first() to it.last() }
            val longest = outline.maxByOrNull { (a, b) -> (point(b) - point(a)).length() }
            val run = longest?.let { (a, b) -> point(b) - point(a) } ?: Vec3(0f, 1f, 0f)
            val along = unit(run - normal * run.dot(normal)) ?: unit(cross(normal, Vec3(1f, 0f, 0f))) ?: Vec3(0f, 1f, 0f)
            val across = cross(normal, along)

            val x = FloatArray(vertices.size) { point(vertices[it]).dot(across) }
            val y = FloatArray(vertices.size) { point(vertices[it]).dot(along) }
            val left = x.min()
            val bottom = y.min()
            for (i in x.indices) {
                x[i] -= left
                y[i] -= bottom
            }
            val at = vertices.withIndex().associate { (i, vertex) -> vertex to i }
            val flat = normals.all { it.dot(normal) > 0.99f }
            return Face(vertices, x, y, if (!flat) emptyList() else outline.map { (a, b) ->
                val i = at.getValue(a)
                val k = at.getValue(b)
                floatArrayOf(x[i], y[i], x[k], y[k])
            })
        }
    }
}
