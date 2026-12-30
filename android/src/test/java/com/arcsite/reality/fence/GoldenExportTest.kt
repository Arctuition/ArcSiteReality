package com.arcsite.reality.fence

import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test

/** The exported JSON against ARFenceOutputData's encoder: same keys, same values. */
class GoldenExportTest {
    private fun compare(path: String, expected: Any?, actual: Any?) {
        when {
            expected is Map<*, *> && actual is Map<*, *> -> {
                assertEquals("$path keys", expected.keys, actual.keys)
                expected.forEach { (name, value) -> compare("$path.$name", value, actual[name]) }
            }
            expected is List<*> && actual is List<*> -> {
                assertEquals("$path count", expected.size, actual.size)
                expected.forEachIndexed { index, value -> compare("$path[$index]", value, actual[index]) }
            }
            expected is Double && actual is Double -> assertEquals(path, expected, actual, 1e-4)
            expected != actual -> fail("$path: expected $expected but was $actual")
        }
    }

    @Test
    fun matchesSwift() {
        val cases = FixtureCase.load("export.json")
        assertEquals(13, cases.size)
        for (case in cases) {
            val output = FenceExporter.export(case.document, case.layout, case.fenceStyle)
            compare("${case.name} raw", case.json["raw"], JsonParser(output.toJson()).parse())
            compare("${case.name} regularized", case.json["regularized"], JsonParser(output.regularized().toJson()).parse())
        }
    }
}
