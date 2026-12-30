package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateLeaf
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.sqrt

/** Which of a kit's posts stands somewhere. */
enum class PostRole { LINE, END, CORNER, GATE }

/** A cut-out texture that ships with the plugin; [file] is its name in assets/arcsite_reality/masks. */
enum class KitMask(val file: String) { CHAIN_LINK("chain_link"), LATTICE("lattice") }

/** [baseColor] is linear RGB. */
class KitMaterial(
    val name: String,
    val baseColor: FloatArray,
    val metallic: Float,
    val roughness: Float,
    val mask: KitMask?,
    val alphaCutoff: Float,
)

/** Triangles of one material; [material] indexes [FenceKit.materials]. */
class KitMesh(val material: Int, val positions: FloatArray, val normals: FloatArray, val uvs: FloatArray, val indices: IntArray)

class KitPiece(val parts: List<KitMesh>) {
    /** Measured, not read from the file, because culling relies on it. Zero-sized when there is nothing to draw. */
    val bounds: Bounds = run {
        val low = FloatArray(3) { Float.MAX_VALUE }
        val high = FloatArray(3) { -Float.MAX_VALUE }
        for (part in parts) part.positions.forEachIndexed { i, value ->
            if (value < low[i % 3]) low[i % 3] = value
            if (value > high[i % 3]) high[i % 3] = value
        }
        if (low[0] > high[0]) Bounds(Vec3(0f, 0f, 0f), Vec3(0f, 0f, 0f))
        else Bounds(Vec3(low[0], low[1], low[2]), Vec3(high[0], high[1], high[2]))
    }
}

/** [width] is from the first gate post's axis to the second's, in metres. */
class KitGate(val leaf: GateLeaf, val widthFt: Float, val width: Float, val piece: KitPiece)

class BadKitException(message: String, cause: Throwable? = null) : Exception(message, cause)

/** One fence style, colour and height as meshes. The file format is in docs/fence-kit.md. */
class FenceKit(
    val styleId: String,
    val material: String,
    val color: String,
    val heightFt: Double,
    val sectionWidth: Float,
    val height: Float,
    val materials: List<KitMaterial>,
    val panel: KitPiece,
    val posts: Map<PostRole, KitPiece>,
    val gates: List<KitGate>,
) {
    /** The gate drawn for a chosen width; -1 without gates. */
    fun gateIndex(leaf: GateLeaf, width: Float): Int =
        gates.indices.minByOrNull { abs(gates[it].width - width) + if (gates[it].leaf == leaf) 0f else 100f } ?: -1

    companion object {
        /** A real kit is well under 10 MB. */
        const val MAX_BYTES = 64L * 1024 * 1024

        /** Throws [BadKitException] and nothing else, whatever the file holds. */
        fun read(file: File): FenceKit {
            val bytes = try {
                if (file.length() > MAX_BYTES) throw BadKitException("The fence kit is too large: ${file.length()} bytes")
                file.readBytes()
            } catch (e: IOException) {
                throw BadKitException("The fence kit cannot be read: ${e.message}", e)
            } catch (e: SecurityException) {
                throw BadKitException("The fence kit cannot be read: ${e.message}", e)
            }
            return parse(bytes)
        }

        fun parse(bytes: ByteArray): FenceKit = try {
            FenceKitReader(bytes).read()
        } catch (e: JSONException) {
            throw BadKitException("The fence kit's JSON is not valid: ${e.message}", e)
        } catch (e: StackOverflowError) {
            throw BadKitException("The fence kit's JSON is nested too deeply", e)
        } catch (e: OutOfMemoryError) {
            throw BadKitException("The fence kit does not fit into memory", e)
        }
    }
}

private class FenceKitReader(bytes: ByteArray) {
    private val header: JSONObject
    private val blob: ByteBuffer
    private val meshes = HashMap<List<Long>, KitMesh>()
    private var decodedBytes = 0L

    init {
        check(bytes.size >= 8 && String(bytes, 0, 4, Charsets.ISO_8859_1) == "AFK1") { "not a fence kit" }
        val file = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val jsonLength = file.getInt(4).toLong() and 0xFFFFFFFFL
        check(jsonLength <= bytes.size - 8) { "cut short in the JSON" }
        header = JSONObject(String(bytes, 8, jsonLength.toInt(), Charsets.UTF_8))
        file.position(8 + jsonLength.toInt())
        blob = file.slice().order(ByteOrder.LITTLE_ENDIAN)
    }

    private inline fun check(condition: Boolean, message: () -> String) {
        if (!condition) throw BadKitException("Bad fence kit: ${message()}")
    }

    fun read(): FenceKit {
        val version = header.getInt("version")
        check(version == 1) { "version $version" }
        val materials = header.getJSONArray("materials").objects("materials").map(::material)
        val posts = header.getJSONObject("posts")
        val kit = FenceKit(
            styleId = header.getString("styleId"),
            material = header.getString("material"),
            color = header.getString("color"),
            heightFt = header.number("heightFt", 0.1, 100.0),
            sectionWidth = header.number("sectionWidth", 0.1, 30.0).toFloat(),
            height = header.number("height", 0.1, 30.0).toFloat(),
            materials = materials,
            panel = piece(header.getJSONObject("panel"), materials.size),
            posts = PostRole.entries.associateWith { piece(posts.getJSONObject(it.name.lowercase()), materials.size) },
            gates = header.getJSONArray("gates").objects("gates").mapNotNull { gate(it, materials.size) },
        )
        check(kit.panel.parts.any { it.indices.isNotEmpty() }) { "the panel is empty" }
        return kit
    }

    private fun material(json: JSONObject): KitMaterial {
        val color = json.getJSONArray("baseColor")
        check(color.length() == 3) { "baseColor has ${color.length()} values" }
        return KitMaterial(
            name = json.optString("name"),
            baseColor = FloatArray(3) { finite(color.getDouble(it)).toFloat().coerceIn(0f, 1f) },
            metallic = finite(json.getDouble("metallic")).toFloat().coerceIn(0f, 1f),
            roughness = finite(json.getDouble("roughness")).toFloat().coerceIn(0f, 1f),
            mask = if (json.isNull("mask")) null else json.getString("mask").let { name ->
                KitMask.entries.firstOrNull { it.file == name } ?: throw BadKitException("Bad fence kit: unknown mask $name")
            },
            alphaCutoff = finite(json.optDouble("alphaCutoff", 0.5)).toFloat().coerceIn(0.01f, 0.99f),
        )
    }

    /** Null for a kind of gate this version cannot place. */
    private fun gate(json: JSONObject, materialCount: Int): KitGate? {
        val leaf = GateLeaf.entries.firstOrNull { it.outputName == json.getString("type") } ?: return null
        return KitGate(
            leaf,
            json.number("widthFt", 0.1, 100.0).toFloat(),
            json.number("width", 0.1, 30.0).toFloat(),
            piece(json.getJSONObject("piece"), materialCount),
        )
    }

    private fun piece(json: JSONObject, materialCount: Int) = KitPiece(
        json.getJSONArray("parts").objects("parts").map { mesh(it, materialCount) }.filter { it.indices.isNotEmpty() },
    )

    private fun mesh(json: JSONObject, materialCount: Int): KitMesh {
        val key = MESH_FIELDS.map(json::getLong)
        // Pieces may point at the same triangles, such as an end post that is also the corner post.
        return meshes.getOrPut(key) {
            val (material, vertices, indexCount) = key
            check(material in 0 until materialCount) { "material $material of $materialCount" }
            check(vertices in 0..MAX_COUNT && indexCount in 0..MAX_COUNT && indexCount % 3 == 0L) { "$vertices vertices, $indexCount indices" }
            val positions = floats(key[3], vertices * 3)
            val normals = floats(key[4], vertices * 3)
            val uvs = floats(key[5], vertices * 2)
            check(positions.all { abs(it) < 1000f }) { "a position out of range" }
            check(normals.all { it.isFinite() } && uvs.all { it.isFinite() }) { "a normal or uv is not a number" }
            normalize(normals)
            val indices = range(key[6], indexCount).asIntBuffer().let { from -> IntArray(indexCount.toInt()).also { from.get(it) } }
            check(indices.all { it in 0 until vertices }) { "an index past the last vertex" }
            KitMesh(material.toInt(), positions, normals, uvs, indices)
        }
    }

    // The range is checked before anything is allocated for it.
    private fun floats(offset: Long, count: Long): FloatArray =
        range(offset, count).asFloatBuffer().let { from -> FloatArray(count.toInt()).also { from.get(it) } }

    /** [count] 4-byte values at [offset]. */
    private fun range(offset: Long, count: Long): ByteBuffer {
        val size = count * 4
        check(offset >= 0 && offset <= blob.limit() - size) { "$size bytes at $offset, but the data has ${blob.limit()}" }
        // Parts that overlap could otherwise add up to far more memory than the file takes.
        decodedBytes += size
        check(decodedBytes <= blob.limit() * 4L) { "parts overlap" }
        return blob.duplicate().order(ByteOrder.LITTLE_ENDIAN).apply { position(offset.toInt()) }
    }

    private fun normalize(normals: FloatArray) {
        for (i in normals.indices step 3) {
            val length = sqrt(normals[i] * normals[i] + normals[i + 1] * normals[i + 1] + normals[i + 2] * normals[i + 2])
            val usable = length > NORMALIZATION_EPSILON && length.isFinite()
            for (axis in 0..2) normals[i + axis] = if (usable) normals[i + axis] / length else if (axis == 1) 1f else 0f
        }
    }

    private fun finite(value: Double): Double = value.also { check(it.isFinite()) { "a value is not a number" } }

    private fun JSONObject.number(name: String, min: Double, max: Double): Double =
        getDouble(name).also { check(it in min..max) { "$name is $it" } }

    private fun JSONArray.objects(name: String): List<JSONObject> {
        check(length() <= MAX_ITEMS) { "${length()} $name" }
        return List(length()) { getJSONObject(it) }
    }

    private companion object {
        val MESH_FIELDS = listOf("material", "vertexCount", "indexCount", "positions", "normals", "uvs", "indices")
        const val MAX_COUNT = 10_000_000L
        const val MAX_ITEMS = 256
    }
}
