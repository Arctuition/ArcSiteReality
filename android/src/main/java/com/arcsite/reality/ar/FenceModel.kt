package com.arcsite.reality.ar

import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.arcsite.reality.fence.BoardDetail
import com.arcsite.reality.fence.Bounds
import com.arcsite.reality.fence.FenceExporter
import com.arcsite.reality.fence.FenceKit
import com.arcsite.reality.fence.FenceLayout
import com.arcsite.reality.fence.KitMask
import com.arcsite.reality.fence.KitMesh
import com.arcsite.reality.fence.LookTuning
import com.arcsite.reality.fence.LookValue
import com.arcsite.reality.fence.MaskMipmaps
import com.arcsite.reality.fence.Part
import com.arcsite.reality.fence.Piece
import com.google.android.filament.Engine
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.SurfaceOrientation
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.android.TextureHelper
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.IdentityHashMap

fun direct(bytes: Int): ByteBuffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())

/** Everything the plugin ships lies in this folder, apart from the app's own assets. */
const val ASSETS = "arcsite_reality"

/** What a fence is drawn with: a kit from the engine, and how its pieces are laid out. */
class KitLook(val kit: FenceKit) {
    /** The number the output uses for the kind of fence. */
    val fenceStyle = FenceExporter.fenceStyle(kit.material)
    val layout = FenceLayout(kit)
}

/** Triangles on the GPU. */
class GpuMesh(private val engine: Engine, val vertices: VertexBuffer, val indices: IndexBuffer) {
    fun destroy() {
        engine.destroyVertexBuffer(vertices)
        engine.destroyIndexBuffer(indices)
    }

    companion object {
        /** Null when there is nothing to draw. */
        fun create(
            engine: Engine,
            positions: FloatArray,
            normals: FloatArray,
            uvs: FloatArray,
            indices: IntArray,
            /** Only a normal map needs tangents along the uvs; without one, uvs may all be the same. */
            normalMapped: Boolean = true,
        ): GpuMesh? {
            if (indices.size < 3) return null
            val count = positions.size / 3
            val pos = direct(positions.size * 4).apply { asFloatBuffer().put(positions) }
            val nor = direct(normals.size * 4).apply { asFloatBuffer().put(normals) }
            val uv = direct(uvs.size * 4).apply { asFloatBuffer().put(uvs) }
            val idx = direct(indices.size * 4).apply { asIntBuffer().put(indices) }
            // Filament takes the tangent frame as one quaternion per vertex.
            val quats = direct(count * 16)
            val orientation = SurfaceOrientation.Builder().vertexCount(count).normals(nor).apply {
                if (normalMapped) positions(pos).uvs(uv).triangleCount(indices.size / 3).triangles_uint32(idx)
            }.build()
            orientation.getQuatsAsFloat(quats)
            orientation.destroy()
            val vb = VertexBuffer.Builder().vertexCount(count).bufferCount(3)
                .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 12)
                .attribute(VertexBuffer.VertexAttribute.TANGENTS, 1, VertexBuffer.AttributeType.FLOAT4, 0, 16)
                .attribute(VertexBuffer.VertexAttribute.UV0, 2, VertexBuffer.AttributeType.FLOAT2, 0, 8)
                .build(engine)
            vb.setBufferAt(engine, 0, pos)
            vb.setBufferAt(engine, 1, quats)
            vb.setBufferAt(engine, 2, uv)
            val ib = IndexBuffer.Builder().indexCount(indices.size)
                .bufferType(IndexBuffer.Builder.IndexType.UINT).build(engine)
            ib.setBuffer(engine, idx)
            return GpuMesh(engine, vb, ib)
        }
    }
}

/** Triangles with one material, kept on the CPU too because the last panel of a run is cut there. */
class Primitive(
    private val engine: Engine,
    val positions: FloatArray,
    val normals: FloatArray,
    val uvs: FloatArray,
    val indices: IntArray,
    val material: MaterialInstance,
    val marked: MaterialInstance,
    private val normalMapped: Boolean,
) {
    private val whole = lazy(LazyThreadSafetyMode.NONE) { upload(positions, normals, uvs, indices) }
    val mesh: GpuMesh? by whole

    fun upload(positions: FloatArray, normals: FloatArray, uvs: FloatArray, indices: IntArray) =
        GpuMesh.create(engine, positions, normals, uvs, indices, normalMapped)

    fun destroy() {
        if (whole.isInitialized()) mesh?.destroy()
    }
}

/** A look's meshes and materials on the GPU. */
abstract class FenceModel(protected val engine: Engine) {
    private val textures = ArrayList<Texture>()
    private val instances = ArrayList<MaterialInstance>()

    abstract fun primitives(piece: Piece): List<Primitive>
    abstract fun bounds(piece: Piece): Bounds
    protected abstract fun allPrimitives(): Collection<Primitive>

    open fun destroy() {
        allPrimitives().forEach { it.destroy() }
        instances.forEach(engine::destroyMaterialInstance)
        textures.forEach(engine::destroyTexture)
    }

    protected fun keep(texture: Texture) = texture.also { textures += it }

    /** The material as it is, and in the orange that marks a piece. */
    protected fun instances(material: Material, setUp: (MaterialInstance) -> Unit): Pair<MaterialInstance, MaterialInstance> {
        fun instance(orange: Float) = material.createInstance().also {
            instances += it
            setUp(it)
            it.setParameter("highlight", 0.767f, 0.095f, 0.0116f, orange) // #E3571C
        }
        return instance(0f) to instance(1f)
    }

    protected fun solidTexture(argb: Int): Texture {
        val pixel = direct(4)
        for (shift in intArrayOf(16, 8, 0, 24)) pixel.put((argb ushr shift).toByte())
        pixel.flip()
        return keep(
            Texture.Builder().width(1).height(1).levels(1).sampler(Texture.Sampler.SAMPLER_2D)
                .format(Texture.InternalFormat.RGBA8).build(engine),
        ).also { it.setImage(engine, 0, Texture.PixelBufferDescriptor(pixel, Texture.Format.RGBA, Texture.Type.UBYTE)) }
    }

    protected companion object {
        const val WHITE = 0xFFFFFFFF.toInt()
        const val FLAT_NORMAL = 0xFF8080FF.toInt()

        fun sampler() = TextureSampler(
            TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT,
        ).apply { anisotropy = 4f }
    }
}

/**
 * A kit's pieces. They are uploaded when first drawn, because most gates never are. [remesh] has to take the fence off the
 * screen while it runs the block, and draw it again after that.
 */
class KitModel(
    engine: Engine,
    private val kit: FenceKit,
    assets: AssetManager,
    opaque: Material,
    masked: Material,
    private val remesh: (() -> Unit) -> Unit,
) : FenceModel(engine) {
    private val primitives = IdentityHashMap<KitMesh, Primitive>()
    private val white = solidTexture(WHITE)

    private val materials = run {
        val flatNormal = solidTexture(FLAT_NORMAL)
        val masks = HashMap<Pair<KitMask, Float>, Texture>()
        kit.materials.map { m ->
            val mask = m.mask?.let { masks.getOrPut(it to m.alphaCutoff) { maskTexture(assets, it, m.alphaCutoff) } }
            instances(if (mask == null) opaque else masked) {
                val sampler = sampler()
                it.setParameter("baseColorMap", mask ?: white, sampler)
                it.setParameter("normalMap", flatNormal, sampler)
                it.setParameter("metallicRoughnessMap", white, sampler)
                it.setParameter("baseColorFactor", m.baseColor[0], m.baseColor[1], m.baseColor[2], 1f)
                // The paint of a metal fence, too: without a reflection map metal is only dark, and white came out grey.
                it.setParameter("metallicFactor", minOf(m.metallic, METAL_LIMIT))
                it.setParameter("roughnessFactor", m.roughness)
                it.setDoubleSided(true) // Boards may be open at the back, and a cut panel is open at its end.
                if (mask != null) it.setMaskThreshold(m.alphaCutoff)
            }
        }
    }

    private fun piece(piece: Piece) = when (piece.part) {
        Part.PANEL -> kit.panel
        Part.POST -> kit.posts.getValue(piece.role)
        Part.GATE -> kit.gates[piece.gateIndex].piece
    }

    override fun primitives(piece: Piece) = piece(piece).parts.map { mesh ->
        primitives.getOrPut(mesh) {
            val (material, marked) = materials[mesh.material]
            val uvs = detail?.uvs(mesh) ?: mesh.uvs
            Primitive(engine, mesh.positions, mesh.normals, uvs, mesh.indices, material, marked, normalMapped = false)
        }
    }

    override fun bounds(piece: Piece) = piece(piece).bounds
    override fun allPrimitives(): Collection<Primitive> = primitives.values

    // ---- tuning ----

    private val painter = DetailPainter(kit, ::showDetail)
    private var tuning = LookTuning()
    private var detail: BoardDetail? = null
    private var detailTexture: Texture? = null
    private var detailBrightness = 1f

    fun tune(tuning: LookTuning) {
        this.tuning = tuning
        val look = BoardDetail.Look(
            edges = if (BoardDetail.hasBoards(kit)) tuning[LookValue.BOARD_EDGES] else 0f,
            edgeWidthMm = tuning[LookValue.BOARD_EDGE_WIDTH],
            grain = if (BoardDetail.hasGrain(kit)) tuning[LookValue.WOOD_GRAIN] else 0f,
        )
        val plain = look.edges == 0f && look.grain == 0f
        painter.paint(look.takeUnless { plain })
        if (plain && detail != null) hideDetail()
        setMaterials()
    }

    private fun setMaterials() = kit.materials.forEachIndexed { i, m ->
        val brightness = tuning[LookValue.COLOR_BRIGHTNESS] * if (BoardDetail.isBoard(m)) detailBrightness else 1f
        for (instance in materials[i].toList()) {
            instance.setParameter("baseColorFactor", m.baseColor[0] * brightness, m.baseColor[1] * brightness, m.baseColor[2] * brightness, 1f)
            instance.setParameter("metallicFactor", minOf(m.metallic, METAL_LIMIT) * tuning[LookValue.METAL])
            instance.setParameter("roughnessFactor", (m.roughness + tuning[LookValue.ROUGHNESS]).coerceIn(0f, 1f))
        }
    }

    private fun showDetail(next: BoardDetail, picture: BoardDetail.Picture) {
        val texture = detailTexture ?: Texture.Builder().width(next.width).height(next.height).levels(BoardDetail.LEVELS)
            .sampler(Texture.Sampler.SAMPLER_2D).format(Texture.InternalFormat.R8)
            .swizzle(Texture.Swizzle.CHANNEL_0, Texture.Swizzle.CHANNEL_0, Texture.Swizzle.CHANNEL_0, Texture.Swizzle.SUBSTITUTE_ONE)
            .usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE).build(engine)
        val pixels = direct(picture.pixels.size).apply { put(picture.pixels).flip() }
        texture.setImage(engine, 0, Texture.PixelBufferDescriptor(pixels, Texture.Format.R, Texture.Type.UBYTE))
        texture.generateMipmaps(engine)
        detailBrightness = picture.brightness
        if (detail == null) {
            detail = next
            detailTexture = texture
            setBoardTexture(texture)
        }
        setMaterials()
    }

    private fun hideDetail() {
        detail = null
        detailBrightness = 1f
        setBoardTexture(white)
        detailTexture?.let(engine::destroyTexture)
        detailTexture = null
    }

    private fun setBoardTexture(texture: Texture) {
        kit.materials.forEachIndexed { i, m ->
            if (BoardDetail.isBoard(m)) materials[i].toList().forEach { it.setParameter("baseColorMap", texture, sampler()) }
        }
        remesh {
            primitives.values.forEach { it.destroy() }
            primitives.clear()
        }
    }

    override fun destroy() {
        painter.close()
        super.destroy()
        detailTexture?.let(engine::destroyTexture)
    }

    private fun maskTexture(assets: AssetManager, mask: KitMask, cutoff: Float): Texture {
        val options = BitmapFactory.Options().apply { inPremultiplied = false }
        val bitmap = checkNotNull(assets.open("$ASSETS/masks/${mask.file}.png").use { BitmapFactory.decodeStream(it, null, options) })
        val size = bitmap.width
        val pixels = IntArray(size * size).also { bitmap.getPixels(it, 0, size, 0, 0, size, size) }
        bitmap.recycle()
        // The kit's v goes up, so the bottom row comes first.
        val alpha = ByteArray(size * size) { (pixels[(size - 1 - it / size) * size + it % size] ushr 24).toByte() }
        val levels = MaskMipmaps.build(alpha, size, cutoff)
        return keep(
            Texture.Builder().width(size).height(size).levels(levels.size).sampler(Texture.Sampler.SAMPLER_2D)
                .format(Texture.InternalFormat.RGBA8).build(engine),
        ).also { texture ->
            levels.forEachIndexed { level, values ->
                val width = size shr level
                // As a bitmap: Filament 1.75.1 rejects the same bytes in a buffer ("buffer overflow") from the second level on.
                val image = Bitmap.createBitmap(width, width, Bitmap.Config.ARGB_8888).apply { isPremultiplied = false }
                image.setPixels(IntArray(values.size) { (values[it].toInt() shl 24) or 0xFFFFFF }, 0, width, 0, 0, width, width)
                TextureHelper.setBitmap(engine, texture, level, image)
            }
        }
    }

    private companion object {
        const val METAL_LIMIT = 0.15f
    }
}
