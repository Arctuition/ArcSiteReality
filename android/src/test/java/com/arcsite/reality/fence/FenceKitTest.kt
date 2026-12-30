package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateLeaf
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import kotlin.random.Random

class FenceKitTest {
    private fun rejects(name: String, bytes: ByteArray) {
        try {
            FenceKit.parse(bytes)
        } catch (e: BadKitException) {
            return
        }
        fail("$name was accepted")
    }

    private fun rejects(name: String, change: KitFixture.() -> Unit) = rejects(name, KitFixture().apply(change).bytes())

    @Test
    fun readsEveryField() {
        val kit = FenceKit.parse(KitFixture().bytes())
        assertEquals(listOf("test-style", "wood", "Cedar \"stain\""), listOf(kit.styleId, kit.material, kit.color))
        assertEquals(4.0, kit.heightFt, 0.0)
        assertEquals(2f, kit.sectionWidth)
        assertEquals(1f, kit.height)
        assertArrayEquals(floatArrayOf(0.5f, 0.25f, 0.125f), kit.materials[0].baseColor, 0f)
        assertNull(kit.materials[0].mask)
        assertEquals(KitMask.CHAIN_LINK, kit.materials[1].mask)
        assertEquals(listOf(0, 1), kit.panel.parts.map { it.material })
        assertEquals(Bounds(Vec3(0f, 0.05f, 0.1f), Vec3(2f, 1f, 0.1f)), kit.panel.bounds)
        assertArrayEquals(floatArrayOf(0f, 0.5f, 2f, 0.5f, 2f, 1f, 0f, 1f), kit.panel.parts[1].uvs, 0f)
        assertEquals(PostRole.entries.toSet(), kit.posts.keys)
        assertSame("the same triangles are kept once", kit.posts[PostRole.END]!!.parts[0], kit.posts[PostRole.CORNER]!!.parts[0])
        assertEquals(listOf(GateLeaf.SINGLE to 1f, GateLeaf.DOUBLE to 1.5f), kit.gates.map { it.leaf to it.width })
        assertEquals(0, kit.gateIndex(GateLeaf.SINGLE, 1.5f))
        assertEquals(1, kit.gateIndex(GateLeaf.DOUBLE, 1f))
    }

    @Test
    fun readsTheEnginesOwnFile() {
        val kit = FenceKit.read(File(javaClass.getResource("/kit/cl-res--black--4ft.kit")!!.toURI()))
        assertEquals("chainlink", kit.material)
        assertEquals(3.048f, kit.sectionWidth)
        assertTrue(kit.materials.any { it.mask == KitMask.CHAIN_LINK })
        assertEquals(listOf(3f, 4f, 5f, 6f), kit.gates.map { it.widthFt })
        assertEquals(3.048f, kit.panel.bounds.max.x, 1e-3f)
    }

    @Test
    fun everyTruncationIsRefused() {
        val whole = KitFixture().bytes()
        for (size in whole.indices) rejects("the first $size bytes", whole.copyOf(size))
    }

    @Test
    fun refusesWhatDoesNotFit() {
        rejects("another file", ByteArray(100))
        rejects("a JSON length past the end", KitFixture().bytes().also { it[7] = 0xFF.toByte() })
        rejects("version 2") { json.put("version", 2) }
        rejects("no version") { json.remove("version") }
        rejects("no corner post") { json.getJSONObject("posts").remove("corner") }
        rejects("no panel") { json.put("panel", piece()) }
        rejects("no materials") { json.put("materials", JSONArray()) }
        rejects("an unknown mask") { json.getJSONArray("materials").getJSONObject(0).put("mask", "../../secret") }
        rejects("two colours") { json.getJSONArray("materials").getJSONObject(0).put("baseColor", JSONArray(listOf(1, 1))) }
        rejects("a zero section") { json.put("sectionWidth", 0) }
        rejects("a huge height") { json.put("height", 1e9) }
        rejects("a text for a number") { json.put("height", "tall") }
        rejects("material 2 of 2") { panelPart.put("material", 2) }
        rejects("material -1") { panelPart.put("material", -1) }
        rejects("a negative offset") { panelPart.put("positions", -4) }
        rejects("an offset past the end") { panelPart.put("uvs", 1_000_000) }
        rejects("an offset that overflows") { panelPart.put("indices", Long.MAX_VALUE) }
        rejects("a count that overflows") { panelPart.put("vertexCount", 1L shl 61) }
        rejects("a negative count") { panelPart.put("indexCount", -3) }
        rejects("half a triangle") { panelPart.put("indexCount", 4) }
        rejects("a position that is not a number") { set(panelPart.getInt("positions") / 4, Float.NaN) }
        rejects("a normal that is infinite") { set(panelPart.getInt("normals") / 4, Float.POSITIVE_INFINITY) }
        rejects("an index past the vertices") { set(panelPart.getInt("indices") / 4 + 5, 4) }
        rejects("a negative index") { set(panelPart.getInt("indices") / 4, -1) }
        rejects("deep nesting", KitFixture().bytes("{\"a\":" + "[".repeat(200_000)))
        rejects("parts that multiply the memory") {
            json.put("panel", piece(*Array(200) { JSONObject(panelPart.toString()).put("positions", it * 4).put("vertexCount", 60).put("indexCount", 0).put("normals", it * 4).put("uvs", it * 4) }))
        }
        try {
            FenceKit.read(File("/does/not/exist.kit"))
            fail("a missing file was accepted")
        } catch (e: BadKitException) {
            assertTrue(e.message!!.isNotEmpty())
        }
    }

    @Test
    fun damagedBytesNeverCrash() {
        val whole = KitFixture().bytes()
        val random = Random(1)
        repeat(20_000) {
            val damaged = whole.copyOf()
            repeat(random.nextInt(1, 4)) { damaged[random.nextInt(damaged.size)] = random.nextInt().toByte() }
            try {
                val kit = FenceKit.parse(damaged)
                assertTrue(kit.panel.parts.all { mesh -> mesh.indices.all { it < mesh.positions.size / 3 } })
            } catch (_: BadKitException) {
            }
        }
    }

    @Test
    fun toleratesWhatItCanDrawWithout() {
        val kit = FenceKit.parse(KitFixture().apply {
            json.getJSONArray("gates").getJSONObject(0).put("type", "sliding")
            json.getJSONObject("posts").put("line", piece())
            set(panelPart.getInt("normals") / 4 + 2, 0f) // A normal without a direction.
        }.bytes())
        assertEquals("a kind of gate it does not know", listOf(1.5f), kit.gates.map { it.width })
        assertTrue(kit.posts.getValue(PostRole.LINE).parts.isEmpty())
        assertArrayEquals(floatArrayOf(0f, 1f, 0f), kit.panel.parts[0].normals.copyOf(3), 0f)
        val none = FenceKit.parse(KitFixture().apply { json.put("gates", JSONArray()) }.bytes())
        assertEquals(-1, none.gateIndex(GateLeaf.SINGLE, 1f))
    }
}
