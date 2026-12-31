package com.playeriv65.rife.consumer

import android.app.Activity
import android.app.Instrumentation
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Bundle
import com.playeriv65.rife.Rife
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin

private const val WIDTH = 320
private const val HEIGHT = 192

/**
 * `adb shell am instrument -w com.playeriv65.rife.consumer/.Check`: a frame between two through JNI, on the processor and on the GPU where the emulator has
 * one. The last line says `rife: right pictures` and the devices, or what went wrong.
 */
class Check : Instrumentation() {
    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        start()
    }

    override fun onStart() {
        val said = runCatching { "rife: right pictures, ${pictures()}" }.getOrElse { "rife: FAILED, ${it.stackTraceToString()}" }
        finish(Activity.RESULT_OK, Bundle().apply { putString(REPORT_KEY_STREAMRESULT, said + "\n") })
    }

    private fun grey(x: Int, y: Int, moved: Int) = (126 + 100 * sin((x - moved) * 0.05 + y * 0.03)).roundToInt()

    private fun picture(moved: Int): Bitmap {
        val pixels = IntArray(WIDTH * HEIGHT) { i -> grey(i % WIDTH, i / WIDTH, moved).let { Color.rgb(it, it, it) } }
        return Bitmap.createBitmap(pixels, WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
    }

    private fun pictures(): String {
        val folder = File(targetContext.cacheDir, "rife").also { it.mkdirs() }
        val model = File(folder, "rife.gguf")
        targetContext.assets.open("rife.gguf").use { from -> model.outputStream().use(from::copyTo) }
        check(Rife.isSupported) { "not supported" }
        val devices = listOfNotNull(Rife.Device.PROCESSOR, Rife.bestDevice?.takeIf { it == Rife.Device.GPU })
        for (device in devices) {
            Rife.open(model, folder, device = device).use { rife ->
                val out = rife.interpolateBlocking(picture(0), picture(8))
                var difference = 0L
                var n = 0
                for (y in 16 until HEIGHT - 16) for (x in 16 until WIDTH - 16) {
                    difference += abs(Color.green(out.getPixel(x, y)) - grey(x, y, 4))
                    n++
                }
                check(difference < n) { "$device: mean difference ${difference.toDouble() / n}" }
            }
        }
        return devices.joinToString()
    }
}
