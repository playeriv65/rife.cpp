package com.playeriv65.rife

import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class RifeTest {
    private val library = FakeLibrary()
    private val rife = Rife(library, File("model"), File("cache"), Rife.Level.QUALITY)

    private fun picture(width: Int = 4, config: Bitmap.Config = Bitmap.Config.ARGB_8888) = Bitmap(width, 2, config, false)

    @Test fun `a sequence gets the wanted times, holds three frames, stays at a cut, and frees its pictures when it is left`() = runBlocking {
        library.still += 3
        val given = List(20) { Rife.Frame(picture(), 1000 + it * 40_000L) }
        val out = rife.frames(given.asFlow(), 50.0).toList()
        assertEquals(List(39) { 1000 + it * 20_000L }, out.map { it.timeUs })
        for (i in given.indices) assertSame(given[i].bitmap, out[2 * i].bitmap)
        assertSame(given[1].bitmap, out[3].bitmap)
        assertEquals((1L..19L).filter { it != 2L }.map { it to it + 1 }, library.ids)
        assertEquals((1L..20L).toList(), library.prepared)
        assertTrue("${library.most}", library.most <= 3)
        val uneven = listOf(0L, 100_000L, 130_000L).map { Rife.Frame(picture(), it) }
        assertEquals(listOf(50_000L, 110_000L), rife.frames(uneven.asFlow(), listOf(50_000L, 110_000L, 140_000L)).toList().map { it.timeUs })
        rife.frames(generateSequence(0L) { it + 40_000 }.map { Rife.Frame(picture(), it) }.asFlow(), 60.0).take(5).collect()
        assertEquals(listOf<Any>(1, 0), listOf(library.opened.size, library.held.size))
        val job = launch(Dispatchers.Default) { runCatching { rife.frames(given.asFlow(), 50.0).collect { rife.close() } } }
        job.join()
        assertEquals(listOf(1L), library.closed)
    }

    @Test fun `every picture has its time`() = everyPictureHasItsTime()

    @Test fun `closing the iterator drops a new bitmap already fetched by hasNext`() {
        val input = listOf(Rife.Frame(picture(), 0), Rife.Frame(picture(), 40_000))
        rife.use {
            val frames = it.frames(input, listOf(20_000L))
            frames.use { assertTrue(it.hasNext()) }
            assertThrows(NoSuchElementException::class.java) { frames.next() }
        }
    }

    @Test fun `a buffer of a decoder is taken for what it says, and RGBA has all codes`() = runBlocking {
        fun frame(format: Int, time: Long, full: Boolean = false) = Rife.Frame(HardwareBuffer(4, 2, format), 4, 2, time, fullRange = full)
        val out = HardwareBuffer(4, 2, 1)
        rife.interpolate(frame(35, 0), frame(35, 40), 0.5f, out)
        rife.interpolate(frame(35, 0, true), frame(35, 40), 0.5f, out)
        rife.interpolate(frame(HardwareBuffer.RGBA_8888, 0), frame(HardwareBuffer.RGBA_8888, 40), 0.5f, out)
        assertEquals(listOf(false to false, true to false, true to true), library.full)
    }

    @Test fun `frames of two films at the same times are different pictures, and a frame that is used again is the same one`() {
        val (one, other) = List(2) { listOf(0L, 40L, 80L).map { Rife.Frame(HardwareBuffer(4, 2, 35), 4, 2, it) } }
        val out = HardwareBuffer(4, 2, 1)
        for (i in 0..1) for (film in listOf(one, other)) rife.interpolateBlocking(film[i], film[i + 1], 0.5f, out)
        val (a, x, b, y) = library.ids
        assertEquals(listOf(a.second, x.second), listOf(b.first, y.first))
        assertEquals(6, listOf(a, x, b, y).flatMap { it.toList() }.distinct().size)
    }

    @Test fun `the buffers of a decoder come back in order, and new frames use one of ours`() = runBlocking {
        val back = Collections.synchronizedList(mutableListOf<Int>())
        val given = (0..4).map { Rife.Frame(HardwareBuffer(1920, 1088, 35), 1920, 1080, it * 40_000L, done = { back += it }) }
        val new = mutableSetOf<HardwareBuffer>()
        rife.frames(given.asFlow(), 50.0).collect { frame ->
            val i = (frame.timeUs / 40_000).toInt()
            assertTrue("$back at $i", i !in back)
            if (frame.timeUs % 40_000 == 0L) assertSame(given[i], frame) else new += frame.buffer!!
        }
        assertEquals((0..4).toList(), back)
        assertTrue(new.single().isClosed)
        assertEquals(Video(1920, 1080, 1920, 1080, 8, false), library.opened.single())
    }

    @Test fun `a picture of the call before keeps its number until it changes, and another size opens another engine`() = runBlocking {
        val (a, b, c) = listOf(picture(), picture(config = Bitmap.Config.RGB_565), picture())
        rife.interpolate(a, b)
        rife.interpolate(b, c)
        c.changed()
        rife.interpolate(b, c)
        assertEquals(listOf(1L to 2L, 2L to 3L, 2L to 4L), library.ids)
        rife.interpolate(picture(6), picture(6))
        assertEquals(listOf(4, 6), library.opened.map { it.width })
        assertEquals(listOf(1L), library.closed)
    }

    @Test fun `cancelling does not wait for the driver, and the next call goes on with the same engine`() = runBlocking {
        library.opening = CountDownLatch(1)
        library.compiled = false
        for (step in 0..1) { // while it opens, and while the kernels are compiled
            val call = async { rife.interpolate(picture(), picture()) }
            delay(50)
            call.cancel()
            withTimeout(1000) { assertThrows(CancellationException::class.java) { runBlocking { call.await() } } }
            library.opening!!.countDown()
        }
        library.compiled = true
        rife.interpolate(picture(), picture())
        assertEquals(1, library.opened.size)
        assertEquals(1, library.ids.size)
    }

    @Test fun `an engine that is closed while it opens is given back`() {
        library.opening = CountDownLatch(1)
        val call = Thread { runCatching { rife.interpolateBlocking(picture(), picture()) } }.apply { start() }
        Thread.sleep(50)
        rife.close()
        library.opening!!.countDown()
        call.join()
        assertEquals(listOf(1L), library.closed)
        assertThrows(IllegalStateException::class.java) { rife.interpolateBlocking(picture(), picture()) }
        rife.close()
        assertEquals(listOf(1L), library.closed)
    }

    @Test fun `warming up is done once for a model, and again when it was broken off`() {
        val folder = Files.createTempDirectory("rife").toFile()
        val model = File(folder, "model").apply { writeText("a") }
        fun warmUp(npuWait: String = "event") = Rife.warmUp(library, model, File(folder, "cache"), Rife.Level.QUALITY, npuWait)
        library.compiled = false
        Thread { runCatching { warmUp() } }.apply { start(); Thread.sleep(100); interrupt(); join() }
        library.compiled = true
        repeat(2) { warmUp() }
        assertEquals(2, library.opened.size)
        model.writeText("another one")
        warmUp()
        repeat(2) { warmUp("semaphore") }
        assertEquals(listOf(1L, 2L, 3L, 4L), library.closed)
        folder.deleteRecursively()
    }

    @Test fun `the model is the one of the catalog`() {
        val catalog = File("../models/models.json").readText()
        for (text in listOf("\"url\": \"${Rife.MODEL_URL}\"", "\"sha256\": \"${Rife.MODEL_SHA256}\"", "\"size\": ${Rife.MODEL_BYTES}")) assertTrue(text, text in catalog)
    }
}
