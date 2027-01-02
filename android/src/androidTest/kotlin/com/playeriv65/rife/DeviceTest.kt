package com.playeriv65.rife

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageFormat
import android.graphics.PixelFormat
import android.hardware.HardwareBuffer
import android.media.Image
import android.media.ImageReader
import android.media.ImageWriter
import android.os.Build
import android.os.Process
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.zip.CRC32
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The package on a device or an emulator: the right picture on the processor and on the GPU, by every way in and out, or a clean "not supported". The log
 * (tag `rife`) has a sum of the bits of every picture: a process with 32 bits and one with 64 make the same, on one GPU and on the processors of ARM.
 */
class DeviceTest {
    private val given = InstrumentationRegistry.getArguments()
    private val width = given.getString("width")?.toInt() ?: 640
    private val height = given.getString("height")?.toInt() ?: 368
    private val process = "${if (Process.is64Bit()) 64 else 32} bits of ${Build.SUPPORTED_ABIS.joinToString()}"

    private fun grey(x: Int, y: Int, moved: Int) = (126 + 100 * sin((x - moved) * 0.05 + y * 0.03)).roundToInt()

    private fun picture(moved: Int): Bitmap {
        val row = IntArray(width)
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
            for (y in 0 until height) {
                for (x in 0 until width) row[x] = grey(x, y, moved).let { v -> Color.rgb(v, v, v) }
                it.setPixels(row, 0, width, 0, y, width, 1)
            }
        }
    }

    private val wrong = mutableListOf<String>()

    private fun check(way: String, out: Bitmap) {
        val pixels = IntArray(width * height).also { out.getPixels(it, 0, width, 0, 0, width, height) }
        var difference = 0L
        var n = 0
        for (y in 16 until height - 16) for (x in 16 until width - 16) for (shift in 0..16 step 8) {
            difference += abs((pixels[y * width + x] shr shift and 255) - grey(x, y, 4))
            n++
        }
        val bits = CRC32().also { sum -> pixels.forEach { p -> for (shift in 0..24 step 8) sum.update(p shr shift) } }.value
        Log.i("rife", "$way, $width x $height, $process: mean difference ${difference.toDouble() / n}, bits %08x".format(bits))
        if (difference >= n) wrong += "$way: mean difference ${difference.toDouble() / n}"
    }

    @Test fun rightPicturesOrNotSupported() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val folder = File(context.cacheDir, "rife").also { it.deleteRecursively(); it.mkdirs() }
        val model = File(folder, "rife.gguf")
        InstrumentationRegistry.getInstrumentation().context.assets.open("rife.gguf").use { from -> model.outputStream().use(from::copyTo) }
        if (!Rife.isSupported) {
            val why = assertThrows(IllegalStateException::class.java) { Rife.open(model, folder) }.message
            Log.i("rife", "not supported, $process: $why")
            return
        }
        Log.i("rife", "Android ${Build.VERSION.SDK_INT}, $process: the ${Rife.bestDevice} computes where nobody chooses")
        fun on(device: Rife.Device) = Rife.open(model, folder, device = device).use { rife ->
            check("bitmaps, $device", rife.interpolateBlocking(picture(0), picture(8)))
            if (device == Rife.Device.GPU && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Buffers().check(rife)
        }
        // Every one that runs the engine, also the one that nobody would choose, such as the Vulkan of an emulator on its processor
        for (device in listOfNotNull(Rife.Device.PROCESSOR, Rife.Device.GPU.takeIf { Build.VERSION.SDK_INT >= Build.VERSION_CODES.S })) {
            try {
                on(device)
            } catch (error: IllegalStateException) {
                if (device == Rife.bestDevice) throw error
                Log.i("rife", "no $device: ${error.message}")
            }
        }
        val checks = folder.listFiles()!!.filter { it.name.startsWith("checks-") }.joinToString { it.readText() } // what the check of each engine has found
        Log.i("rife", checks + File("/proc/self/status").readLines().filter { it.startsWith("VmPeak") || it.startsWith("VmHWM") }) // 32 bits: 2 to 4 GB at most
        assertFalse("a kernel was left out of the library: $checks", "there is no kernel" in checks) // cmake/android.cmake
        assertTrue(wrong.joinToString(), wrong.isEmpty())
    }

    /** In a class of its own: JUnit reads the signatures of this one on Android 7 too, which has no HardwareBuffer. */
    @RequiresApi(Build.VERSION_CODES.S)
    private inner class Buffers {
        /** For a new picture. Null where the system has no such buffers: many phones refuse those that kernels write to (`USAGE_GPU_DATA_BUFFER`). */
        private fun output(use: Long): HardwareBuffer? {
            val usage = use or HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE
            if (HardwareBuffer.isSupported(width, height, HardwareBuffer.RGBA_8888, 1, usage)) return HardwareBuffer.create(width, height, HardwareBuffer.RGBA_8888, 1, usage)
            Log.i("rife", "no buffers with the usage %x here".format(usage))
            return null
        }

        private fun HardwareBuffer.read() = Bitmap.wrapHardwareBuffer(this, ColorSpace.get(ColorSpace.Named.SRGB))!!.copy(Bitmap.Config.ARGB_8888, false)

        /** The two pictures in buffers of the system, as a decoder or a camera gives them. */
        private fun inBuffers(format: Int, use: (List<Rife.Frame>) -> Unit) {
            ImageReader.newInstance(width, height, format, 2, HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_CPU_WRITE_OFTEN).use { reader ->
                ImageWriter.newInstance(reader.surface, 2, format).use { writer ->
                    val images = listOf(0, 8).map { moved ->
                        writer.queueInputImage(writer.dequeueInputImage().also { fill(it, moved) })
                        var image = reader.acquireNextImage()
                        while (image == null) {
                            Thread.sleep(5)
                            image = reader.acquireNextImage()
                        }
                        image
                    }
                    use(images.map { Rife.Frame(it.hardwareBuffer!!, width, height, 0, fullRange = true) })
                    images.forEach(Image::close)
                }
            }
        }

        private fun fill(image: Image, moved: Int) {
            for ((p, plane) in image.planes.withIndex()) {
                val half = if (p == 0) 1 else 2
                for (y in 0 until height / half) for (x in 0 until width / half) for (c in 0 until if (image.format == PixelFormat.RGBA_8888) 4 else 1) {
                    val value = if (c == 3) 255 else if (p > 0) 128 else grey(x, y, moved)
                    plane.buffer.put(y * plane.rowStride + x * plane.pixelStride + c, value.toByte())
                }
            }
        }

        fun check(rife: Rife) {
            // Between RGBA the new picture is copied into its buffer, else a kernel writes it
            for ((name, format, use) in listOf(
                Triple("RGBA in buffers", PixelFormat.RGBA_8888, HardwareBuffer.USAGE_GPU_COLOR_OUTPUT),
                Triple("4:2:0 in buffers", ImageFormat.YUV_420_888, HardwareBuffer.USAGE_GPU_DATA_BUFFER),
            )) inBuffers(format) { (first, second) ->
                output(use)?.use { out ->
                    rife.interpolateBlocking(first, second, 0.5f, out)
                    this@DeviceTest.check(name, out.read())
                }
            }
        }
    }
}
