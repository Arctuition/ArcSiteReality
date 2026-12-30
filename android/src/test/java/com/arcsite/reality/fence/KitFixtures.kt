package com.arcsite.reality.fence

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * A small kit: a 2 m panel of two materials that stands 10 cm in front of the posts and 5 cm off the ground, 10 cm posts, and
 * a 1 m and a 1.5 m gate. Tests change [json] or [blob] to break it.
 */
internal class KitFixture {
    val json = JSONObject()
    private val values = mutableListOf<Any>()

    init {
        val main = JSONObject(mapOf("name" to "main", "baseColor" to listOf(0.5, 0.25, 0.125), "metallic" to 0, "roughness" to 0.9))
            .put("mask", JSONObject.NULL).put("alphaCutoff", 0.5)
        val mesh = JSONObject(main.toString()).put("name", "mesh").put("mask", "chain_link")
        val post = piece(quad(0, -0.05f, 0.05f, 0f, 1.1f, 0f))
        json.put("version", 1).put("styleId", "test-style").put("material", "wood").put("style", "privacy")
            .put("color", "Cedar \"stain\"").put("heightFt", 4).put("sectionWidth", 2.0).put("height", 1.0)
            .put("materials", JSONArray(listOf(main, mesh)))
            .put("panel", piece(quad(0, 0f, 2f, 0.05f, 0.5f, 0.1f), quad(1, 0f, 2f, 0.5f, 1f, 0.1f)))
            .put("posts", JSONObject(mapOf("line" to post, "end" to post, "corner" to post, "gate" to post)))
            .put("gates", JSONArray(listOf(gate("single", 3.0, 1.0), gate("double", 5.0, 1.5))))
    }

    private fun gate(type: String, feet: Double, width: Double) = JSONObject()
        .put("type", type).put("widthFt", feet).put("width", width).put("piece", piece(quad(0, 0.1f, width.toFloat() - 0.1f, 0.05f, 1f, 0.1f)))

    fun piece(vararg parts: JSONObject): JSONObject =
        JSONObject().put("min", JSONArray(listOf(0, 0, 0))).put("max", JSONArray(listOf(0, 0, 0))).put("parts", JSONArray(parts.toList()))

    /** Upright, facing +z; its uvs are its x and y. */
    fun quad(material: Int, x0: Float, x1: Float, y0: Float, y1: Float, z: Float): JSONObject = JSONObject()
        .put("material", material).put("vertexCount", 4).put("indexCount", 6)
        .put("positions", add(x0, y0, z, x1, y0, z, x1, y1, z, x0, y1, z))
        .put("normals", add(0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f, 0f, 0f, 1f))
        .put("uvs", add(x0, y0, x1, y0, x1, y1, x0, y1))
        .put("indices", add(0, 1, 2, 0, 2, 3))

    private fun add(vararg items: Any): Int = (values.size * 4).also { values.addAll(items) }

    fun bytes(jsonText: String = json.toString()): ByteArray {
        val raw = jsonText.toByteArray()
        val text = raw + ByteArray((4 - raw.size % 4) % 4) { ' '.code.toByte() }
        val out = ByteBuffer.allocate(8 + text.size + values.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        out.put("AFK1".toByteArray()).putInt(text.size).put(text)
        for (value in values) if (value is Float) out.putFloat(value) else out.putInt(value as Int)
        return out.array()
    }

    fun set(index: Int, value: Any) { values[index] = value }

    val panelPart: JSONObject get() = json.getJSONObject("panel").getJSONArray("parts").getJSONObject(0)
}
