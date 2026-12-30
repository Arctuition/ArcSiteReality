package com.arcsite.reality.ar

import android.content.Context
import android.opengl.EGLContext
import android.view.Surface
import android.view.SurfaceView
import com.arcsite.reality.fence.LookTuning
import com.arcsite.reality.fence.LookValue
import com.arcsite.reality.fence.MeshClipper
import com.arcsite.reality.fence.Part
import com.arcsite.reality.fence.Piece
import com.arcsite.reality.fence.Vec3
import com.google.android.filament.Box
import com.google.android.filament.Camera
import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Filament
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Renderer
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.ToneMapper
import com.google.android.filament.VertexBuffer
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.android.UiHelper
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/** Coloured helper shapes: aim mark, distance line, and plain boxes for a fence that is still being changed. */
class Overlay(val transform: FloatArray, val color: FloatArray, val shape: Shape = Shape.BOX) {
    /** A box of size 1, or the aim mark in its real size. */
    enum class Shape { BOX, AIM }
}

/** Draws the fence, and the camera image behind it when there is one. Main thread only. */
class FenceRenderer(
    private val context: Context,
    private val surfaceView: SurfaceView,
    sharedContext: EGLContext?,
    private val onResize: (Int, Int) -> Unit,
) {
    private val engine: Engine = Engine.Builder().backend(Engine.Backend.OPENGL).apply {
        if (sharedContext != null) sharedContext(sharedContext)
        // Exact colours for a linear tone mapper; the default table dims the brightest ones.
        feature("engine.color_grading.use_1d_lut", true)
    }.build()
    private val renderer = engine.createRenderer()
    private val scene = engine.createScene()
    private val view = engine.createView()
    private val cameraEntity = EntityManager.get().create()
    private val camera: Camera = engine.createCamera(cameraEntity)
    private val transforms = engine.transformManager
    private val materials = ArrayList<Material>()
    private val opaque = material("fence")
    private val masked = material("fence_masked")
    private val overlayMaterial = material("overlay")
    private val shadowInstance = material("shadow").createInstance().apply {
        setParameter("strength", 0.45f)
        // Ground strips overlap at corners; only the first one may darken a pixel.
        setStencilWrite(true)
        setStencilCompareFunction(TextureSampler.CompareFunction.EQUAL)
        setStencilReferenceValue(0)
        setStencilOpDepthStencilPass(MaterialInstance.StencilOperation.INCR_CLAMP)
    }
    // Linear, so that the camera image comes out exactly as it went in.
    private val colorGrading = ColorGrading.Builder().toneMapper(ToneMapper.Linear()).build(engine)
    private val sun = EntityManager.get().create()
    private var skyLight: IndirectLight? = null
    private var reflections: Reflections? = null
    private var tuning = LookTuning()
    private var light = Light(Vec3(0.4f, 1f, 0.3f), floatArrayOf(2.5f, 2.5f, 2.5f), DEFAULT_SKY)

    private val uiHelper = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
    private val displayHelper = DisplayHelper(context)
    private var swapChain: SwapChain? = null

    private val models = HashMap<KitLook, KitModel>()
    private val fenceEntities = ArrayList<Int>()
    private val drawn = HashMap<Piece, Drawn>()
    private var clippedMeshes = HashMap<Pair<Primitive, Float>, GpuMesh?>()
    private val groundMeshes = ArrayList<GpuMesh>()
    private val shapes = mapOf(Overlay.Shape.BOX to checkNotNull(unitBox()), Overlay.Shape.AIM to checkNotNull(aimMark()))
    private val overlayPool = ArrayList<Pair<Int, MaterialInstance>>()

    private var background: Background? = null

    val isReady get() = uiHelper.isReadyToRender && swapChain != null

    init {
        view.scene = scene
        view.camera = camera
        view.colorGrading = colorGrading
        view.dithering = View.Dithering.NONE
        view.antiAliasing = View.AntiAliasing.NONE // Would blur the camera image; MSAA below does the edges.
        view.isStencilBufferEnabled = true
        view.multiSampleAntiAliasingOptions = View.MultiSampleAntiAliasingOptions().apply {
            enabled = true
            sampleCount = 4
        }
        view.setShadowingEnabled(true)
        renderer.clearOptions = Renderer.ClearOptions().apply {
            clear = true
            clearColor = doubleArrayOf(0.35, 0.45, 0.55, 1.0)
        }
        // Exposure 1: light values are then plain multipliers, which is how ARCore reports them.
        camera.setExposure(1f)
        LightManager.Builder(LightManager.Type.DIRECTIONAL).castShadows(true)
            .shadowOptions(LightManager.ShadowOptions().apply { mapSize = 2048 })
            .direction(-0.4f, -1f, -0.3f).color(1f, 1f, 1f).intensity(2.5f)
            .build(engine, sun)
        scene.addEntity(sun)
        applyLight()

        uiHelper.renderCallback = object : UiHelper.RendererCallback {
            override fun onNativeWindowChanged(surface: Surface) {
                swapChain?.let(engine::destroySwapChain)
                swapChain = engine.createSwapChain(surface, uiHelper.swapChainFlags)
                displayHelper.attach(renderer, surfaceView.display)
            }

            override fun onDetachedFromSurface() {
                displayHelper.detach()
                swapChain?.let(engine::destroySwapChain)
                swapChain = null
                // The surface is gone once this returns, so nothing may still be drawing to it.
                engine.flushAndWait()
            }

            override fun onResized(width: Int, height: Int) {
                view.viewport = Viewport(0, 0, width, height)
                onResize(width, height)
            }
        }
        uiHelper.attachTo(surfaceView)
    }

    // ---- camera image ----

    private inner class Background(val textures: Map<Int, Texture>) {
        val instance = material("camera").createInstance()
        val uvs = direct(3 * 8)
        val vertices: VertexBuffer = VertexBuffer.Builder().vertexCount(3).bufferCount(2)
            .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT2, 0, 8)
            .attribute(VertexBuffer.VertexAttribute.UV0, 1, VertexBuffer.AttributeType.FLOAT2, 0, 8)
            .build(engine)
        val indices = com.google.android.filament.IndexBuffer.Builder().indexCount(3)
            .bufferType(com.google.android.filament.IndexBuffer.Builder.IndexType.UINT).build(engine)
        val entity = EntityManager.get().create()

        init {
            vertices.setBufferAt(engine, 0, direct(24).apply { asFloatBuffer().put(FULL_SCREEN_TRIANGLE) })
            indices.setBuffer(engine, direct(12).apply { asIntBuffer().put(intArrayOf(0, 1, 2)) })
            setTexture(textures.keys.first())
            RenderableManager.Builder(1)
                .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, vertices, indices)
                .material(0, instance).culling(false).castShadows(false).receiveShadows(false).priority(0)
                .build(engine, entity)
        }

        fun setTexture(id: Int) = instance.setParameter(
            "cameraTexture", textures.getValue(id),
            TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE),
        )
    }

    /** [ids] are the GL textures ARCore writes to, made in the context this engine shares. */
    fun setCameraTextures(ids: IntArray) {
        background = Background(ids.associateWith {
            Texture.Builder().sampler(Texture.Sampler.SAMPLER_EXTERNAL).format(Texture.InternalFormat.RGB8)
                .importTexture(it.toLong()).build(engine)
        })
    }

    private var backgroundShown = false

    /** [uvs] belongs to [FULL_SCREEN_TRIANGLE], or is null when unchanged. */
    fun showCameraImage(textureId: Int, uvs: FloatArray?) {
        val bg = background ?: return
        bg.setTexture(textureId)
        if (uvs != null) {
            // A fresh buffer: the render thread may still be reading the last one.
            bg.vertices.setBufferAt(engine, 1, direct(24).apply { asFloatBuffer().put(uvs) })
            if (!backgroundShown) scene.addEntity(bg.entity)
            backgroundShown = true
        }
    }

    // ---- light ----

    /** [toLight] points at the light. [sh] is 9 RGB spherical harmonics as ARCore reports them. */
    fun setLight(toLight: Vec3, color: FloatArray, sh: FloatArray) {
        light = Light(toLight, color, sh)
        applyLight()
    }

    private class Light(val toLight: Vec3, val color: FloatArray, val sh: FloatArray)

    private fun applyLight() {
        val (color, sh) = light.color to light.sh
        val toLight = if (tuning.isOn(LookValue.SUN_FOLLOWS_CAMERA)) light.toLight else tuning.sunDirection()
        val lights = engine.lightManager
        val sunInstance = lights.getInstance(sun)
        val peak = color.max().coerceAtLeast(1e-4f)
        lights.setDirection(sunInstance, -toLight.x, -toLight.y, -toLight.z)
        lights.setColor(sunInstance, color[0] / peak, color[1] / peak, color[2] / peak)
        lights.setIntensity(sunInstance, if (tuning.isOn(LookValue.SUN)) peak * tuning[LookValue.SUN_STRENGTH] else 0f)
        val old = skyLight
        // Filament wants the harmonics multiplied by their basis constants beforehand.
        skyLight = IndirectLight.Builder()
            .irradiance(3, FloatArray(27) { sh[it] * SH_BASIS[it / 3] }).intensity(tuning[LookValue.ENVIRONMENT_LIGHT])
            .apply { reflections?.let { reflections(it.texture) } }.build(engine)
        scene.indirectLight = skyLight
        old?.let(engine::destroyIndirectLight)
    }

    /** What a matt surface of this linear [color] looks like now; the overlays have no light of their own. */
    fun lit(color: FloatArray, alpha: Float): FloatArray {
        val sun = if (tuning.isOn(LookValue.SUN)) tuning[LookValue.SUN_STRENGTH] * SUN_ON_UPRIGHT else 0f
        return FloatArray(4) { i ->
            if (i == 3) alpha else color[i] * (light.sh[i] * SH_BASIS[0] * tuning[LookValue.ENVIRONMENT_LIGHT] + light.color[i] * sun)
        }
    }

    // ---- tuning ----

    /** Shows the values of [next], and again after every change of them. */
    fun tune(next: LookTuning) {
        tuning = next
        if (!next.isOn(LookValue.ENVIRONMENT_TEXTURING)) dropReflections()
        applyLight()
        val groundShadow = next.isOn(LookValue.SUN) && next.isOn(LookValue.GROUND_SHADOW)
        shadowInstance.setParameter("strength", if (groundShadow) next[LookValue.GROUND_SHADOW_STRENGTH] else 0f)
        fenceEntities.forEach(::applyFenceShadow)
        view.ambientOcclusionOptions = View.AmbientOcclusionOptions().apply {
            enabled = next.isOn(LookValue.AMBIENT_OCCLUSION)
            intensity = next[LookValue.AMBIENT_OCCLUSION]
            radius = 0.1f // The gaps between boards and rails; more would only grey the whole fence.
            bentNormals = true
        }
        models.values.toList().forEach { it.tune(next) }
    }

    /** The surroundings as ARCore sees them, for [LookValue.ENVIRONMENT_TEXTURING]. [cube] is from [Reflections.pack]. */
    fun setReflections(cube: ByteBuffer, size: Int) {
        val now = reflections ?: Reflections(engine, size)
        now.update(cube)
        if (reflections == null) {
            reflections = now
            applyLight()
        }
    }

    private fun dropReflections() {
        val old = reflections ?: return
        reflections = null
        applyLight() // Lets go of the texture.
        old.destroy()
    }

    // The ground gets its shadow in any case; its strength hides it.
    private fun applyFenceShadow(entity: Int) {
        val manager = engine.renderableManager
        val instance = manager.getInstance(entity)
        if (manager.isShadowCaster(instance)) manager.setReceiveShadows(instance, tuning.isOn(LookValue.FENCE_SHADOW))
    }

    // ---- fence ----

    private var redraw = {}

    /** The primitives of one piece, in the order of the materials they were drawn with. */
    private class Drawn(val entity: Int, val primitives: List<Primitive>)

    /** One of the pieces last given to [setFence], shown in orange; gone when these change. */
    var highlight: Piece? = null
        set(value) {
            if (field === value) return
            field?.let { paint(it, marked = it.tooShort) }
            field = value
            value?.let { paint(it, marked = true) }
        }

    private fun paint(piece: Piece, marked: Boolean) {
        val shown = drawn[piece] ?: return
        val manager = engine.renderableManager
        shown.primitives.forEachIndexed { i, primitive ->
            manager.setMaterialInstanceAt(manager.getInstance(shown.entity), i, if (marked) primitive.marked else primitive.material)
        }
    }

    private fun model(look: KitLook) = models.getOrPut(look) {
        KitModel(engine, look.kit, context.assets, opaque, masked) { change ->
            clearFence()
            change()
            redraw()
        }.also { it.tune(tuning) }
    }

    /** Replaces the whole fence. [ground] lists the post positions of each run, for the shadow. */
    fun setFence(look: KitLook, pieces: List<Piece>, ground: List<List<Vec3>>) {
        redraw = { setFence(look, pieces, ground) }
        val before = clippedMeshes
        clippedMeshes = HashMap()
        clearFence()
        val model = model(look)
        for (piece in pieces) {
            // Panels to the millimetre, so that a fence that moved less than that keeps its meshes.
            val clipX = piece.clipX?.let { if (piece.part == Part.PANEL) (it * 1000).roundToInt() / 1000f else it }
            val meshes = model.primitives(piece).mapNotNull { primitive ->
                val mesh = if (clipX == null) primitive.mesh else clipped(primitive, clipX, before)
                mesh?.let { it to primitive }
            }
            if (meshes.isEmpty()) continue
            val bounds = model.bounds(piece)
            val c = bounds.center
            val h = bounds.size * 0.5f
            val painted = meshes.map { (mesh, primitive) -> mesh to if (piece.tooShort) primitive.marked else primitive.material }
            val entity = renderable(painted, Box(c.x, c.y, c.z, h.x, h.y, h.z), piece.transform, castShadows = true)
            fenceEntities += entity
            drawn[piece] = Drawn(entity, meshes.map { it.second })
        }
        before.values.forEach { it?.destroy() }
        // The kit before this one will not come back.
        models.keys.filter { it !== look }.forEach { models.remove(it)?.destroy() }
        for (run in ground) {
            if (run.size < 2) continue
            val points = shadowGround(run)
            val mesh = groundMesh(points) ?: continue
            groundMeshes += mesh
            fenceEntities += renderable(listOf(mesh to shadowInstance), boxAround(points), Mat4.identity(), castShadows = false)
        }
    }

    /** From [before] when it was cut there already. */
    private fun clipped(primitive: Primitive, clipX: Float, before: HashMap<Pair<Primitive, Float>, GpuMesh?>): GpuMesh? {
        val key = primitive to clipX
        return clippedMeshes.getOrPut(key) {
            if (key in before) return@getOrPut before.remove(key)
            val cut = MeshClipper.clip(primitive.positions, primitive.normals, primitive.uvs, primitive.indices, clipX)
            primitive.upload(cut.positions, cut.normals, cut.uvs, cut.indices)
        }
    }

    private fun renderable(
        meshes: List<Pair<GpuMesh, MaterialInstance>>,
        box: Box,
        transform: FloatArray,
        castShadows: Boolean,
    ): Int {
        val entity = EntityManager.get().create()
        RenderableManager.Builder(meshes.size).apply {
            meshes.forEachIndexed { i, (mesh, material) ->
                geometry(i, RenderableManager.PrimitiveType.TRIANGLES, mesh.vertices, mesh.indices).material(i, material)
            }
        }
            .castShadows(castShadows).receiveShadows(!castShadows || tuning.isOn(LookValue.FENCE_SHADOW))
            .boundingBox(box)
            .build(engine, entity)
        transforms.setTransform(transforms.getInstance(entity), transform)
        if (fenceVisible) scene.addEntity(entity)
        return entity
    }

    var fenceVisible = true
        set(value) {
            if (field == value) return
            field = value
            fenceEntities.forEach { if (value) scene.addEntity(it) else scene.removeEntity(it) }
        }

    /**
     * Triangles of the ground along one run, just below it to avoid flicker with the panel bottoms.
     * It is level across the run and follows its slope. Open ends go on level for a bit, for shadows
     * that fall beyond the last post.
     */
    private fun shadowGround(run: List<Vec3>): List<Vec3> {
        val points = run.map { it - Vec3(0f, 0.005f, 0f) }
        val along = points.zipWithNext { a, b -> Mat4.normalize(Vec3(b.x - a.x, 0f, b.z - a.z)) * SHADOW_REACH }
        fun side(v: Vec3) = Vec3(-v.z, 0f, v.x)
        val out = ArrayList<Vec3>()
        fun strip(a: Vec3, b: Vec3, s: Vec3) { out += listOf(a - s, a + s, b + s, a - s, b + s, b - s) }
        /** Fills the gap that two strips leave on the outside of a corner. */
        fun corner(p: Vec3, before: Vec3, after: Vec3) {
            val outward = if (after.dot(side(before)) > 0) -1f else 1f
            out += listOf(p, p + side(before) * outward, p + side(after) * outward)
        }
        along.forEachIndexed { i, v -> strip(points[i], points[i + 1], side(v)) }
        for (i in 1 until along.size) corner(points[i], along[i - 1], along[i])
        if (run.size > 2 && run.first() == run.last()) {
            corner(points.first(), along.last(), along.first())
        } else {
            strip(points.first() - along.first(), points.first(), side(along.first()))
            strip(points.last(), points.last() + along.last(), side(along.last()))
        }
        return out
    }

    private fun groundMesh(points: List<Vec3>, indices: IntArray = IntArray(points.size) { it }) = GpuMesh.create(
        engine,
        FloatArray(points.size * 3) { i -> points[i / 3].let { if (i % 3 == 0) it.x else if (i % 3 == 1) it.y else it.z } },
        FloatArray(points.size * 3) { if (it % 3 == 1) 1f else 0f },
        FloatArray(points.size * 2) { i -> if (i % 2 == 0) points[i / 2].x else points[i / 2].z },
        indices,
    )

    // Filament refuses a shadow receiver without a box.
    private fun boxAround(points: List<Vec3>): Box {
        val min = Vec3(points.minOf { it.x }, points.minOf { it.y }, points.minOf { it.z })
        val max = Vec3(points.maxOf { it.x }, points.maxOf { it.y }, points.maxOf { it.z })
        val c = (min + max) * 0.5f
        val h = (max - min) * 0.5f
        return Box(c.x, c.y, c.z, h.x, h.y + 0.01f, h.z)
    }

    private fun destroyEntity(entity: Int) {
        scene.removeEntity(entity)
        engine.destroyEntity(entity)
        EntityManager.get().destroy(entity)
    }

    private fun clearFence() {
        fenceEntities.forEach(::destroyEntity)
        fenceEntities.clear()
        drawn.clear() // First, or it would paint what is gone.
        highlight = null
        clippedMeshes.values.forEach { it?.destroy() }
        clippedMeshes.clear()
        groundMeshes.forEach { it.destroy() }
        groundMeshes.clear()
    }

    // ---- overlays ----

    fun setOverlays(overlays: List<Overlay>) {
        while (overlayPool.size < overlays.size) {
            val instance = overlayMaterial.createInstance().apply { setCullingMode(Material.CullingMode.BACK) }
            val box = shapes.getValue(Overlay.Shape.BOX)
            val entity = EntityManager.get().create()
            RenderableManager.Builder(1)
                .geometry(0, RenderableManager.PrimitiveType.TRIANGLES, box.vertices, box.indices)
                .material(0, instance).castShadows(false).receiveShadows(false).priority(6)
                .boundingBox(Box(0f, 0f, 0f, 0.5f, 0.5f, 0.5f)).build(engine, entity)
            overlayPool += entity to instance
        }
        val manager = engine.renderableManager
        overlayPool.forEachIndexed { i, (entity, instance) ->
            val overlay = overlays.getOrNull(i)
            if (overlay == null) {
                scene.removeEntity(entity)
            } else {
                val mesh = shapes.getValue(overlay.shape)
                manager.setGeometryAt(
                    manager.getInstance(entity), 0, RenderableManager.PrimitiveType.TRIANGLES, mesh.vertices, mesh.indices, 0, mesh.indices.indexCount,
                )
                overlay.color.let { instance.setParameter("color", it[0], it[1], it[2], it[3]) }
                transforms.setTransform(transforms.getInstance(entity), overlay.transform)
                scene.addEntity(entity)
            }
        }
    }

    private fun unitBox(): GpuMesh? {
        val positions = FloatArray(24) { i ->
            val corner = i / 3
            if ((corner shr (i % 3)) and 1 == 1) 0.5f else -0.5f
        }
        val normals = FloatArray(24) { if (it % 3 == 1) 1f else 0f }
        val indices = intArrayOf(
            0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4,
            2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5,
        )
        return GpuMesh.create(engine, positions, normals, FloatArray(16) { (it % 3).toFloat() }, indices)
    }

    /** A flat ring with a dot in the middle, as on iOS. */
    private fun aimMark(): GpuMesh? {
        val points = ArrayList<Vec3>()
        val indices = ArrayList<Int>()
        fun ring(inner: Float, outer: Float) {
            val first = points.size
            for (i in 0..AIM_SIDES) {
                val angle = 2 * PI.toFloat() * i / AIM_SIDES
                for (r in listOf(inner, outer)) points += Vec3(sin(angle) * r, 0f, cos(angle) * r)
            }
            for (i in 0 until AIM_SIDES) (first + i * 2).let { indices += listOf(it, it + 1, it + 3, it, it + 3, it + 2) }
        }
        ring(AIM_RADIUS - AIM_LINE, AIM_RADIUS)
        ring(0f, AIM_DOT)
        return groundMesh(points, indices.toIntArray())
    }

    // ---- frame ----

    fun setCamera(model: FloatArray, projection: FloatArray, near: Double, far: Double) {
        camera.setModelMatrix(model)
        camera.setCustomProjection(DoubleArray(16) { projection[it].toDouble() }, near, far)
    }

    fun setPerspective(model: FloatArray, fovDegrees: Double, aspect: Double, near: Double, far: Double) {
        camera.setModelMatrix(model)
        camera.setProjection(fovDegrees, aspect, near, far, Camera.Fov.VERTICAL)
    }

    /** False when the frame was skipped. */
    fun draw(frameTimeNanos: Long): Boolean {
        val target = swapChain ?: return false
        if (!renderer.beginFrame(target, frameTimeNanos)) return false
        renderer.render(view)
        renderer.endFrame()
        return true
    }

    fun destroy() {
        uiHelper.detach()
        clearFence()
        overlayPool.forEach { (entity, instance) ->
            destroyEntity(entity)
            engine.destroyMaterialInstance(instance)
        }
        shapes.values.forEach { it.destroy() }
        models.values.forEach { it.destroy() }
        background?.let { bg ->
            destroyEntity(bg.entity)
            engine.destroyMaterialInstance(bg.instance)
            engine.destroyVertexBuffer(bg.vertices)
            engine.destroyIndexBuffer(bg.indices)
            bg.textures.values.forEach(engine::destroyTexture)
        }
        engine.destroyMaterialInstance(shadowInstance)
        materials.forEach(engine::destroyMaterial)
        destroyEntity(sun)
        scene.indirectLight = null
        skyLight?.let(engine::destroyIndirectLight)
        reflections?.destroy()
        engine.destroyView(view)
        engine.destroyScene(scene)
        engine.destroyColorGrading(colorGrading)
        engine.destroyRenderer(renderer)
        engine.destroyCameraComponent(cameraEntity)
        EntityManager.get().destroy(cameraEntity)
        engine.destroy()
    }

    private fun material(name: String): Material {
        val bytes = context.assets.open("$ASSETS/materials/$name.filamat").use { it.readBytes() }
        val payload = direct(bytes.size).apply { put(bytes); flip() }
        return Material.Builder().payload(payload, bytes.size).build(engine).also { materials += it }
    }

    companion object {
        init {
            Filament.init()
        }

        /** Metres; a 6 ft fence throws a longer shadow only when the sun is below about 25 degrees. */
        private const val SHADOW_REACH = 4f

        /** Metres, as on iOS. */
        private const val AIM_RADIUS = 0.0675f
        private const val AIM_LINE = 0.0084f
        private const val AIM_DOT = 0.0055f
        private const val AIM_SIDES = 48

        /** Of the sun's light: what an upright wall gets of it on average, over pi. */
        private const val SUN_ON_UPRIGHT = 0.16f

        /** Clip space positions; one triangle that covers the screen. */
        val FULL_SCREEN_TRIANGLE = floatArrayOf(-1f, -1f, 3f, -1f, -1f, 3f)

        private val SH_BASIS = floatArrayOf(
            0.282095f, -0.325735f, 0.325735f, -0.325735f, 0.273137f, -0.273137f, 0.078848f, -0.273137f, 0.136569f,
        )

        /** Even light from above, used until ARCore has an estimate. */
        val DEFAULT_SKY = FloatArray(27).also { for (i in 0..2) it[i] = 2.2f }
    }
}
