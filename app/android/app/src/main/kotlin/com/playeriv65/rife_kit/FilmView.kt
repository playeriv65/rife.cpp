package com.playeriv65.rife_kit

import android.content.Context
import android.os.Build
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout

/** Where mpv draws the film: a layer of its own of the system, below that of Flutter, which leaves a hole there. */
class FilmView(context: Context) : SurfaceView(context), SurfaceHolder.Callback {
  private val waiting = mutableListOf<() -> Unit>()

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
    visibility = View.VISIBLE
  }

  /** Without a surface mpv decodes nothing for it. */
  fun hide() {
    visibility = View.GONE
  }

  override fun surfaceCreated(holder: SurfaceHolder) {
    // 24, 30 and 60 frames per second all go into 120 or 60 refreshes. The screen need not be faster for a film
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) holder.surface.setFrameRate(60f, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
    setSurface(holder.surface)
    waiting.forEach { it() }
    waiting.clear()
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = setSize(width, height)

  override fun surfaceDestroyed(holder: SurfaceHolder) = setSurface(null)

  companion object {
    init {
      System.loadLibrary("mpv_host")
    }

    @JvmStatic private external fun setContext(context: Context)

    @JvmStatic private external fun setSurface(surface: Surface?)

    @JvmStatic private external fun setSize(width: Int, height: Int)
  }
}
