package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import java.io.File
import java.util.concurrent.CountDownLatch
import kotlin.math.roundToLong
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals

/** Writes down what it is asked for. [shown] stands in for the rule of the library, which only EngineTest has. */
internal class FakeLibrary(private val shown: (Long, Long, Long) -> Rife.Shown = ::shownAt) : Library {
    private fun number(id: Long) = (id - (1L shl 62)) / 2
    val opened = mutableListOf<Video>()
    val closed = mutableListOf<Long>()
    val ids = mutableListOf<Pair<Long, Long>>()
    val beside = mutableListOf<Int>() // how many outputs the caller has named
    val full = mutableListOf<Pair<Boolean, Boolean>>() // range of the buffers
    val prepared = mutableListOf<Long>()
    val held = mutableSetOf<Long>()
    var most = 0 // held at a time
    val still = mutableSetOf<Long>() // pictures that do not follow from the one before: another scene, or the same again
    var opening: CountDownLatch? = null // open() waits for it

    @Volatile var compiled = true

    var computes = Rife.Device.GPU
    override fun best() = computes
    override fun missing(): String? = null
    override fun device(handle: Long) = computes
    override fun open(model: String, cache: String, level: String?, video: Video, device: Rife.Device?, npuWait: String): Long {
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
    override fun follows(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean) = number(second) !in still
    override fun interpolate(handle: Long, first: Long, firstOpaque: Boolean, second: Long, secondOpaque: Boolean, t: Float, outputs: Int, out: Bitmap): Unit =
        synchronized(this) {
            check(handle !in closed && number(first) in held && number(second) in held)
            ids += number(first) to number(second)
            beside += outputs
        }
    override fun followsBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean,
    ) = true
    override fun interpolateBuffers(
        handle: Long, first: HardwareBuffer, firstId: Long, firstFull: Boolean, second: HardwareBuffer, secondId: Long, secondFull: Boolean, t: Float,
        outputs: Int, out: HardwareBuffer,
    ) {
        ids += firstId to secondId
        full += firstFull to secondFull
    }
    override fun shownAt(from: Long, to: Long, time: Long) = shown(from, to, time)
}

private fun shownAt(from: Long, to: Long, time: Long): Rife.Shown {
    val near = minOf(1000.0, (to - from) / 8.0)
    return if (time - from <= near) Rife.Shown.FIRST else if (to - time <= near) Rife.Shown.SECOND else Rife.Shown.NEW
}

/** The films of tests/times.tsv, which every package makes alike. */
internal fun everyPictureHasItsTime(shown: ((Long, Long, Long) -> Rife.Shown)? = null) = runBlocking {
    for (line in File("../tests/times.tsv").readLines().filter { !it.startsWith("#") }) {
        val (name, _, fps, times, marks) = line.split("\t")
        val out = line.substringAfterLast("\t").split(" ").map { it.substringBefore("=").toLong() to it.substringAfter("=") }
        val library = if (shown == null) FakeLibrary() else FakeLibrary(shown)
        marks.forEachIndexed { i, mark -> if (mark != 'm') library.still += i + 2L }
        val film = times.split(" ").map { Rife.Frame(Bitmap(4, 2, Bitmap.Config.ARGB_8888, false), (it.toDouble() * 1000).roundToLong()) }
        val made = Rife(library, File("model"), File("cache"), Rife.Level.QUALITY).use { it.frames(film.asFlow(), fps.toDouble()).toList() }
        val seen = made.map { frame -> frame.timeUs - film[0].timeUs to film.indexOfFirst { it.bitmap === frame.bitmap } }
        val new = out.map { it.second }.filter { it.endsWith("+") }
        assertEquals(name, new.map { one -> minOf(2, new.count { it == one }) }, library.beside)
        assertEquals(name, out.map { (time, what) -> time to if (what.endsWith("+")) -1 else what.toInt() }, seen)
    }
}
