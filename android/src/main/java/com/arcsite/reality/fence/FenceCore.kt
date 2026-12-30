package com.arcsite.reality.fence

import kotlin.math.abs

/** Port of ARFenceCore.swift: an operation log folded into a document. */
object FenceCore {
    data class SegmentKey(val startPostId: String, val endPostId: String)

    // Output schema and BIM ARFenceGateStyle share this spelling.
    enum class GateLeaf(val outputName: String) {
        SINGLE("single"),
        DOUBLE("double"),
    }

    /** Flush cases are captured at the range bounds, so a gate that hugs a post keeps hugging it through width changes and post moves. */
    sealed interface GatePlacement {
        data object FlushStart : GatePlacement
        data object FlushEnd : GatePlacement
        data class OffsetFromStart(val center: Float) : GatePlacement

        companion object {
            fun from(
                centerAlongRunXZ: Float,
                gateWidth: Float,
                runLengthXZ: Float,
                epsilon: Float = FENCE_EPSILON,
            ): GatePlacement {
                val halfWidth = gateWidth / 2
                if (centerAlongRunXZ <= halfWidth + epsilon) return FlushStart
                if (centerAlongRunXZ >= runLengthXZ - halfWidth - epsilon) return FlushEnd
                return OffsetFromStart(centerAlongRunXZ)
            }
        }
    }

    /** FITS: room to spare; FILLED: the gate is the opening (within tolerance); TOO_SHORT: the run cannot hold the gate. */
    enum class GateFit { FITS, FILLED, TOO_SHORT }

    data class ResolvedGate(val center: Float, val fit: GateFit)

    data class GateSpec(
        val startPostId: String,
        val endPostId: String,
        val placement: GatePlacement,
        val gateWidth: Float,
        val leaf: GateLeaf = GateLeaf.SINGLE,
        val facingFlipped: Boolean = false,
        val hingeFlipped: Boolean = false,
    ) {
        val segmentKey: SegmentKey get() = SegmentKey(startPostId, endPostId)

        // Never written back: intent stays in the log, geometry is resolved where it is consumed.
        fun resolve(runLengthXZ: Float, tolerance: Float): ResolvedGate {
            val halfWidth = gateWidth / 2
            if (abs(runLengthXZ - gateWidth) <= tolerance) {
                return ResolvedGate(runLengthXZ / 2, GateFit.FILLED)
            }
            val isTooShort = runLengthXZ < gateWidth
            val center = when (placement) {
                GatePlacement.FlushStart -> halfWidth
                GatePlacement.FlushEnd -> runLengthXZ - halfWidth
                is GatePlacement.OffsetFromStart ->
                    if (isTooShort) runLengthXZ / 2
                    else minOf(maxOf(placement.center, halfWidth), runLengthXZ - halfWidth)
            }
            return ResolvedGate(center, if (isTooShort) GateFit.TOO_SHORT else GateFit.FITS)
        }
    }

    /** null leaves the field as it is. */
    data class GatePatch(
        val placement: GatePlacement? = null,
        val gateWidth: Float? = null,
        val leaf: GateLeaf? = null,
        val facingFlipped: Boolean? = null,
        val hingeFlipped: Boolean? = null,
    )

    data class SegmentOverride(
        val styleBundleName: String? = null,
        val panelWidth: Float? = null,
        val panelHeight: Float? = null,
        val facingFlipped: Boolean = false,
    )

    sealed interface Operation {
        val id: String

        data class PlacePost(override val id: String, val position: Vec3) : Operation
        data class PlaceGate(override val id: String, val spec: GateSpec) : Operation
        data class ClosePath(override val id: String, val startPostId: String) : Operation
        data class StartNewRun(override val id: String) : Operation

        /** [cameraPose] is a column-major 4x4 camera-to-world matrix. */
        data class TakePhoto(override val id: String, val photoId: String, val cameraPose: FloatArray) : Operation {
            override fun equals(other: Any?): Boolean =
                other is TakePhoto && id == other.id && photoId == other.photoId && cameraPose.contentEquals(other.cameraPose)

            override fun hashCode(): Int = 31 * (31 * id.hashCode() + photoId.hashCode()) + cameraPose.contentHashCode()
        }

        data class MovePost(override val id: String, val postId: String, val to: Vec3) : Operation

        /** A null [segmentOverride] clears it. */
        data class SetSegmentOverride(override val id: String, val key: SegmentKey, val segmentOverride: SegmentOverride?) : Operation
        data class SetGateConfig(override val id: String, val gateId: String, val patch: GatePatch) : Operation
        data class DeleteSegment(override val id: String, val key: SegmentKey) : Operation
    }

    data class Post(val id: String, val position: Vec3)

    data class Gate(val id: String, val spec: GateSpec)

    data class Photo(val id: String, val photoId: String, val cameraPose: FloatArray) {
        override fun equals(other: Any?): Boolean =
            other is Photo && id == other.id && photoId == other.photoId && cameraPose.contentEquals(other.cameraPose)

        override fun hashCode(): Int = 31 * (31 * id.hashCode() + photoId.hashCode()) + cameraPose.contentHashCode()
    }

    /** A run is an ordered list of post ids; closed runs repeat the first id at the end. */
    data class Document(
        val posts: Map<String, Post> = emptyMap(),
        val runs: List<List<String>> = emptyList(),
        val gates: List<Gate> = emptyList(),
        val segmentOverrides: Map<SegmentKey, SegmentOverride> = emptyMap(),
        val photos: List<Photo> = emptyList(),
    ) {
        /** Segment to index in [runs], in run order. */
        val segmentRunIndexes: Map<SegmentKey, Int> by lazy {
            val indexes = LinkedHashMap<SegmentKey, Int>()
            runs.forEachIndexed { runIndex, run ->
                for (index in 1 until run.size) {
                    indexes[SegmentKey(run[index - 1], run[index])] = runIndex
                }
            }
            indexes
        }

        fun gateWithId(id: String): Gate? = gates.firstOrNull { it.id == id }

        fun gateOn(key: SegmentKey): Gate? = gates.lastOrNull { it.spec.segmentKey == key }

        fun segmentKeysTouching(postId: String): List<SegmentKey> =
            segmentRunIndexes.keys.filter { it.startPostId == postId || it.endPostId == postId }
    }

    data class DocumentDiff(
        val addedPostIds: Set<String> = emptySet(),
        val removedPostIds: Set<String> = emptySet(),
        val movedPostIds: Set<String> = emptySet(),
        val dirtySegmentKeys: Set<SegmentKey> = emptySet(),
    ) {
        val isEmpty: Boolean
            get() = addedPostIds.isEmpty() && removedPostIds.isEmpty() && movedPostIds.isEmpty() && dirtySegmentKeys.isEmpty()
    }

    /** A segment is dirty when it exists on only one side or its projected content (endpoint positions, gate, override) changed. */
    fun diff(from: Document, to: Document): DocumentDiff {
        val moved = to.posts.values
            .filter { post -> from.posts[post.id].let { it != null && it.position != post.position } }
            .mapTo(LinkedHashSet()) { it.id }
        val oldKeys = from.segmentRunIndexes.keys
        val newKeys = to.segmentRunIndexes.keys
        val dirty = LinkedHashSet<SegmentKey>()
        dirty += oldKeys - newKeys
        dirty += newKeys - oldKeys
        for (key in oldKeys.intersect(newKeys)) {
            if (key.startPostId in moved || key.endPostId in moved ||
                from.gateOn(key)?.spec != to.gateOn(key)?.spec ||
                from.segmentOverrides[key] != to.segmentOverrides[key]
            ) {
                dirty += key
            }
        }
        return DocumentDiff(
            addedPostIds = to.posts.keys - from.posts.keys,
            removedPostIds = from.posts.keys - to.posts.keys,
            movedPostIds = moved,
            dirtySegmentKeys = dirty,
        )
    }

    /** Total function: events referencing missing targets are no-ops. */
    fun fold(operations: List<Operation>): Document = Folder().fold(operations)

    private class Folder {
        private val posts = LinkedHashMap<String, Post>()
        private val runs = mutableListOf<List<String>>()
        private val gates = mutableListOf<Gate>()
        private val segmentOverrides = LinkedHashMap<SegmentKey, SegmentOverride>()
        private val photos = mutableListOf<Photo>()
        private var currentRun = listOf<String>()

        fun fold(operations: List<Operation>): Document {
            operations.forEach(::apply)
            endCurrentRun()
            val document = Document(posts, runs, gates, segmentOverrides, photos)
            // Gates whose segment no longer exists carry no geometry.
            return document.copy(gates = gates.filter { it.spec.segmentKey in document.segmentRunIndexes })
        }

        private fun apply(operation: Operation) {
            when (operation) {
                is Operation.PlacePost -> {
                    posts[operation.id] = Post(operation.id, operation.position)
                    currentRun = currentRun + operation.id
                }
                is Operation.ClosePath -> endCurrentRun(operation.startPostId)
                is Operation.StartNewRun -> endCurrentRun()
                is Operation.PlaceGate -> {
                    gates.removeAll { it.spec.segmentKey == operation.spec.segmentKey }
                    gates += Gate(operation.id, operation.spec)
                }
                is Operation.TakePhoto -> photos += Photo(operation.id, operation.photoId, operation.cameraPose)
                is Operation.MovePost ->
                    posts[operation.postId]?.let { posts[operation.postId] = it.copy(position = operation.to) }
                is Operation.SetSegmentOverride ->
                    if (operation.segmentOverride == null) segmentOverrides.remove(operation.key)
                    else segmentOverrides[operation.key] = operation.segmentOverride
                is Operation.SetGateConfig -> patchGate(operation.gateId, operation.patch)
                is Operation.DeleteSegment -> deleteSegment(operation.key)
            }
        }

        private fun endCurrentRun(closingWith: String? = null) {
            val run = if (closingWith == null) currentRun else currentRun + closingWith
            currentRun = emptyList()
            if (run.size >= 2) runs += run
        }

        private fun patchGate(gateId: String, patch: GatePatch) {
            val index = gates.indexOfFirst { it.id == gateId }
            if (index < 0) return
            val spec = gates[index].spec
            gates[index] = gates[index].copy(
                spec = spec.copy(
                    placement = patch.placement ?: spec.placement,
                    gateWidth = patch.gateWidth ?: spec.gateWidth,
                    leaf = patch.leaf ?: spec.leaf,
                    facingFlipped = patch.facingFlipped ?: spec.facingFlipped,
                    hingeFlipped = patch.hingeFlipped ?: spec.hingeFlipped,
                ),
            )
        }

        private fun deleteSegment(key: SegmentKey) {
            val index = adjacentIndex(key, currentRun)
            if (index != null) {
                val head = currentRun.subList(0, index).toList()
                if (head.size >= 2) runs += head
                currentRun = currentRun.drop(index)
            } else if (!deleteMaterializedSegment(key)) {
                return
            }
            gates.removeAll { it.spec.segmentKey == key }
            segmentOverrides.remove(key)
            // An endpoint left with no segment goes with the deleted one; a lone current post that was not an endpoint stays.
            for (postId in listOf(key.startPostId, key.endPostId)) {
                val isInRun = runs.any { postId in it } || (currentRun.size >= 2 && postId in currentRun)
                if (isInRun) continue
                posts.remove(postId)
                currentRun = currentRun.filter { it != postId }
            }
        }

        private fun deleteMaterializedSegment(key: SegmentKey): Boolean {
            for ((runIndex, run) in runs.withIndex()) {
                val index = adjacentIndex(key, run) ?: continue
                val head = run.take(index)
                val tail = run.drop(index)
                // Splitting a closed run reopens it as one stitched open run.
                val replacements =
                    if (run.first() == run.last() && run.size > 2) listOf(tail.dropLast(1) + head)
                    else listOf(head, tail)
                runs.removeAt(runIndex)
                runs.addAll(runIndex, replacements.filter { it.size >= 2 })
                return true
            }
            return false
        }

        private fun adjacentIndex(key: SegmentKey, run: List<String>): Int? =
            (1 until run.size).firstOrNull { run[it - 1] == key.startPostId && run[it] == key.endPostId }
    }
}
