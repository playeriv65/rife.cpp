package com.playeriv65.rife_kit

import android.content.Context
import android.os.Build
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout

/** Where mpv draws the film: a layer of its own of the system, below that of Flutter, which leaves a hole there. */
class FilmView(context: Context) : SurfaceView(context), SurfaceHolder.Callback {
  private val waiting = mutableListOf<() -> Unit>()
  private var size = 0 to 0 // of the view
  private var film = 0 to 0

  init {
    setContext(context.applicationContext)
    visibility = View.GONE
    holder.addCallback(this)
  }

  /** Shows it on the whole window and says when mpv can draw. */
  fun create(then: () -> Unit) {
    if (holder.surface.isValid) return then()
    waiting += then
    visibility = View.VISIBLE
  }

  fun place(left: Int, top: Int, width: Int, height: Int) {
    layoutParams = FrameLayout.LayoutParams(width, height).apply { setMargins(left, top, 0, 0) }
    size = width to height
    fit()
    visibility = View.VISIBLE
  }

  fun filmIs(width: Int, height: Int) {
    film = width to height
    fit()
  }

  private fun fit() {
    val (width, height) = filmSurface(size.first, size.second, film.first, film.second)
    if (width > 0 && height > 0) holder.setFixedSize(width, height)
  }

  /** Without a surface mpv decodes nothing for it. */
  fun hide() {
    visibility = View.GONE
  }

  override fun surfaceCreated(holder: SurfaceHolder) {
    // 24, 30 and 60 frames per second all go into 120 or 60 refreshes. The screen need not be faster for a film
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) holder.surface.setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
    setSurface(holder.surface, hdr())
    waiting.forEach { it() }
    waiting.clear()
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = setSize(width, height)

  override fun surfaceDestroyed(holder: SurfaceHolder) = setSurface(null, "no")

  /**
   * What the screen can show, for mpv's android-surface-hdr; other films are mapped to SDR by mpv. Before Android 13 the system does not show PQ from
   * OpenGL right (GlUtil.java of Media3).
   */
  private fun hdr(): String {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return "no"
    @Suppress("DEPRECATION") // its successor, of the display's mode, also names what the user has switched off
    val types = display?.hdrCapabilities?.supportedHdrTypes ?: intArrayOf()
    val kinds = listOfNotNull("pq".takeIf { Display.HdrCapabilities.HDR_TYPE_HDR10 in types }, "hlg".takeIf { Display.HdrCapabilities.HDR_TYPE_HLG in types })
    return kinds.joinToString("+").ifEmpty { "no" }
  }

  companion object {
    init {
      System.loadLibrary("mpv_host")
    }

    /** The player ends, before the Dart that started it does. */
    @JvmStatic external fun end()

    /** While the app [rests], no network outlives its film: another app may want the DSP, which only one can have. */
    @JvmStatic external fun rest(rests: Boolean)

    @JvmStatic private external fun setContext(context: Context)

    @JvmStatic private external fun setSurface(surface: Surface?, hdr: String)

    @JvmStatic private external fun setSize(width: Int, height: Int)
  }
}
