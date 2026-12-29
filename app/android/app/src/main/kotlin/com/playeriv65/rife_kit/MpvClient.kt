package com.playeriv65.rife_kit

import android.view.Surface

/** native/mpv_client.c: an mpv of its own, beside that of the panel. Every function may be called from any thread but [next], which one thread at a time waits in. */
class MpvClient(options: Map<String, String>) : Mpv {
  private val at = create(options.flatMap { listOf(it.key, it.value) }.toTypedArray())

  override fun command(vararg words: String) = command(at, arrayOf(*words)) >= 0

  override operator fun set(name: String, value: String) {
    set(at, name, value)
  }

  override operator fun get(name: String): String? = get(at, name)

  /** The next event by its name, or null after [seconds] without one. */
  fun next(seconds: Double): String? = next(at, seconds)

  fun wake() = wake(at)

  /** Where it draws; null: nowhere. The old one is free when this returns. */
  fun show(surface: Surface?, width: Int = 0, height: Int = 0) = surface(at, surface, "${width}x$height")

  fun close() = destroy(at)

  companion object {
    init {
      System.loadLibrary("mpv_client")
    }

    /** The clock of the GPU for all of this process, for good; 0 or an errno (native/mpv_client.c). */
    @JvmStatic external fun holdClock(megahertz: Int): Int

    @JvmStatic private external fun create(options: Array<String>): Long

    @JvmStatic private external fun command(at: Long, words: Array<String>): Int

    @JvmStatic private external fun set(at: Long, name: String, value: String): Int

    @JvmStatic private external fun get(at: Long, name: String): String?

    @JvmStatic private external fun next(at: Long, seconds: Double): String?

    @JvmStatic private external fun wake(at: Long)

    @JvmStatic private external fun surface(at: Long, next: Surface?, size: String)

    @JvmStatic private external fun destroy(at: Long)
  }
}
