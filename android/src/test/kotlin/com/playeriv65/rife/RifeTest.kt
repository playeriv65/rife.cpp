package com.playeriv65.rife

import android.graphics.Bitmap
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class RifeTest {
    private val library = FakeLibrary()
    private val rife = Rife(library, File("model"), File("cache"), Rife.Level.QUALITY)

    private fun picture(width: Int = 4, config: Bitmap.Config = Bitmap.Config.ARGB_8888) = Bitmap(width, 2, config, false)

    @Test fun `a picture of the call before keeps its number until it changes`() = runBlocking {
        val (a, b, c) = listOf(picture(), picture(config = Bitmap.Config.RGB_565), picture())
        rife.interpolate(a, b)
        rife.interpolate(b, c)
        c.changed()
        rife.interpolate(b, c)
        assertEquals(listOf(1L to 2L, 2L to 3L, 2L to 4L), library.ids)
    }

    @Test fun `another size opens another engine`() = runBlocking {
        rife.interpolate(picture(4), picture(4))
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
        fun warmUp() = Rife.warmUp(library, model, File(folder, "cache"), Rife.Level.QUALITY)
        library.compiled = false
        Thread { runCatching { warmUp() } }.apply { start(); Thread.sleep(100); interrupt(); join() }
        library.compiled = true
        repeat(2) { warmUp() }
        assertEquals(2, library.opened.size)
        model.writeText("another one")
        warmUp()
        assertEquals(listOf(1L, 2L, 3L), library.closed)
        folder.deleteRecursively()
    }

    @Test fun `the model is the one of the catalog`() {
        val catalog = File("../models/models.json").readText()
        for (text in listOf("\"url\": \"${Rife.MODEL_URL}\"", "\"sha256\": \"${Rife.MODEL_SHA256}\"", "\"size\": ${Rife.MODEL_BYTES}")) assertTrue(text, text in catalog)
    }
}
