package com.arcsite.reality.ar

import com.google.android.filament.Engine
import com.google.android.filament.Texture
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** What ARCore sees around the fence, as the map that Filament takes reflections from. */
class Reflections(private val engine: Engine, private val size: Int) {
    val texture: Texture = Texture.Builder().width(size).height(size).levels(32 - Integer.numberOfLeadingZeros(size))
        .sampler(Texture.Sampler.SAMPLER_CUBEMAP).format(Texture.InternalFormat.R11F_G11F_B10F)
        .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE).build(engine)

    /** [cube] is from [pack]. */
    fun update(cube: ByteBuffer) {
        // Smaller levels are for rougher surfaces. Few samples will do for ARCore's 16 pixels.
        val options = Texture.PrefilterOptions().apply {
            sampleCount = 32
            mirror = false
        }
        val pixels = Texture.PixelBufferDescriptor(cube, Texture.Format.RGB, Texture.Type.HALF)
        texture.generatePrefilterMipmap(engine, pixels, IntArray(6) { it * size * size * PIXEL }, options)
    }

    fun destroy() = engine.destroyTexture(texture)

    companion object {
        private const val PIXEL = 3 * 2

        /** Copies ARCore's faces, RGBA in half floats, behind each other and without alpha. */
        fun pack(faces: List<ByteBuffer>, size: Int): ByteBuffer {
            val out = direct(faces.size * size * size * PIXEL)
            for (face in faces) {
                val from = face.duplicate().order(ByteOrder.nativeOrder())
                val rowBytes = from.remaining() / size
                for (y in 0 until size) for (x in 0 until size) for (channel in 0..2) {
                    out.putShort(from.getShort(from.position() + y * rowBytes + (x * 4 + channel) * 2))
                }
            }
            out.flip()
            return out
        }
    }
}
