package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import java.util.concurrent.CountDownLatch

/** Writes down what it is asked for. */
internal class FakeLibrary : Library {
    private fun number(id: Long) = (id - (1L shl 62)) / 2
    val opened = mutableListOf<Video>()
    val closed = mutableListOf<Long>()
    val ids = mutableListOf<Pair<Long, Long>>()
    val prepared = mutableListOf<Long>()
    val held = mutableSetOf<Long>()
    var most = 0 // held at a time
    var cut = 0L // the picture that begins another scene
    var opening: CountDownLatch? = null // open() waits for it

    @Volatile var compiled = true

    override fun missing(): String? = null
    override fun open(model: String, cache: String, level: String, video: Video): Long {
        opening?.await()
        return synchronized(this) { opened += video; opened.size.toLong() }
    }
    override fun close(handle: Long): Unit = synchronized(this) { closed += handle }
    override fun ready(handle: Long) = compiled
    override fun prepare(handle: Long, bitmap: Bitmap, id: Long): Boolean = synchronized(this) {
        check(handle !in closed && !bitmap.isRecycled && bitmap.config == Bitmap.Config.ARGB_8888)
        prepared += number(id)
        held += number(id)
        most = maxOf(most, held.size)
        bitmap.changed()
        true
    }
    override fun release(handle: Long, id: Long): Unit = synchronized(this) { held -= number(id) }
    override fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean) = number(second) != cut
    override fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, out: Bitmap): Unit =
        synchronized(this) {
            check(handle !in closed && number(first) in held && number(second) in held)
            ids += number(first) to number(second)
        }
    override fun followsBuffers(handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long) = true
    override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, second: HardwareBuffer, secondId: Long, t: Float, out: HardwareBuffer,
    ) { ids += firstId to secondId }
}
