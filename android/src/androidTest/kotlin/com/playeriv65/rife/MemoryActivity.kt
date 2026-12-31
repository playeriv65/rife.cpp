package com.playeriv65.rife

import android.app.Activity
import android.app.ActivityManager
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Bundle
import android.os.Debug
import android.util.Log
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.math.sin
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking

/** Run with am start, outside instrumentation so Android can cache the stopped process. */
class MemoryActivity : Activity() {
    private val stopped = CountDownLatch(1)

    override fun onStop() {
        super.onStop()
        stopped.countDown()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val device = Rife.Device.valueOf(requireNotNull(intent.getStringExtra("device")))
        val width = intent.getIntExtra("width", 1024)
        require(width == 1024 || width == 3840)
        thread {
            measure(device, width, width * 9 / 16)
            runOnUiThread { finish() }
        }
    }

    private fun measure(device: Rife.Device, width: Int, height: Int) {
        val model = File(filesDir, "rife.gguf")
        assets.open("rife.gguf").use { from -> model.outputStream().use(from::copyTo) }
        val report = File(filesDir, "memory.tsv")
        report.writeText("device\twidth\theight\tround\tstate\timportance\tRssAnonKiB\tVmSwapKiB\tinputBytes\tcallerBytes\tnativeAllocated\n")
        val held = mutableSetOf<Bitmap>()
        fun sample(round: Int, state: String, caller: Int = 0) {
            val status = File("/proc/self/status").readLines()
            fun kib(name: String) = status.first { it.startsWith("$name:") }.substringAfter(':').trim().substringBefore(' ').toLong()
            val importance = ActivityManager.RunningAppProcessInfo().also(ActivityManager::getMyMemoryState).importance
            val bytes = synchronized(held) { held.sumOf { it.allocationByteCount } }
            val line = listOf(device, width, height, round, state, importance, kib("RssAnon"), kib("VmSwap"), bytes, caller, Debug.getNativeHeapAllocatedSize()).joinToString("\t")
            report.appendText("$line\n")
            Log.i("rifeMemory", line)
        }

        // Moving stripes, without a second full-size copy of the pixels.
        val input = flow {
            for (i in 0 until 50) {
                val row = IntArray(width) { x ->
                    val v = (126 + 100 * sin((x - 8 * i) * 0.05)).toInt()
                    Color.rgb(v, v, v)
                }
                val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                for (y in 0 until height) picture.setPixels(row, 0, width, 0, y, width, 1)
                synchronized(held) { check(held.add(picture) && held.size <= 3) }
                emit(Rife.Frame(picture, i * 40_000L) {
                    synchronized(held) { check(held.remove(picture)) }
                    check(!picture.isRecycled)
                    picture.recycle()
                })
            }
        }
        sample(0, "baseline")
        for (round in 1..10) {
            Rife.open(model, File(codeCacheDir, "rife"), device = device).use { rife ->
                var made = 0
                runBlocking {
                    rife.frames(input, 50.0).collect { frame ->
                        val bitmap = frame.bitmap!!
                        check(!bitmap.isRecycled)
                        if (!synchronized(held) { held.contains(bitmap) }) {
                            made++
                            if (made == 25) {
                                sample(round, "foreground", bitmap.allocationByteCount)
                                if (round == 10) {
                                    runOnUiThread { check(moveTaskToBack(true)) }
                                    check(stopped.await(10, TimeUnit.SECONDS))
                                }
                            }
                            if (round == 10 && made == 40) sample(round, "background", bitmap.allocationByteCount)
                            bitmap.recycle()
                        }
                    }
                }
                check(made == 49 && held.isEmpty() && rife.device == device) { "$made new, ${held.size} pending, ${rife.device}" }
                sample(round, "drained")
            }
            sample(round, "closed")
        }
    }
}
