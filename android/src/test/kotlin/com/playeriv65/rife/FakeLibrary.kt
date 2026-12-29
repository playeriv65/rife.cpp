package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import java.util.concurrent.CountDownLatch

/** Writes down what it is asked for. */
internal class FakeLibrary : Library {
    val opened = mutableListOf<Video>()
    val closed = mutableListOf<Long>()
    val ids = mutableListOf<Pair<Long, Long>>()
    var opening: CountDownLatch? = null // open() waits for it

    @Volatile var compiled = true

    override fun missing(): String? = null
    override fun open(model: String, cache: String, level: String, video: Video, warmUp: Boolean): Long {
        opening?.await()
        return synchronized(this) { opened += video; opened.size.toLong() }
    }
    override fun close(handle: Long): Unit = synchronized(this) { closed += handle }
    override fun ready(handle: Long) = compiled
    override fun interpolate(handle: Long, first: Bitmap, firstId: Long, second: Bitmap, secondId: Long, t: Float, out: Bitmap) {
        check(handle !in closed && !first.isRecycled && !second.isRecycled)
        check(first.config == Bitmap.Config.ARGB_8888 && second.config == Bitmap.Config.ARGB_8888)
        ids += firstId to secondId
        first.changed()
        second.changed()
    }
    override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer,
    ) { ids += firstId to secondId }
}
