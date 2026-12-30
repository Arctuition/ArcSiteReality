package com.arcsite.reality.ar

import com.arcsite.reality.fence.Vec3
import com.google.ar.core.Anchor
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState

/**
 * How posts stay in place while ARCore corrects its map. Every post is held in all three ways at
 * once, so one walk compares them; the user picks which one is drawn and exported.
 */
enum class AnchorMode(val label: String) {
    OWN("own"), // An anchor per post: each may shift by itself, so lengths can change.
    FIRST("first"), // All relative to the first post: lengths are rigid, far ends may swing.
    NEAR("near 8m"), // Relative to a shared anchor at most 8 m away.
}

/** An ARCore anchor with a short name for the log. */
class NamedAnchor(val anchor: Anchor, val name: String)

class PostAnchor(val own: NamedAnchor, private val first: Held, private val near: Held) {
    /** A point fixed to another anchor. */
    class Held(val to: NamedAnchor, world: Vec3) {
        private val local = to.anchor.pose.inverse().transformPoint(floatArrayOf(world.x, world.y, world.z))
        val position get() = to.anchor.pose.transformPoint(local).toVec3()
    }

    fun anchor(mode: AnchorMode): NamedAnchor = when (mode) {
        AnchorMode.OWN -> own
        AnchorMode.FIRST -> first.to
        AnchorMode.NEAR -> near.to
    }

    fun position(mode: AnchorMode) = when (mode) {
        AnchorMode.OWN -> own.anchor.pose.position()
        AnchorMode.FIRST -> first.position
        AnchorMode.NEAR -> near.position
    }

    fun state(mode: AnchorMode): TrackingState = anchor(mode).anchor.trackingState
}

/** A camera pose that moves along with a post, whichever way posts are held; [anchorFor] gives the post's anchor. */
class HeldPose(world: Pose, anchorFor: (AnchorMode) -> Anchor) {
    private val anchors = AnchorMode.entries.associateWith(anchorFor)
    private val locals = anchors.mapValues { it.value.pose.inverse().compose(world) }
    fun pose(mode: AnchorMode): Pose = anchors.getValue(mode).pose.compose(locals.getValue(mode))
    fun state(mode: AnchorMode): TrackingState = anchors.getValue(mode).trackingState
}

/** Anchors are kept until the session closes, because later posts may hang on an undone one. */
class PostAnchors {
    private val shared = ArrayList<NamedAnchor>()
    private var reference: NamedAnchor? = null
    private var count = 0

    /** Offsets are frozen here, so only anchors whose pose is good right now may be hung on. */
    fun hold(anchor: Anchor): PostAnchor {
        val own = NamedAnchor(anchor, "a${++count}")
        val world = anchor.pose.position()
        fun distance(other: NamedAnchor) = (other.anchor.pose.position() - world).length()
        val near = shared.filter { it.anchor.trackingState == TrackingState.TRACKING && distance(it) <= MAX_DISTANCE }
            .minByOrNull(::distance) ?: own.also { shared += it }
        val first = reference?.takeIf { it.anchor.trackingState == TrackingState.TRACKING } ?: near.also { reference = it }
        return PostAnchor(own, PostAnchor.Held(first, world), PostAnchor.Held(near, world))
    }

    private companion object {
        /** Google's advice for how far content may be from its anchor. */
        const val MAX_DISTANCE = 8f
    }
}

fun FloatArray.toVec3() = Vec3(this[0], this[1], this[2])
fun Pose.position() = translation.toVec3()
