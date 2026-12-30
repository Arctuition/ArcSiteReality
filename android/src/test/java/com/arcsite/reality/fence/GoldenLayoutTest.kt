package com.arcsite.reality.fence

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mesh vertices placed by the iOS code, against the same vertices through [Piece.transform]. */
class GoldenLayoutTest {
    private fun Piece.place(m: Vec3) = transform.let { t ->
        Vec3(
            t[0] * m.x + t[4] * m.y + t[8] * m.z + t[12],
            t[1] * m.x + t[5] * m.y + t[9] * m.z + t[13],
            t[2] * m.x + t[6] * m.y + t[10] * m.z + t[14],
        )
    }

    private fun error(piece: Piece, expected: Json): Float = expected.list("points").maxOf {
        val point = it as Json
        (piece.place(point.vec("m")) - point.vec("w")).length()
    }

    private fun compare(case: FixtureCase, tolerance: Float) {
        val pieces = case.layout.pieces(case.document, emptyList()).toMutableList()
        val expected = case.json.list("pieces").map { it as Json }
        assertEquals("${case.name}: piece count", expected.size, pieces.size)
        for (item in expected) {
            val part = Part.valueOf(item.text("part"))
            val key = if ("key" in item) item.key() else null
            val label = "${case.name}: $part ${key ?: item["postId"]} at ${item["alongStart"]}"
            val piece = checkNotNull(
                pieces.filter { it.part == part && it.key == key && it.postId == item["postId"] }.minByOrNull { error(it, item) },
            ) { "$label missing" }
            pieces.remove(piece)
            assertTrue("$label is off by ${error(piece, item)} m", error(piece, item) <= tolerance)
            if (part == Part.POST) continue
            assertEquals("$label alongStart", item.float("alongStart"), piece.alongStart, 1e-4f)
            assertEquals("$label length", item.float("length"), piece.length, 1e-4f)
            assertEquals("$label is clipped", "clipX" in item, piece.clipX != null)
            piece.clipX?.let { assertEquals("$label clipX", item.float("clipX"), it, 1e-4f) }
            assertEquals("$label tooShort", item["tooShort"] ?: false, piece.tooShort)
        }
    }

    @Test
    fun matchesSwift() {
        val cases = FixtureCase.load("layout.json")
        assertEquals(15, cases.size)
        cases.forEach { compare(it, 1e-3f) }
    }
}
