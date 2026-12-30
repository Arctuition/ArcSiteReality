package com.arcsite.reality.ar

import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLExt
import android.opengl.EGLSurface

/**
 * A small GL context for ARCore to work in, on the main thread; Filament shares its textures.
 *
 * It has nothing to do with the contexts of Flutter and of ArcSite's canvas. The canvas may keep one current on this
 * thread, so ours is current only inside [use] and the other one is put back.
 */
class SharedGl {
    private val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
    val context: EGLContext
    private val surface: EGLSurface

    init {
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { "eglInitialize failed" }
        val configs = arrayOfNulls<EGLConfig>(1)
        val count = IntArray(1)
        val attributes = intArrayOf(
            EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR,
            EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT,
            EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_NONE,
        )
        check(EGL14.eglChooseConfig(display, attributes, 0, configs, 0, 1, count, 0) && count[0] > 0) { "No EGL config" }
        context = EGL14.eglCreateContext(
            display, configs[0], EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0,
        )
        check(context != EGL14.EGL_NO_CONTEXT) { "eglCreateContext failed" }
        surface = EGL14.eglCreatePbufferSurface(
            display, configs[0], intArrayOf(EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE), 0,
        )
    }

    fun <T> use(block: () -> T): T {
        val otherDisplay = EGL14.eglGetCurrentDisplay()
        val otherDraw = EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)
        val otherRead = EGL14.eglGetCurrentSurface(EGL14.EGL_READ)
        val otherContext = EGL14.eglGetCurrentContext()
        check(EGL14.eglMakeCurrent(display, surface, surface, context)) { "eglMakeCurrent failed" }
        try {
            return block()
        } finally {
            if (otherContext == EGL14.EGL_NO_CONTEXT) {
                EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
            } else {
                EGL14.eglMakeCurrent(otherDisplay, otherDraw, otherRead, otherContext)
            }
        }
    }

    fun destroy() {
        EGL14.eglDestroySurface(display, surface)
        EGL14.eglDestroyContext(display, context)
        // Android counts eglInitialize calls, so this ends only ours.
        EGL14.eglTerminate(display)
    }
}
