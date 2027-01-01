package com.playeriv65.rife

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.hardware.HardwareBuffer
import android.os.Build
import android.os.Process
import androidx.annotation.RequiresApi
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.locks.ReentrantLock
import kotlin.math.roundToLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.runInterruptible

// By which an engine knows a frame. Of the whole process: several films may share a [Rife]
private val numbers = AtomicLong()

/**
 * Smooth motion: a film, an animation or a burst gets new frames in between, computed by the network RIFE on the GPU or the processor.
 *
 * ```
 * if (Rife.isSupported) Rife.open(model, cacheDir).use { rife ->
 *     rife.frames(pictures, fps = 60.0).collect { frame -> encoder.add(frame.bitmap, frame.timeUs) }
 * }
 * ```
 *
 * The model is a file of 11 MB that the app downloads: [MODEL_URL]. The first new picture on a GPU takes longer, while the driver compiles
 * the kernels, unless [warmUp] has done that before; they stay in the cache folder. Where no GPU can be used the processor computes: see [Device].
 *
 * All functions may be called from any thread.
 */
public class Rife internal constructor(
    private val library: Library, private val model: File, private val cache: File, private val level: Level?, private val wanted: Device? = null,
    private val npuWait: String = "event",
) : AutoCloseable {
    /** How much is computed for a new picture. */
    public enum class Level(internal val id: String) {
        SMOOTH("smooth"),
        BALANCED("balanced"),

        /** The best picture, for files. */
        QUALITY("quality"),
    }

    /** What computes the new pictures. */
    public enum class Device {
        /** From Android 12 on, where its driver has what the engine needs. */
        GPU,

        /** Every other device: tens of times slower, the same pictures to within rounding. It computes between bitmaps only, not between buffers. */
        PROCESSOR,
    }

    @Volatile private var computes: Device? = null

    /**
     * What computes here: once a picture has been made, what has made it, which is the processor if the GPU got the test picture of the model wrong; before
     * that, what will be tried.
     */
    public val device: Device get() = computes ?: wanted ?: checkNotNull(library.best())

    /**
     * A picture at [timeUs] microseconds: a [bitmap], or the upper left [width] x [height] pixels of a [buffer].
     *
     * A buffer comes from a decoder (4:2:0, 8 or 10 bits) or is `RGBA_8888`, with the usage `USAGE_GPU_SAMPLED_IMAGE`; it needs Android 12. RGBA with
     * more [bits] than 8 lies in the same format, 16 bits for each colour with the low byte first, so that a pixel takes two texels.
     */
    public class Frame private constructor(
        public val bitmap: Bitmap?, public val buffer: HardwareBuffer?, public val width: Int, public val height: Int, public val timeUs: Long, internal val bits: Int,
        internal val done: Runnable?,
        internal val fullRange: Boolean,
        internal val number: Long = numbers.incrementAndGet(),
    ) {
        /** @param done is called when the sequence does not need the frame any more, on any thread: `bitmap::recycle` */
        @JvmOverloads
        public constructor(bitmap: Bitmap, timeUs: Long, done: Runnable? = null) : this(bitmap, null, bitmap.width, bitmap.height, timeUs, 8, done, true)

        /**
         * @param done is called when the sequence does not need the frame any more, on any thread: `image::close` gives it back to the decoder
         * @param fullRange only of 4:2:0: black is 0 and not 16. A buffer says that itself, as a rule; this is for one that does not, when the film does
         *   (`ColorInfo.colorRange` of Media3, `MediaFormat.KEY_COLOR_RANGE`)
         */
        @SuppressLint("NewApi") // whoever has a buffer is on Android 8 or later
        @JvmOverloads
        public constructor(buffer: HardwareBuffer, width: Int, height: Int, timeUs: Long, bits: Int = 8, done: Runnable? = null, fullRange: Boolean = false) :
            this(null, buffer, width, height, timeUs, bits, done, fullRange || buffer.format == HardwareBuffer.RGBA_8888)

        /** The same picture at another time. */
        internal fun at(time: Long) = if (time == timeUs) this else Frame(bitmap, buffer, width, height, time, bits, null, fullRange, number)

        /** Of an engine that takes it and gives new ones of its size. */
        internal val video: Video
            @SuppressLint("NewApi") // there are buffers from Android 8 on, and lint does not see that one is there
            get() {
                val rgba = buffer == null || buffer.format == HardwareBuffer.RGBA_8888
                return Video(width, height, width, height, if (!rgba && buffer!!.format == P010) 10 else bits, rgba)
            }
    }

    /** What belongs on the screen at a time between two frames. */
    public enum class Shown { FIRST, NEW, SECOND }

    /** New frames for a thread that waits for each. */
    public interface Frames : Iterator<Frame>, AutoCloseable {
        /** Frees the memory, also before the last frame. */
        override fun close()
    }

    private class Known(bitmap: Bitmap, val picture: Engine.Picture) {
        private val bitmap = WeakReference(bitmap)
        private val version = bitmap.generationId
        fun shows(other: Bitmap) = bitmap.get() === other && version == other.generationId
    }

    private val turn = ReentrantLock()
    @Volatile private var closed = false
    @Volatile private var engine: Engine? = null
    private var known = emptyList<Known>() // of the last call
    private val taken = CopyOnWriteArraySet<Engine>() // by sequences

    /**
     * The frames of [input] with [fps] frames per second, from the time of its first frame to that of its last one: between 30 and 60 as well as from the
     * uneven times of an animation, or fewer than there were. All frames have one size, any configuration, and may be transparent; their times ascend.
     *
     * At the time of a given frame that one comes out itself, and at a cut to another scene, or where the picture does not change, it stays until the next.
     * It may not change before its `done` is called. Between bitmaps come new bitmaps of the configuration `ARGB_8888`, yours to recycle. Between buffers
     * comes a buffer in RGBA, of 8 bits a colour, or `RGBA_1010102` between those of the format `YCBCR_P010`, which is written again when the collector
     * returns: have it shown, encoded or copied by then.
     *
     * Every frame goes to the GPU once; the next one is read while the one before is computed. Three are held at a time, however long the sequence is, and
     * freed when the coroutine that collects is cancelled. The engine opens with the first sequence and stays for the next one until [close]. Between
     * bitmaps, `.buffer(1)` behind it has the next frame computed while you encode or save one.
     *
     * @throws IllegalArgumentException when collected, if the sizes differ or the times do not ascend
     * @throws IllegalStateException when collected, if the GPU fails, the model file is damaged, or this object is closed
     */
    @JvmSynthetic
    public fun frames(input: Flow<Frame>, fps: Double): Flow<Frame> {
        require(fps > 0 && fps <= 1000) { "$fps frames per second" }
        return interpolated(library, input, ::take, ::giveBack) { first -> generateSequence(0L) { it + 1 }.map { first + (it * 1e6 / fps).roundToLong() }.iterator() }
    }

    /** The frames of [input] at the ascending [timesUs], those between its first and its last frame: for a change of speed, or the times of another film. */
    @JvmSynthetic
    public fun frames(input: Flow<Frame>, timesUs: Iterable<Long>): Flow<Frame> =
        interpolated(library, input, ::take, ::giveBack) { first -> timesUs.asSequence().dropWhile { it < first }.iterator() }

    /** [frames] for Java and for threads of one's own. [input] is read on another thread. */
    public fun frames(input: Iterable<Frame>, fps: Double): Frames = Waiting(frames(input.asFlow(), fps))

    /** [frames] for Java and for threads of one's own. [input] is read on another thread. */
    public fun frames(input: Iterable<Frame>, timesUs: Iterable<Long>): Frames = Waiting(frames(input.asFlow(), timesUs))

    /** The engine of the last call if it fits, so that only the first one waits for it. */
    private fun take(video: Video): Engine {
        turn.lockInterruptibly()
        try {
            check(!closed) { "it is closed" }
            val ready = engine?.takeIf { it.video == video && !it.closed }
            if (ready != null) {
                known.forEach { ready.release(it.picture) }
                known = emptyList()
                engine = null
            }
            return (ready ?: engine(video)).also { taken += it }
        } finally {
            turn.unlock()
        }
    }

    private fun giveBack(used: Engine) {
        turn.lock()
        try {
            taken -= used
            if (engine == null && !closed && !used.closed) engine = used else used.close()
        } finally {
            turn.unlock()
        }
    }

    private fun engine(video: Video) = Engine(library, video, model.path, cache.path, level?.id, wanted, npuWait) { computes = it }

    /**
     * One picture: that at time [t] between [first] (0) and [second] (1), as a new bitmap of the configuration `ARGB_8888`, whether or not they are of one
     * scene. Both have the same size, any configuration, and may be transparent. Neither may change during the call. A bitmap that the call before had too
     * is still on the GPU. Another size opens the engine again. For more than two pictures there is [frames].
     *
     * [outputs]: how many new pictures there will be between the two, if you know: a single one is computed for its own time, several share work.
     *
     * Runs on a thread for blocking work. When the coroutine is cancelled, the call ends within milliseconds, also while the driver compiles, and the two
     * bitmaps are not used any more.
     *
     * @throws IllegalArgumentException if the sizes differ
     * @throws IllegalStateException if the GPU fails, the model file is damaged, or this object is closed
     */
    @JvmSynthetic
    public suspend fun interpolate(first: Bitmap, second: Bitmap, t: Float = 0.5f, outputs: Int = 0): Bitmap =
        runInterruptible(Dispatchers.IO) { interpolateBlocking(first, second, t, outputs) }

    /** [interpolate] for Java, where it has that name, and for threads of one's own. It waits; an interrupt of the thread ends that. */
    @JvmOverloads
    @JvmName("interpolate")
    @Throws(InterruptedException::class)
    public fun interpolateBlocking(first: Bitmap, second: Bitmap, t: Float = 0.5f, outputs: Int = 0): Bitmap {
        require(first.width == second.width && first.height == second.height) { "the two pictures have different sizes" }
        return inTurn(Video(first.width, first.height, first.width, first.height, 8, true)) { engine ->
            val (kept, gone) = known.partition { it.shows(first) || it.shows(second) }
            known = kept
            gone.forEach { engine.release(it.picture) }
            engine.interpolate(engine.picture(first), engine.picture(second), t, outputs)
        }
    }

    private fun Engine.picture(bitmap: Bitmap): Engine.Picture {
        val shown = known.firstOrNull { it.shows(bitmap) }
        if (shown != null) return shown.picture
        val picture = prepare(bitmap) // reading the pixels changes the number of the bitmap's version, so this is first
        known += Known(bitmap, picture)
        return picture
    }

    /**
     * One frame between two frames in buffers, written to [out] when the call returns. No pixels pass through the CPU. The same [Frame] object means the
     * same picture, which stays on the GPU; a new one for the same picture is read again.
     *
     * [out] has the usages `USAGE_GPU_DATA_BUFFER` and `USAGE_GPU_SAMPLED_IMAGE`. Between frames of a decoder it is `RGBA_8888`, or `RGBA_1010102` for
     * more than 8 bits, and may be smaller than they are: they are scaled down first. Between RGBA frames it is as they are. [outputs], threads
     * and errors are as for bitmaps.
     */
    @JvmSynthetic
    @RequiresApi(Build.VERSION_CODES.S)
    public suspend fun interpolate(first: Frame, second: Frame, t: Float, out: HardwareBuffer, outputs: Int = 0): Unit =
        runInterruptible(Dispatchers.IO) { interpolateBlocking(first, second, t, out, outputs) }

    /** The same for Java, where it is called `interpolate`, and for threads of one's own. */
    @JvmOverloads
    @JvmName("interpolate")
    @RequiresApi(Build.VERSION_CODES.S)
    @Throws(InterruptedException::class)
    public fun interpolateBlocking(first: Frame, second: Frame, t: Float, out: HardwareBuffer, outputs: Int = 0) {
        val (a, b) = buffers(first, second)
        val video = first.video
        val made = if (video.rgba) video else video.copy(width = out.width, height = out.height, bits = if (out.format == HardwareBuffer.RGBA_1010102) 10 else 8)
        inTurn(made) { engine ->
            engine.takesBuffers()
            engine.use { library.interpolateBuffers(it, a, first.number, first.fullRange, b, second.number, second.fullRange, t, outputs, out) }
        }
    }

    /** Whether [second] follows from [first] by movement: it is neither another scene nor the same picture again. [frames] asks that itself. */
    @RequiresApi(Build.VERSION_CODES.S)
    @Throws(InterruptedException::class)
    public fun follows(first: Frame, second: Frame): Boolean {
        val (a, b) = buffers(first, second)
        return inTurn(first.video) { engine ->
            engine.takesBuffers()
            engine.use { library.followsBuffers(it, a, first.number, first.fullRange, b, second.number, second.fullRange) }
        }
    }

    private fun buffers(first: Frame, second: Frame): List<HardwareBuffer> {
        require(first.video == second.video) { "the two frames have different sizes or formats" }
        return listOf(first, second).map { requireNotNull(it.buffer) { "a frame has no buffer" } }
    }

    /** Frees the memory. A call in another thread ends with an IllegalStateException. */
    override fun close() {
        closed = true
        engine?.close()
        taken.forEach(Engine::close)
    }

    private fun <T> inTurn(video: Video, work: (Engine) -> T): T {
        turn.lockInterruptibly()
        try {
            check(!closed) { "it is closed" }
            var ready = engine?.takeIf { it.video == video && !it.closed }
            if (ready == null) {
                engine?.close()
                known = emptyList()
                ready = engine(video)
                engine = ready
                if (closed) ready.close()
            }
            ready.await()
            return work(ready)
        } finally {
            turn.unlock()
        }
    }

    public companion object {
        /** The network for [open]: RIFE 4.25 lite enhanced. MIT license. */
        public const val MODEL_URL: String = "https://github.com/playeriv65/rife.cpp/releases/download/models-20261230/rife-4.25-lite-enhanced-20261223.gguf"
        public const val MODEL_SHA256: String = "272865839c49405985e58851e9ffaf49024c0d9509e14db5138dbd6403c9befb"
        public const val MODEL_BYTES: Long = 11197952

        private const val P010 = 54 // HardwareBuffer.YCBCR_P010, from Android 13 on
        private val warming = AtomicBoolean()

        /**
         * Has the driver compile the kernels ahead of the first use, so that nobody waits for it: call it when the model has been downloaded, and at the start
         * of the app if you like. Returns at once and works for some seconds on a thread of low priority. It does nothing where that has been done, until the
         * model, this library or the system changes, or where no GPU computes ([bestDevice]). If the app ends meanwhile, the next call goes on from there.
         *
         * The parameters are those of [open]. Errors are told by the first call that needs the engine.
         */
        @JvmStatic
        @JvmOverloads
        public fun warmUp(model: File, cache: File, level: Level? = null, npuWait: String = "event") {
            if (!warming.compareAndSet(false, true)) return
            Thread({
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND + Process.THREAD_PRIORITY_MORE_FAVORABLE) // with 10 it would get the slow cores only
                try {
                    warmUp(Native, model, cache, level, npuWait)
                } catch (_: Exception) {
                } finally {
                    warming.set(false)
                }
            }, "rife").start()
        }

        internal fun warmUp(library: Library, model: File, cache: File, level: Level?, npuWait: String = "event") {
            if (library.best() != Device.GPU) return // the processor has nothing to compile
            val done = File(cache, "warm-${(level ?: Level.QUALITY).id}.txt")
            val state = "${BuildConfig.VERSION} ${Build.FINGERPRINT} ${model.name} ${model.length()} $npuWait"
            if (done.isFile && done.readText() == state) return
            val handle = library.open(model.path, cache.path, level?.id, Video(1920, 1080, 1920, 1080, 8, true), null, npuWait)
            try {
                while (!library.ready(handle)) Thread.sleep(20)
            } finally {
                library.close(handle)
            }
            cache.mkdirs()
            done.writeText(state)
        }

        /**
         * A new texture (`GL_TEXTURE_2D`) of the current context of OpenGL ES whose memory is [buffer], for players that draw with it: draw into it, wait for
         * the GPU (`glClientWaitSync`), then give the buffer to [interpolate]; what comes out can be drawn when the call has returned.
         * `glDeleteTextures` deletes it.
         *
         * @throws IllegalStateException if the driver refuses
         */
        @JvmStatic
        public fun textureOf(buffer: HardwareBuffer): Int = Native.textureOf(buffer)

        /**
         * For programs with a loop of their own around [interpolate]: what to show at [timeUs] between two frames that are shown at [fromUs] and [toUs].
         * At a millisecond from a frame, to which files round their times, it is that one. [frames] goes by it.
         */
        @JvmStatic
        public fun shownAt(fromUs: Long, toUs: Long, timeUs: Long): Shown = Native.shownAt(fromUs, toUs, timeUs)

        /**
         * Whether new pictures can be made here: on arm64, armeabi-v7a or x86_64, with a GPU that runs the engine or a processor that does (NEON with
         * VFPv4, AVX2). Asks the driver the first time.
         */
        @JvmStatic
        public val isSupported: Boolean get() = Native.missing() == null

        /** What [open] takes when it is not told, null where [isSupported] is false. */
        @JvmStatic
        public val bestDevice: Device? get() = Native.best()

        /**
         * Returns at once; the engine opens with the first pictures.
         *
         * @param model the downloaded file
         * @param cache an own folder for the compiled kernels, such as `File(context.codeCacheDir, "rife")`; it is made if it does not exist
         * @param level null: [Level.QUALITY] on a GPU, [Level.BALANCED] on the processor
         * @param device null: a GPU if one can, and the processor if not, also when its test picture comes out wrong
         * @param npuWait how the GPU waits for a shared NPU result: "event" (default) or "semaphore"
         * @throws IllegalStateException if this device is not supported
         */
        @JvmStatic
        @JvmOverloads
        public fun open(model: File, cache: File, level: Level? = null, device: Device? = null, npuWait: String = "event"): Rife {
            Native.missing()?.let { error(it) }
            require(model.isFile) { "there is no model file $model" }
            return Rife(Native, model, cache, level, device, npuWait)
        }
    }
}
