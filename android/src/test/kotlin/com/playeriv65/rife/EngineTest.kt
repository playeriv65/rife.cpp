package com.playeriv65.rife

import android.graphics.Bitmap
import java.io.File
import java.nio.file.Files
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** The library for real, built for this computer (cmake/android.cmake): the kernels of the phones that the environment names, see `emulated` in vulkan.cpp. */
class EngineTest {
    private fun picture(moved: Int, hole: Boolean, width: Int = 320, height: Int = 192) = Bitmap(width, height, Bitmap.Config.ARGB_8888, hole).also {
        for (y in 0 until height) for (x in 0 until width) {
            val alpha = if (hole && x - moved in 100..199 && y in 60..129) 0 else 255
            for (c in 0..2) it.set(x, y, c, ((126 + 100 * sin((x - moved) * 0.05 + y * 0.03 * (c + 1))) * alpha / 255).toInt())
            it.set(x, y, 3, alpha)
        }
    }

    private fun noise() = picture(0, false).also {
        val random = Random(1)
        for (y in 0 until it.height) for (x in 0 until it.width) for (c in 0..2) it.set(x, y, c, 255 * ((x / 16 * 7 + y / 16 * 5 + random.nextInt(2)) % 2))
    }

    @Test fun `every picture has its time by the rule of the library`() {
        assumeTrue(System.getProperty("rife.model").orEmpty().isNotEmpty())
        everyPictureHasItsTime(Native::shownAt)
    }

    @Test fun `the processor makes the pictures, and takes over from a GPU that computes on it`() {
        val model = System.getProperty("rife.model").orEmpty()
        assumeTrue(model.isNotEmpty())
        val cache = Files.createTempDirectory("rife").toFile()
        try {
            assertEquals(Rife.Device.PROCESSOR, Rife.bestDevice) // the only Vulkan here is Mesa's, on the processor itself
            Rife.open(File(model), cache).use { rife ->
                for (hole in listOf(false, true)) movedByFour(rife.interpolateBlocking(picture(0, hole), picture(8, hole)), hole)
                assertEquals(Rife.Device.PROCESSOR, rife.device)
            }
        } finally {
            cache.deleteRecursively()
        }
    }

    private fun movedByFour(out: Bitmap, hole: Boolean) {
        val wanted = picture(4, hole)
        var difference = 0.0
        for (y in 16 until 176) for (x in 16 until 304) for (c in 0..3) difference += abs(out.at(x, y, c) - wanted.at(x, y, c))
        difference /= 160 * 288 * 4
        println("hole $hole: mean difference $difference")
        assertTrue("$difference", difference < if (hole) 2.5 else 1.0)
        assertEquals(255, out.at(20, 20, 3))
        assertEquals(if (hole) 0 else 255, out.at(150, 90, 3))
        assertTrue((0..2).all { c -> out.at(150, 90, c) <= out.at(150, 90, 3) })
    }

    @Test fun `pictures move, opaque and transparent, and the kernels compute rightly`() {
        val model = System.getProperty("rife.model").orEmpty()
        assumeTrue(model.isNotEmpty())
        val cache = Files.createTempDirectory("rife").toFile()
        try {
            assertTrue(Rife.isSupported)
            Rife.open(File(model), cache, device = Rife.Device.GPU).use { rife ->
                for (hole in listOf(false, true)) movedByFour(rife.interpolateBlocking(picture(0, hole), picture(8, hole)), hole)
                val frames = listOf(0, 8, 8, 16).mapIndexed { i, moved -> Rife.Frame(picture(moved, true), i * 40_000L) } + Rife.Frame(noise(), 160_000)
                val out = rife.frames(frames, 50.0).asSequence().toList()
                assertEquals(9, out.size)
                assertEquals(listOf(false, true, true), listOf(1, 3, 7).map { out[it].bitmap === frames[it / 2].bitmap }) // moves, the same again, a cut
                rife.interpolateBlocking(picture(0, false, 800, 448), picture(8, false, 800, 448)) // layers of other shapes
                assertThrows(IllegalArgumentException::class.java) { rife.interpolateBlocking(picture(0, false), picture(8, false), 2f) }
            }
            val checks = cache.listFiles()!!.single { it.name.startsWith("checks-") }.readText()
            println(checks)
            assertTrue(checks, "\tright\t" in checks && listOf("wrong", "failed").none { "\t$it\t" in checks })
            assertThrows(IllegalStateException::class.java) { Rife.open(File("build.gradle.kts"), cache, device = Rife.Device.GPU).use { it.interpolateBlocking(picture(0, false), picture(8, false)) } }
        } finally {
            cache.deleteRecursively()
        }
    }
}
