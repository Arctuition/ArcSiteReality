package com.arcsite.reality.fence

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LookTuningTest {
    @Test
    fun onlyChangedValuesAreKept() {
        val tuning = LookTuning()
        assertTrue(tuning.isDefault)
        assertEquals(emptyMap<String, Any>(), tuning.toMap())
        tuning[LookValue.SUN] = 0f
        tuning[LookValue.BOARD_EDGES] = 0.4f
        tuning[LookValue.METAL] = 1f
        assertEquals(mapOf("sun" to false, "boardEdges" to 0.4), tuning.toMap())
        tuning[LookValue.SUN] = 1f
        tuning.reset(LookValue.BOARD_EDGES)
        assertTrue(tuning.isDefault)
    }

    @Test
    fun storedValuesComeBackAndBadOnesDoNot() {
        val tuning = LookTuning()
        tuning[LookValue.ROUGHNESS] = -0.35f
        tuning[LookValue.ENVIRONMENT_TEXTURING] = 1f
        val again = LookTuning().apply { load(tuning.toMap()) }
        assertEquals(tuning.toMap(), again.toMap())
        again.load(mapOf(
            "sunStrength" to 99f, "sunHeight" to -5, "metal" to Float.NaN, "sun" to 0.0, "roughness" to true, "woodGrain" to "1", "hdrRendering" to false,
        ))
        assertEquals(mapOf("sunStrength" to 4.0, "sunHeight" to 5.0), again.toMap())
    }

    @Test
    fun everyDefaultCanBeSetInThePanel() {
        for (value in LookValue.entries) {
            assertEquals(value.key, value.default, value.fit(value.default))
            assertEquals(value.key, value.max, value.fit(value.max))
            assertEquals(value.key, value.min, value.fit(value.min))
        }
        assertEquals(LookValue.entries.size, LookValue.entries.map { it.key }.distinct().size)
    }

    @Test
    fun valuesAreReadable() {
        assertEquals("×1.50", LookValue.SUN_STRENGTH.text(1.5f))
        assertEquals("45°", LookValue.SUN_HEADING.text(45f))
        assertEquals("12 mm", LookValue.BOARD_EDGE_WIDTH.text(12f))
        assertEquals("+0.20", LookValue.ROUGHNESS.text(0.2f))
        assertEquals("-0.20", LookValue.ROUGHNESS.text(-0.2f))
        assertEquals("Off", LookValue.SUN.text(0f))
    }

    @Test
    fun whatWouldShowNothingIsNotOffered() {
        val chainLink = FenceKit.parse(checkNotNull(javaClass.getResourceAsStream("/kit/cl-res--black--4ft.kit")).readBytes())
        val tuning = LookTuning()
        assertNotNull(tuning.hint(LookValue.SUN_HEADING, chainLink))
        tuning[LookValue.SUN_FOLLOWS_CAMERA] = 0f
        assertNull(tuning.hint(LookValue.SUN_HEADING, chainLink))
        tuning[LookValue.SUN] = 0f
        for (value in listOf(LookValue.SUN_HEADING, LookValue.SUN_STRENGTH, LookValue.FENCE_SHADOW, LookValue.GROUND_SHADOW_STRENGTH)) {
            assertEquals(value.key, "Needs the sun", tuning.hint(value, chainLink))
        }
        assertNotNull(tuning.hint(LookValue.BOARD_EDGES, chainLink))
        assertNotNull(tuning.hint(LookValue.WOOD_GRAIN, chainLink))
        assertNull(tuning.hint(LookValue.METAL, chainLink))
        val wood = FenceKit.parse(KitFixture().bytes())
        assertNull(tuning.hint(LookValue.WOOD_GRAIN, wood))
        assertEquals("Needs dark edges", tuning.hint(LookValue.BOARD_EDGE_WIDTH, wood))
        assertEquals("Metal styles only", tuning.hint(LookValue.METAL, wood))
    }

    @Test
    fun theSunStandsWhereItIsPut() {
        val tuning = LookTuning()
        tuning[LookValue.SUN_HEADING] = 90f
        tuning[LookValue.SUN_HEIGHT] = 30f
        val sun = tuning.sunDirection()
        assertEquals(0.866f, sun.x, 1e-3f)
        assertEquals(0.5f, sun.y, 1e-3f)
        assertEquals(0f, sun.z, 1e-3f)
    }
}
