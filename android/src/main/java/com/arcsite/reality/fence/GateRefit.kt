package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.Gate
import com.arcsite.reality.fence.FenceCore.GateFit
import com.arcsite.reality.fence.FenceCore.GateLeaf
import com.arcsite.reality.fence.FenceCore.GatePatch
import com.arcsite.reality.fence.FenceCore.Operation
import kotlin.math.abs

/**
 * What another kit or gate width does to the gates. It rewrites the log instead of adding to it, so it is no undo step, and what
 * undo brings back fits the kit too. [removed] counts the gates that are lost.
 */
class GateRefit private constructor(val operations: List<Operation>, val removed: Int) {
    companion object {
        /**
         * Every gate gets the width nearest to its own that the kit of [layout] has, or [all] when that is given. [document] has
         * the posts where they are now.
         */
        fun plan(operations: List<Operation>, document: FenceCore.Document, layout: FenceLayout, all: KitGate? = null): GateRefit {
            val kit = layout.kit ?: return GateRefit(operations, 0)
            if (kit.gates.isEmpty()) {
                val others = operations.filterNot { it is Operation.PlaceGate || it is Operation.SetGateConfig }
                return GateRefit(others, FenceCore.fold(operations).gates.size)
            }
            val refitted = if (all != null) withWidth(operations, all) else withNearestWidths(operations, kit)
            val tooWide = FenceCore.fold(refitted).gates.filter { layout.gateFit(document, it.spec) == GateFit.TOO_SHORT }
            return GateRefit(without(refitted, tooWide), tooWide.size)
        }

        private fun withWidth(operations: List<Operation>, gate: KitGate) = operations.mapNotNull { op ->
            when (op) {
                is Operation.PlaceGate -> op.copy(spec = op.spec.copy(gateWidth = gate.width, leaf = gate.leaf))
                is Operation.SetGateConfig ->
                    op.copy(patch = op.patch.copy(gateWidth = null, leaf = null)).takeIf { it.patch != GatePatch() }
                else -> op
            }
        }

        private fun withNearestWidths(operations: List<Operation>, kit: FenceKit): List<Operation> {
            val leaves = HashMap<String, GateLeaf>() // By gate.
            /** Null when the width is right as it is. */
            fun other(leaf: GateLeaf, width: Float) =
                kit.gates[kit.gateIndex(leaf, width)].takeIf { it.leaf != leaf || abs(it.width - width) > FENCE_EPSILON }
            return operations.map { op ->
                when (op) {
                    is Operation.PlaceGate -> {
                        leaves[op.id] = op.spec.leaf
                        other(op.spec.leaf, op.spec.gateWidth)?.let { op.copy(spec = op.spec.copy(gateWidth = it.width, leaf = it.leaf)) } ?: op
                    }
                    is Operation.SetGateConfig -> {
                        val leaf = op.patch.leaf ?: leaves[op.gateId] ?: GateLeaf.SINGLE
                        leaves[op.gateId] = leaf
                        val gate = op.patch.gateWidth?.let { other(leaf, it) }
                        if (gate == null) op else op.copy(patch = op.patch.copy(gateWidth = gate.width, leaf = gate.leaf))
                    }
                    else -> op
                }
            }
        }

        /** Also without the gates that [gates] had replaced on the same sections: they must not come back now. */
        private fun without(operations: List<Operation>, gates: List<Gate>): List<Operation> {
            if (gates.isEmpty()) return operations
            val sections = gates.mapTo(HashSet()) { it.spec.segmentKey }
            val ids = operations.filterIsInstance<Operation.PlaceGate>().filter { it.spec.segmentKey in sections }.mapTo(HashSet()) { it.id }
            return operations.filterNot { it.id in ids || (it is Operation.SetGateConfig && it.gateId in ids) }
        }
    }
}
