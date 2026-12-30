package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePlacement
import com.arcsite.reality.fence.FenceCore.GateSpec
import com.arcsite.reality.fence.FenceCore.Operation
import com.arcsite.reality.fence.FenceCore.SegmentKey
import com.arcsite.reality.fence.FenceCore.SegmentOverride

/** Just enough JSON for the fixtures; org.json is only a stub in Android unit tests. */
internal class JsonParser(private val text: String) {
    private var at = 0

    fun parse(): Any? = value().also {
        skipSpace()
        require(at == text.length) { "trailing text at $at" }
    }

    private fun skipSpace() {
        while (at < text.length && text[at].isWhitespace()) at++
    }

    private fun take(c: Char) {
        skipSpace()
        require(text[at] == c) { "expected $c at $at" }
        at++
    }

    private fun value(): Any? {
        skipSpace()
        return when (text[at]) {
            '{' -> buildMap { list('{', '}') { val k = string(); take(':'); put(k, value()) } }
            '[' -> buildList { list('[', ']') { add(value()) } }
            '"' -> string()
            't' -> { at += 4; true }
            'f' -> { at += 5; false }
            'n' -> { at += 4; null }
            else -> {
                val start = at
                while (at < text.length && text[at] in "+-.eE0123456789") at++
                text.substring(start, at).toDouble()
            }
        }
    }

    private fun list(open: Char, close: Char, item: () -> Unit) {
        take(open)
        skipSpace()
        if (text[at] == close) { at++; return }
        while (true) {
            item()
            skipSpace()
            if (text[at++] == close) return
        }
    }

    private fun string(): String {
        take('"')
        val out = StringBuilder()
        while (text[at] != '"') {
            if (text[at] == '\\') at++
            out.append(text[at++])
        }
        at++
        return out.toString()
    }
}

internal typealias Json = Map<*, *>

internal fun Json.map(name: String) = this[name] as Json
internal fun Json.list(name: String) = this[name] as List<*>
internal fun Json.text(name: String) = this[name] as String
internal fun Json.float(name: String) = (this[name] as Double).toFloat()
internal fun Json.flag(name: String) = this[name] as Boolean
internal fun Json.vec(name: String) = list(name).map { (it as Double).toFloat() }.let { (x, y, z) -> Vec3(x, y, z) }
internal fun Json.key(name: String = "key") = map(name).let { SegmentKey(it.text("a"), it.text("b")) }

/** One case written by the real Swift code: layout.json and export.json come from the iOS package. */
internal class FixtureCase(val json: Json) {
    val name = json.text("name")
    val fenceStyle = json.float("fenceStyle").toInt()
    val layout = json.map("bounds").let { b ->
        fun bounds(part: String) = b.map(part).let { Bounds(it.vec("min"), it.vec("max")) }
        FenceLayout(StyleBounds(bounds("panel"), bounds("post"), bounds("gate")), json.float("panelWidth"), json.float("panelHeight"))
    }
    val document = FenceCore.fold(json.list("ops").map { operation(it as Json) })

    private fun operation(op: Json): Operation {
        val id = op.text("id")
        return when (val kind = op.text("op")) {
            "placePost" -> Operation.PlacePost(id, op.vec("p"))
            "closePath" -> Operation.ClosePath(id, op.text("start"))
            "startNewRun" -> Operation.StartNewRun(id)
            "movePost" -> Operation.MovePost(id, op.text("post"), op.vec("p"))
            "delete" -> Operation.DeleteSegment(id, op.key())
            "takePhoto" -> Operation.TakePhoto(id, op.text("photo"), op.list("pose").map { (it as Double).toFloat() }.toFloatArray())
            "override" -> Operation.SetSegmentOverride(
                id, op.key(),
                SegmentOverride(
                    panelWidth = (op["width"] as Double?)?.toFloat(),
                    panelHeight = (op["height"] as Double?)?.toFloat(),
                    facingFlipped = op.flag("facing"),
                ),
            )
            "placeGate" -> Operation.PlaceGate(
                id,
                GateSpec(
                    startPostId = op.key().startPostId,
                    endPostId = op.key().endPostId,
                    placement = when (op.text("placement")) {
                        "start" -> GatePlacement.FlushStart
                        "end" -> GatePlacement.FlushEnd
                        else -> GatePlacement.OffsetFromStart(op.float("center"))
                    },
                    gateWidth = op.float("width"),
                    leaf = GateLeaf.entries.first { it.outputName == op.text("leaf") },
                    facingFlipped = op.flag("facing"),
                    hingeFlipped = op.flag("hinge"),
                ),
            )
            else -> error("unknown operation $kind")
        }
    }

    companion object {
        fun load(file: String): List<FixtureCase> {
            val text = checkNotNull(FixtureCase::class.java.getResource("/fence/$file")) { file }.readText()
            return (JsonParser(text).parse() as List<*>).map { FixtureCase(it as Json) }
        }
    }
}
