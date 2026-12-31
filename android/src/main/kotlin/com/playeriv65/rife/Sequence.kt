package com.playeriv65.rife

import android.annotation.SuppressLint
import android.hardware.HardwareBuffer
import com.playeriv65.rife.Rife.Frame
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ChannelIterator
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.produceIn
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.runInterruptible

/** [follows]: whether it does from the frame before by movement */
private class Held(val frame: Frame, val picture: Engine.Picture, val follows: Boolean)

/**
 * The frames of [input] at other times. [open] gives an engine for a kind of video, which goes to [close] at the end; [times], ascending, begin when the
 * first frame is there. While the GPU computes between two frames the next one is read and prepared, and not more: the GPU holds three.
 */
@SuppressLint("NewApi") // buffers come only from whoever gives frames in buffers, who is on Android 8 or later
internal fun interpolated(library: Library, input: Flow<Frame>, open: (Video) -> Engine, close: (Engine) -> Unit, times: (first: Long) -> Iterator<Long>): Flow<Frame> = flow {
    var engine: Engine? = null
    val taken = ConcurrentLinkedQueue<Frame>()
    val held = ConcurrentLinkedQueue<Engine.Picture>()
    var new: HardwareBuffer? = null
    fun done(frame: Frame) { if (taken.remove(frame)) frame.done?.run() }
    try {
        var last: Engine.Picture? = null
        val prepared = input.map { frame ->
            taken += frame
            runInterruptible(Dispatchers.IO) {
                val ready = engine ?: open(frame.video).also { engine = it }.also(Engine::await)
                require(frame.video == ready.video) { "the frames have different sizes or formats" }
                val picture = if (frame.buffer != null) ready.prepare(frame.buffer, frame.fullRange) else ready.prepare(frame.bitmap!!)
                held += picture
                Held(frame, picture, last?.let { ready.follows(it, picture) } == true).also { last = picture }
            }
        }
        var before: Held? = null
        var wanted: Iterator<Long> = emptyList<Long>().iterator()
        var next: Long? = null
        var made: Long? = null // the time before that
        var after: Long? = null
        var span = 0L // between the last two frames
        fun advance() {
            made = next
            next = after
            after = if (wanted.hasNext()) wanted.next() else null
        }
        prepared.buffer(Channel.RENDEZVOUS).collect { now ->
            val a = before
            if (a == null) {
                wanted = times(now.frame.timeUs)
                advance()
                advance()
            } else {
                require(now.frame.timeUs > a.frame.timeUs) { "the times of the frames do not ascend" }
                val used = engine!!
                suspend fun between(t: Float, time: Long, outputs: Int) = runInterruptible(Dispatchers.IO) {
                    if (a.picture.buffer == null) Frame(used.interpolate(a.picture, now.picture, t, outputs), time)
                    else {
                        val out = new ?: used.video.buffer().also { new = it }
                        used.interpolate(a.picture, now.picture, t, outputs, out)
                        Frame(out, used.video.width, used.video.height, time, used.video.bits)
                    }
                }
                while (true) {
                    val time = next ?: break
                    val t = (time - a.frame.timeUs).toDouble() / (now.frame.timeUs - a.frame.timeUs)
                    fun shown(at: Long) = library.shownAt(a.frame.timeUs, now.frame.timeUs, at)
                    val shown = shown(time)
                    val more = listOfNotNull(made, after).any { shown(it) == Rife.Shown.NEW }
                    if (shown == Rife.Shown.SECOND) break
                    emit(if (shown == Rife.Shown.NEW && now.follows) between(t.toFloat(), time, if (more) 2 else 1) else a.frame.at(time))
                    advance()
                }
                span = now.frame.timeUs - a.frame.timeUs
                used.release(a.picture)
                held -= a.picture
                done(a.frame)
            }
            before = now
        }
        val final = before?.frame
        val end = next
        if (final != null && end != null && library.shownAt(final.timeUs, final.timeUs + span, end) == Rife.Shown.FIRST) emit(final.at(end))
    } finally {
        engine?.let {
            held.forEach(it::release)
            close(it)
        }
        new?.close()
        taken.toList().forEach(::done)
    }
}

/** For a new frame of this kind. */
@SuppressLint("NewApi") // only for frames in buffers
private fun Video.buffer(): HardwareBuffer {
    val usage = HardwareBuffer.USAGE_GPU_DATA_BUFFER or HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE
    return if (rgba) HardwareBuffer.create(if (bits > 8) 2 * width else width, height, HardwareBuffer.RGBA_8888, 1, usage)
    else HardwareBuffer.create(width, height, if (bits > 8) HardwareBuffer.RGBA_1010102 else HardwareBuffer.RGBA_8888, 1, usage)
}

/** [frames] for a thread that waits for each. One in a buffer is given back when the next is asked for; bitmaps are computed one ahead. */
internal class Waiting(frames: Flow<Frame>) : Rife.Frames {
    private val scope = CoroutineScope(Dispatchers.IO)
    private val used = Channel<Unit>(1)
    @Volatile private var each: ChannelIterator<Frame>? = flow { frames.collect { emit(it); if (it.buffer != null) used.receive() } }.buffer(1).produceIn(scope).iterator()
    private var out = false
    override fun hasNext() = runBlocking {
        if (out) used.trySend(Unit)
        out = false
        each?.hasNext() == true
    }
    override fun next(): Frame {
        if (!hasNext()) throw NoSuchElementException()
        val frame = each?.next() ?: throw NoSuchElementException()
        out = frame.buffer != null
        return frame
    }
    override fun close() {
        each = null // hasNext may already have taken a picture from the channel
        scope.cancel()
    }
}
