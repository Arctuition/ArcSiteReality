package com.arcsite.reality.fence

import com.arcsite.reality.fence.FenceCore.GateFit
import com.arcsite.reality.fence.FenceCore.SegmentKey
import kotlin.math.abs
import kotlin.math.cos

enum class Part { PANEL, POST, GATE }

/**
 * One model instance to draw.
 *
 * [transform] is a column-major 4x4 from model space (the coordinates of the mesh) to world. It holds scale, the shear that
 * follows a slope, and mirroring; a mirrored piece has a negative determinant, so its triangle winding is reversed.
 */
class Piece(
    val part: Part,
    val transform: FloatArray,
    /** Keep model x <= clipX + 1e-4; null draws the whole mesh. */
    val clipX: Float?,
    /** null for user-placed posts. */
    val key: SegmentKey?,
    /** Set only for user-placed posts. */
    val postId: String?,
    /** Metres from the segment's start post, measured level (XZ). */
    val alongStart: Float,
    /** Level length covered; 0 for posts. */
    val length: Float,
    val tooShort: Boolean = false,
    /** Which post of the kit, for posts. */
    val role: PostRole = PostRole.LINE,
    /** Which of the kit's gates, for gates; -1 without a kit. */
    val gateIndex: Int = -1,
)

class SegmentHit(val key: SegmentKey, val alongRunXZ: Float, val runLengthXZ: Float, val distance: Float)

/**
 * Port of ARFenceSceneBuilder.swift and of the gate layout in ARFenceViewModel.swift: a document in, model transforms out.
 *
 * A [kit]'s pieces already have their real size and place against the post axis, so they are only moved, turned, mirrored and
 * sheared along a slope. Models given as [bounds] are centred on the run and scaled to the chosen sizes: only the golden tests
 * still do that, to compare this with the Swift code.
 */
class FenceLayout private constructor(
    val bounds: StyleBounds,
    val panelWidth: Float,
    val panelHeight: Float,
    val kit: FenceKit?,
) {
    constructor(bounds: StyleBounds, panelWidth: Float, panelHeight: Float) : this(bounds, panelWidth, panelHeight, null)

    constructor(kit: FenceKit) : this(
        StyleBounds(kit.panel.bounds, kit.posts.getValue(PostRole.GATE).bounds, kit.gates.firstOrNull()?.piece?.bounds ?: kit.panel.bounds),
        kit.sectionWidth, kit.height, kit,
    )

    /** Level distance between the centres of two user-placed posts. */
    val minimumPostSpacing: Float = maxOf(bounds.post.size.x, bounds.post.size.z) * 2

    private val postFootprintX = maxOf(bounds.post.size.x, FENCE_EPSILON)
    private val postFootprintZ = maxOf(bounds.post.size.z, FENCE_EPSILON)

    // A run may be one post footprint shorter than its gate: the overhang hides inside the posts.
    private val gateFitTolerance = postFootprintX

    /**
     * [openRun] is not needed for drawing: [FenceCore.fold] already puts an open run of 2+ posts in [FenceCore.Document.runs],
     * and a lone post is in [FenceCore.Document.posts].
     */
    @Suppress("UNUSED_PARAMETER")
    fun pieces(document: FenceCore.Document, openRun: List<String>): List<Piece> {
        val pieces = mutableListOf<Piece>()
        document.posts.values.mapTo(pieces) { userPost(document, it) }
        for (key in document.segmentRunIndexes.keys) {
            val run = runLine(document, key) ?: continue
            val gate = document.gateOn(key)
            val segment = SegmentBuilder(key, document.segmentOverrides[key], pieces)
            if (gate == null) segment.addRun(run.start, run.end, 0f) else segment.addGateRun(run, gate.spec)
        }
        return pieces
    }

    /** World position of the gate's centre on the line between its posts. */
    fun gateCenter(document: FenceCore.Document, gate: FenceCore.Gate): Vec3? {
        val run = runLine(document, gate.spec.segmentKey) ?: return null
        return run.at(gate.spec.resolve(run.lengthXZ, gateFitTolerance).center)
    }

    fun gateFit(document: FenceCore.Document, spec: FenceCore.GateSpec): GateFit? =
        runLine(document, spec.segmentKey)?.let { spec.resolve(it.lengthXZ, gateFitTolerance).fit }

    /** Allowed gate centres along the run; never empty. */
    fun gateRange(document: FenceCore.Document, spec: FenceCore.GateSpec): ClosedFloatingPointRange<Float> {
        val halfWidth = spec.gateWidth / 2
        val runLength = runLine(document, spec.segmentKey)?.lengthXZ ?: 0f
        return halfWidth..maxOf(runLength - halfWidth, halfWidth + FENCE_EPSILON)
    }

    fun canPlacePost(document: FenceCore.Document, position: Vec3, ignoringPostId: String? = null): Boolean =
        document.posts.values.all { it.id == ignoringPostId || (position - it.position).lengthXZ() >= minimumPostSpacing }

    /** Nearest segment whose upright rectangle, from the line between its posts up to its panel height, is hit by a world ray. */
    fun pickSegment(document: FenceCore.Document, origin: Vec3, direction: Vec3): SegmentHit? {
        val directionLength = direction.length()
        if (directionLength <= NORMALIZATION_EPSILON) return null
        val ray = direction * (1 / directionLength)
        return document.segmentRunIndexes.keys.mapNotNull { key ->
            val run = runLine(document, key) ?: return@mapNotNull null
            val facing = ray.dot(run.crossAxis)
            if (abs(facing) <= NORMALIZATION_EPSILON) return@mapNotNull null
            val distance = (run.start - origin).dot(run.crossAxis) / facing
            val hit = origin + ray * distance
            val along = (hit - run.start).dot(run.axis)
            if (distance <= 0 || along < 0 || along > run.lengthXZ) return@mapNotNull null
            val height = hit.y - run.at(along).y
            if (height < 0 || height > (document.segmentOverrides[key]?.panelHeight ?: panelHeight)) return@mapNotNull null
            SegmentHit(key, along, run.lengthXZ, distance)
        }.minByOrNull { it.distance }
    }

    /** The straight line between two points on the ground; [axis] and [crossAxis] are level unit vectors. */
    private class RunLine(val start: Vec3, val end: Vec3) {
        val delta = end - start
        val lengthXZ = delta.lengthXZ()
        val axis = Vec3(delta.x / lengthXZ, 0f, delta.z / lengthXZ)
        val crossAxis = Vec3(-axis.z, 0f, axis.x)

        fun at(alongXZ: Float): Vec3 = start + delta * (alongXZ / lengthXZ)

        /** Rise over a level distance. */
        fun lift(distanceXZ: Float): Float = delta.y * distanceXZ / lengthXZ
    }

    private fun runLine(start: Vec3, end: Vec3): RunLine? =
        RunLine(start, end).takeIf { it.lengthXZ > NORMALIZATION_EPSILON }

    private fun runLine(document: FenceCore.Document, key: SegmentKey): RunLine? {
        val start = document.posts[key.startPostId] ?: return null
        val end = document.posts[key.endPostId] ?: return null
        return runLine(start.position, end.position)
    }

    // Posts and gates scale with the panel, whose own height is the reference.
    private fun heightScale(height: Float): Float =
        maxOf(height / maxOf(bounds.panel.size.y, FENCE_EPSILON), FENCE_EPSILON)

    private fun userPost(document: FenceCore.Document, post: FenceCore.Post): Piece {
        if (kit != null) return kitUserPost(document, post)
        // The tallest neighbouring segment wins so the clipped panel end stays inside the post.
        val height = document.segmentKeysTouching(post.id)
            .mapNotNull { document.segmentOverrides[it]?.panelHeight }
            .fold(panelHeight, ::maxOf)
        val center = bounds.post.center
        return Piece(
            part = Part.POST,
            transform = postTransform(post.position, postAxis(document, post.id), heightScale(height), -center.x, -center.z),
            clipX = null,
            key = null,
            postId = post.id,
            alongStart = 0f,
            length = 0f,
        )
    }

    /**
     * Port of ARFenceKitLayout.swift. A post's +x side is where its fence is: chain link's tension bar stands there. So a gate post
     * has its back to its gate, and one without any fence beside it is bare.
     */
    private fun kitUserPost(document: FenceCore.Document, post: FenceCore.Post): Piece {
        val run = document.runs.firstOrNull { post.id in it }.orEmpty()
        val index = run.indexOf(post.id)
        val isClosed = run.size > 2 && run.first() == run.last()
        val before = (if (index == 0 && isClosed) run[run.size - 2] else run.getOrNull(index - 1))?.let { SegmentKey(it, post.id) }
        val after = run.getOrNull(index + 1)?.let { SegmentKey(post.id, it) }
        val arriving = before?.let { runLine(document, it)?.axis }
        val leaving = after?.let { runLine(document, it)?.axis }
        val gateBefore = before != null && gateReaches(document, before, post.id)
        val gateAfter = after != null && gateReaches(document, after, post.id)

        fun piece(role: PostRole, axis: Vec3?, mirrored: Boolean, bare: Boolean = false) =
            kitPost(role, post.position, axis ?: X_AXIS, mirrored, bare, null, post.id, 0f)
        return when {
            gateAfter -> piece(PostRole.GATE, arriving ?: leaving, mirrored = true, bare = arriving == null || gateBefore)
            gateBefore -> piece(PostRole.GATE, leaving ?: arriving, mirrored = false, bare = leaving == null)
            arriving != null && leaving != null ->
                piece(if (arriving.dot(leaving) < CORNER_COSINE) PostRole.CORNER else PostRole.LINE, leaving, mirrored = false)
            arriving != null -> piece(PostRole.END, arriving, mirrored = true)
            else -> piece(PostRole.END, leaving, mirrored = false, bare = leaving == null)
        }
    }

    private fun kitPost(
        role: PostRole,
        position: Vec3,
        axis: Vec3,
        mirrored: Boolean,
        bare: Boolean,
        key: SegmentKey?,
        postId: String?,
        alongStart: Float,
    ): Piece {
        // The post itself reaches as far to both sides; its fittings stand further out on +x.
        val clipX = kit?.posts?.get(role)?.bounds?.takeIf { bare && it.max.x > -it.min.x + FENCE_EPSILON }?.let { -it.min.x }
        return Piece(Part.POST, kitPostTransform(position, axis, mirrored), clipX, key, postId, alongStart, 0f, role = role)
    }

    /** The gate on this segment is so near to the post that it hangs on it. */
    private fun gateReaches(document: FenceCore.Document, key: SegmentKey, postId: String): Boolean {
        val spec = document.gateOn(key)?.spec ?: return false
        val length = runLine(document, key)?.lengthXZ ?: return false
        val resolved = spec.resolve(length, gateFitTolerance)
        val gap = (if (postId == key.startPostId) resolved.center else length - resolved.center) - spec.gateWidth / 2
        return resolved.fit != GateFit.FITS || gap < postFootprintX + FENCE_EPSILON
    }

    // A post faces its outgoing segment; the last of an open run faces along its incoming one.
    private fun postAxis(document: FenceCore.Document, postId: String): Vec3 {
        val run = document.runs.firstOrNull { postId in it } ?: return X_AXIS
        val from = minOf(run.indexOf(postId), run.size - 2)
        return runLine(document, SegmentKey(run[from], run[from + 1]))?.axis ?: X_AXIS
    }

    private fun postTransform(position: Vec3, axis: Vec3, heightScale: Float, offsetX: Float, offsetZ: Float): FloatArray =
        transform(
            origin = position,
            axis = axis,
            scaleX = 1f, offsetX = offsetX,
            scaleY = heightScale, shearY = 0f, offsetY = -bounds.post.min.y * heightScale,
            scaleZ = 1f, offsetZ = offsetZ,
        )

    /** The kit's posts have their fence on +x. [mirrored] turns that around and keeps the front where it is. */
    private fun kitPostTransform(position: Vec3, axis: Vec3, mirrored: Boolean): FloatArray =
        transform(
            origin = position,
            axis = axis,
            scaleX = if (mirrored) -1f else 1f, offsetX = 0f,
            scaleY = 1f, shearY = 0f, offsetY = 0f,
            scaleZ = 1f, offsetZ = 0f,
        )

    /** Adds the pieces of one segment, with the segment's override applied over the run-level values. */
    private inner class SegmentBuilder(
        private val key: SegmentKey,
        override: FenceCore.SegmentOverride?,
        private val pieces: MutableList<Piece>,
    ) {
        private val panelWidth = override?.panelWidth ?: this@FenceLayout.panelWidth
        private val heightScale = heightScale(override?.panelHeight ?: panelHeight)
        private val facingFlipped = override?.facingFlipped ?: false

        /** Panels from [start], the last one cut at [end], with a post between each pair. Returns the posts' positions. */
        fun addRun(start: Vec3, end: Vec3, offsetAlongRun: Float): List<Vec3> {
            val run = runLine(start, end) ?: return emptyList()
            if (kit != null) return addKitRun(run, offsetAlongRun)
            val posts = mutableListOf<Vec3>()
            val baseLength = maxOf(panelWidth, NORMALIZATION_EPSILON)
            var processed = 0f
            while (processed < run.lengthXZ) {
                val remaining = run.lengthXZ - processed
                val isLast = remaining <= panelWidth + NORMALIZATION_EPSILON
                addModel(
                    part = Part.PANEL,
                    model = bounds.panel,
                    origin = run.at(processed),
                    axis = run.axis,
                    baseLength = baseLength,
                    length = if (isLast) minOf(baseLength, remaining) else baseLength,
                    lift = run.lift(baseLength),
                    alongStart = offsetAlongRun + processed,
                    mirrorX = false,
                    mirrorZ = facingFlipped,
                )
                processed += baseLength
                if (!isLast) {
                    val position = run.at(processed)
                    addPost(position, run.axis, offsetAlongRun + processed, PostRole.LINE)
                    posts += position
                }
            }
            return posts
        }

        private fun addKitRun(run: RunLine, offsetAlongRun: Float): List<Vec3> {
            val posts = mutableListOf<Vec3>()
            var along = 0f
            for (length in kitSections(run.lengthXZ)) {
                val origin = run.at(along)
                if (along > 0f) {
                    addPost(origin, run.axis, offsetAlongRun + along, PostRole.LINE)
                    posts += origin
                }
                addModel(
                    Part.PANEL, bounds.panel, origin, run.axis, baseLength = panelWidth, length = length, lift = run.lift(panelWidth),
                    alongStart = offsetAlongRun + along, mirrorX = false, mirrorZ = facingFlipped,
                )
                along += length
            }
            return posts
        }

        /**
         * Whole sections, the last one cut. When a line post would stand in the end post or almost touch it, the last two share
         * the length: many panels stop at the post's face, so leaving that post out would open a gap.
         */
        private fun kitSections(length: Float): List<Float> {
            val count = ((length + SECTION_SLACK) / panelWidth).toInt()
            val left = length - count * panelWidth
            val whole = List(count) { panelWidth }
            return when {
                left <= SECTION_SLACK -> whole
                count > 0 && left <= postFootprintX * 2 -> whole.dropLast(1) + List(2) { (panelWidth + left) / 2 }
                else -> whole + left
            }
        }

        fun addGateRun(run: RunLine, spec: FenceCore.GateSpec) {
            val resolved = spec.resolve(run.lengthXZ, gateFitTolerance)
            val gateStart = resolved.center - spec.gateWidth / 2
            val gateEnd = resolved.center + spec.gateWidth / 2
            // Side runs and side posts only when the gate fits with room to spare; otherwise it spans post to post.
            val fits = resolved.fit == GateFit.FITS
            val occupied = mutableListOf(run.start, run.end)
            if (fits && gateStart > FENCE_EPSILON) {
                occupied += addRun(run.start, run.at(gateStart), 0f)
            }
            addModel(
                part = Part.GATE,
                model = bounds.gate,
                origin = run.at(gateStart),
                axis = run.axis,
                baseLength = spec.gateWidth,
                length = spec.gateWidth,
                lift = run.lift(spec.gateWidth),
                alongStart = gateStart,
                mirrorX = spec.hingeFlipped,
                mirrorZ = spec.facingFlipped != facingFlipped,
                tooShort = resolved.fit == GateFit.TOO_SHORT,
                gateIndex = kit?.gateIndex(spec.leaf, spec.gateWidth) ?: -1,
            )
            if (!fits) return
            if (gateEnd < run.lengthXZ - FENCE_EPSILON) {
                occupied += addRun(run.at(gateEnd), run.end, gateEnd)
            }
            for (along in listOf(gateStart, gateEnd)) {
                val position = run.at(along)
                if (occupied.any { footprintsOverlap(position - it, run) }) continue
                addPost(position, run.axis, along, PostRole.GATE, mirrored = along == gateStart)
                occupied += position
            }
        }

        private fun footprintsOverlap(delta: Vec3, run: RunLine): Boolean =
            abs(delta.dot(run.axis)) < postFootprintX + FENCE_EPSILON &&
                abs(delta.dot(run.crossAxis)) < postFootprintZ + FENCE_EPSILON

        private fun addPost(position: Vec3, axis: Vec3, alongStart: Float, role: PostRole, mirrored: Boolean = false) {
            pieces +=
                if (kit != null) kitPost(role, position, axis, mirrored, false, key, null, alongStart)
                else Piece(Part.POST, postTransform(position, axis, heightScale, 0f, 0f), null, key, null, alongStart, 0f)
        }

        private fun addModel(
            part: Part,
            model: Bounds,
            origin: Vec3,
            axis: Vec3,
            baseLength: Float,
            length: Float,
            lift: Float,
            alongStart: Float,
            mirrorX: Boolean,
            mirrorZ: Boolean,
            tooShort: Boolean = false,
            gateIndex: Int = -1,
        ) {
            if (baseLength <= FENCE_EPSILON || length <= FENCE_EPSILON) return
            if (kit != null) {
                pieces += Piece(
                    part = part,
                    transform = transform(
                        origin = origin,
                        axis = axis,
                        scaleX = if (mirrorX) -1f else 1f,
                        offsetX = if (mirrorX) baseLength else 0f,
                        scaleY = 1f,
                        // y rises with the distance along the run, which counts down when mirrored.
                        shearY = (if (mirrorX) -1f else 1f) * lift / baseLength,
                        offsetY = if (mirrorX) lift else 0f,
                        scaleZ = if (mirrorZ) -1f else 1f,
                        offsetZ = 0f,
                    ),
                    clipX = if (length < baseLength - FENCE_EPSILON) length else null,
                    key = key,
                    postId = null,
                    alongStart = alongStart,
                    length = length,
                    tooShort = tooShort,
                    gateIndex = gateIndex,
                )
                return
            }
            val modelWidth = maxOf(model.size.x, FENCE_EPSILON)
            val widthScale = baseLength / modelWidth
            val signX = if (mirrorX) -1f else 1f
            pieces += Piece(
                part = part,
                transform = transform(
                    origin = origin,
                    axis = axis,
                    scaleX = signX * widthScale,
                    offsetX = (if (mirrorX) model.max.x else -model.min.x) * widthScale,
                    scaleY = heightScale,
                    // The iOS shader lifts by lift * (x / modelWidth + 0.5), x being the mirrored one.
                    shearY = signX * lift / modelWidth,
                    offsetY = lift / 2 - model.min.y * heightScale,
                    scaleZ = if (mirrorZ) -1f else 1f,
                    offsetZ = if (mirrorZ) model.center.z else -model.center.z,
                ),
                clipX = if (length < baseLength - FENCE_EPSILON) model.min.x + length / widthScale else null,
                key = key,
                postId = null,
                alongStart = alongStart,
                length = length,
                tooShort = tooShort,
            )
        }
    }

    private companion object {
        val X_AXIS = Vec3(1f, 0f, 0f)

        /** A run that turns less than 10 degrees passes through a line post. Hand-placed posts are never quite in line. */
        val CORNER_COSINE = cos(Math.toRadians(10.0)).toFloat()

        /** Metres; a run may be this much off a whole number of sections. */
        const val SECTION_SLACK = 1e-3f

        /**
         * World = [origin] + yaw([axis]) * local, where local = (scaleX x + offsetX, scaleY y + shearY x + offsetY, scaleZ z + offsetZ)
         * and yaw turns +X onto the level unit vector [axis].
         */
        fun transform(
            origin: Vec3,
            axis: Vec3,
            scaleX: Float,
            offsetX: Float,
            scaleY: Float,
            shearY: Float,
            offsetY: Float,
            scaleZ: Float,
            offsetZ: Float,
        ): FloatArray = floatArrayOf(
            axis.x * scaleX, shearY, axis.z * scaleX, 0f,
            0f, scaleY, 0f, 0f,
            -axis.z * scaleZ, 0f, axis.x * scaleZ, 0f,
            origin.x + axis.x * offsetX - axis.z * offsetZ, origin.y + offsetY, origin.z + axis.z * offsetX + axis.x * offsetZ, 1f,
        )
    }
}
