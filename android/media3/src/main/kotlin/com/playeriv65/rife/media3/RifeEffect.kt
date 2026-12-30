package com.playeriv65.rife.media3

import android.content.Context
import android.hardware.HardwareBuffer
import android.opengl.GLES30
import androidx.annotation.RequiresApi
import androidx.media3.common.C
import androidx.media3.common.GlObjectsProvider
import androidx.media3.common.GlTextureInfo
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import com.playeriv65.rife.Rife
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.roundToLong

/**
 * Gives a film [fps] frames per second, with new frames by [rife] in between: one more effect in the list for Media3's Transformer. It goes by the times
 * that it gets, so where a clip is slowed down the slow parts get new frames too. A cut stays a cut.
 *
 * @param rife stays open as long as the effect is in use, and is closed by whoever has opened it
 * @param hdrTransfer the curve in which the network sees an HDR film: that of the film, `C.COLOR_TRANSFER_ST2084` or `C.COLOR_TRANSFER_HLG`
 */
@UnstableApi
@RequiresApi(31)
public class RifeEffect @JvmOverloads constructor(
    private val rife: Rife, private val fps: Float = 60f, private val hdrTransfer: Int = C.COLOR_TRANSFER_ST2084,
) : GlEffect {
    init {
        require(fps > 0) { "$fps frames per second" }
    }

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        RifeShaderProgram(rife, fps, if (useHdr) hdrTransfer else C.COLOR_TRANSFER_SDR)
}

// The network knows a frame by its number, and all effects of the process may share one [Rife]: so none of them comes twice. Apart from the times by which
// others name their frames
private val numbers = AtomicLong(1L shl 61)

private const val PLACES = 3 // new frames that the next effect may hold

/**
 * Between two frames a and b come all the wanted times there; then b is the new a, and the next frame may come. All of it on the thread of OpenGL.
 * Media3 gives its frames in 8 bits as they are coded, or in HDR as light in RGBA16F: that is coded again for the network, in 16 bits.
 */
@UnstableApi
@RequiresApi(31)
private class RifeShaderProgram(private val rife: Rife, private val fps: Float, private val transfer: Int) : GlShaderProgram {
    /** A frame of the film: as it came, and as the network takes it. */
    private inner class Picture(val width: Int, val height: Int, objects: GlObjectsProvider) {
        val whole = objects.createBuffersForTexture(GlUtil.createTexture(width, height, hdr), width, height)
        val coded = Coded(width, height)
        var timeUs = 0L
        lateinit var frame: Rife.Frame

        fun release() {
            whole.release()
            coded.release()
        }
    }

    /** Memory that OpenGL and the network share. */
    private inner class Coded(val width: Int, val height: Int) {
        val buffer = HardwareBuffer.create(
            if (hdr) 2 * width else width, height, HardwareBuffer.RGBA_8888, 1,
            HardwareBuffer.USAGE_GPU_DATA_BUFFER or HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE or HardwareBuffer.USAGE_GPU_COLOR_OUTPUT,
        )
        val texture = Rife.textureOf(buffer)
        val target = GlUtil.createFboForTexture(texture)

        fun release() {
            GlUtil.deleteFbo(target)
            GlUtil.deleteTexture(texture)
            buffer.close()
        }
    }

    private val hdr = transfer != C.COLOR_TRANSFER_SDR
    private val bits = if (hdr) 16 else 8
    private val shader = GlProgram(VERTICES, COLOURS).apply { setBufferAttribute("corner", GlUtil.getNormalizedCoordinateBounds(), 4) }
    private var input: GlShaderProgram.InputListener = object : GlShaderProgram.InputListener {}
    private var output: GlShaderProgram.OutputListener = object : GlShaderProgram.OutputListener {}
    private var failed: (Exception) -> Unit = {}

    private var a: Picture? = null
    private var b: Picture? = null
    private var follows = false
    private var firstUs = 0L
    private var made = 0L // frames since then
    private var spanUs = 0L // between the last two frames of the film
    private var ending = false
    private var early: (() -> Unit)? = null // the first frame of the next stream, while the last one of this stream waits for a place
    private var accepts = false // whether the next frame has been asked for

    private val idle = ArrayDeque<Picture>()
    private val free = ArrayDeque<GlTextureInfo>()
    private val used = mutableListOf<GlTextureInfo>()
    private var between: Coded? = null // written by the network
    private lateinit var objects: GlObjectsProvider

    override fun setInputListener(inputListener: GlShaderProgram.InputListener) {
        input = inputListener
        accept()
    }

    override fun setOutputListener(outputListener: GlShaderProgram.OutputListener) { output = outputListener }

    override fun setErrorListener(executor: Executor, errorListener: GlShaderProgram.ErrorListener) {
        failed = { executor.execute { errorListener.onError(VideoFrameProcessingException.from(it)) } }
    }

    override fun queueInputFrame(glObjectsProvider: GlObjectsProvider, inputTexture: GlTextureInfo, presentationTimeUs: Long): Unit = orFail {
        if (ending) {
            early = { queueInputFrame(glObjectsProvider, inputTexture, presentationTimeUs) }
            return@orFail
        }
        accepts = false
        objects = glObjectsProvider
        val new = take(inputTexture)
        new.timeUs = presentationTimeUs
        input.onInputFrameProcessed(inputTexture)
        val before = a
        if (before == null) {
            a = new
            firstUs = presentationTimeUs
            made = 0
            spanUs = 0
            accept()
        } else {
            b = new
            waitForDrawing()
            follows = before.width == new.width && before.height == new.height && rife.follows(before.frame, new.frame)
            goOn()
        }
    }

    override fun releaseOutputFrame(outputTexture: GlTextureInfo) = orFail {
        if (used.remove(outputTexture)) free += outputTexture
        goOn()
    }

    override fun signalEndOfCurrentInputStream() = orFail {
        ending = true
        goOn()
    }

    /** Gives frames as long as there are places for them. */
    private fun goOn() {
        while (true) {
            val from = a ?: break
            val to = b
            fun time(n: Long) = firstUs + (n * 1e6 / fps).roundToLong()
            val timeUs = time(made)
            val t = if (to == null) 0.0 else (timeUs - from.timeUs).toDouble() / (to.timeUs - from.timeUs)
            if (to == null && (!ending || Rife.shownAt(from.timeUs, from.timeUs + spanUs, timeUs) != Rife.Shown.FIRST)) break
            val shown = if (to == null) Rife.Shown.FIRST else Rife.shownAt(from.timeUs, to.timeUs, timeUs)
            if (shown == Rife.Shown.SECOND) {
                spanUs = to!!.timeUs - from.timeUs
                idle += from
                a = to
                b = null
                if (!ending) accept()
                continue
            }
            val out = place(from.width, from.height) ?: return
            if (shown == Rife.Shown.NEW && follows) {
                val coded = network(from.width, from.height)
                val more = listOf(made - 1, made + 1).any { Rife.shownAt(from.timeUs, to!!.timeUs, time(it)) == Rife.Shown.NEW }
                waitForDrawing()
                rife.interpolateBlocking(from.frame, to!!.frame, t.toFloat(), coded.buffer, if (more) 2 else 1)
                draw(DECODE, coded.texture, out.fboId, out.width, out.height)
            } else {
                draw(COPY, from.whole.texId, out.fboId, out.width, out.height)
            }
            made++
            output.onOutputFrameAvailable(out, timeUs)
        }
        if (ending) {
            a?.let(idle::add)
            a = null
            ending = false
            output.onCurrentOutputStreamEnded()
            val next = early
            early = null
            if (next != null) next() else accept()
        }
    }

    private fun accept() {
        if (!accepts) input.onReadyToAcceptInputFrame()
        accepts = true
    }

    private fun take(texture: GlTextureInfo): Picture {
        val old = idle.removeFirstOrNull()
        val picture = old?.takeIf { it.width == texture.width && it.height == texture.height }
            ?: Picture(texture.width, texture.height, objects).also { old?.release() }
        draw(COPY, texture.texId, picture.whole.fboId, texture.width, texture.height)
        draw(ENCODE, texture.texId, picture.coded.target, picture.coded.buffer.width, texture.height)
        picture.frame = Rife.Frame(picture.coded.buffer, texture.width, texture.height, numbers.incrementAndGet(), bits) // a number instead of its time: times come again after a flush
        return picture
    }

    private fun network(width: Int, height: Int): Coded {
        val old = between
        if (old != null && old.width == width && old.height == height) return old
        old?.release()
        return Coded(width, height).also { between = it }
    }

    private fun place(width: Int, height: Int): GlTextureInfo? {
        if (free.isEmpty() && used.size == PLACES) return null
        val old = free.removeFirstOrNull()
        val out = old?.takeIf { it.width == width && it.height == height }
            ?: objects.createBuffersForTexture(GlUtil.createTexture(width, height, hdr), width, height).also { old?.release() }
        used += out
        return out
    }

    private fun draw(way: Int, texture: Int, target: Int, width: Int, height: Int) {
        GlUtil.focusFramebufferUsingCurrentContext(target, width, height)
        shader.use()
        shader.setSamplerTexIdUniform("frame", texture, 0)
        shader.setIntUniform("way", way)
        shader.setIntUniform("transfer", transfer)
        shader.bindAttributesAndUniforms()
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        GlUtil.checkGlError()
    }

    /** Until the GPU has drawn what the network reads, and has read what it writes again. */
    private fun waitForDrawing() {
        val fence = GLES30.glFenceSync(GLES30.GL_SYNC_GPU_COMMANDS_COMPLETE, 0)
        val state = GLES30.glClientWaitSync(fence, GLES30.GL_SYNC_FLUSH_COMMANDS_BIT, 1_000_000_000)
        GLES30.glDeleteSync(fence)
        check(state == GLES30.GL_ALREADY_SIGNALED || state == GLES30.GL_CONDITION_SATISFIED) { "OpenGL does not finish" }
    }

    override fun flush() {
        idle += listOfNotNull(a, b)
        a = null
        b = null
        ending = false
        early = null
        free += used
        used.clear()
        input.onFlush()
        accepts = false
        accept()
    }

    override fun release() {
        (idle + listOfNotNull(a, b)).forEach { it.release() }
        (free + used).forEach { it.release() }
        between?.release()
        shader.delete()
    }

    private inline fun orFail(work: () -> Unit) {
        try {
            work()
        } catch (error: Exception) {
            failed(error)
        }
    }
}

private const val COPY = 0
private const val ENCODE = 1
private const val DECODE = 2

private const val VERTICES = """#version 300 es
in vec4 corner;
void main() { gl_Position = corner; }
"""

// The rows of a texture go up, those of a picture go down. A code of 16 bits lies in two bytes, the low one first, so a pixel takes two texels: red and
// green, blue and nothing. The curves are those of ITU-R BT.2100; Media3 counts light in units of 1000 cd/m2
private const val COLOURS = """#version 300 es
precision highp float;
precision highp sampler2D;
uniform sampler2D frame;
uniform int way, transfer;
out vec4 colour;

const float M1 = 2610.0 / 16384.0, M2 = 2523.0 / 32.0, C1 = 3424.0 / 4096.0, C2 = 2413.0 / 128.0, C3 = 2392.0 / 128.0;
const float A = 0.17883277, B = 0.28466892, C = 0.55991073;

vec3 coded(vec3 light) {
  light = max(light, 0.0);
  if (transfer == 7) return mix(A * log(max(12.0 * light - B, 1e-6)) + C, sqrt(3.0 * light), lessThanEqual(light, vec3(1.0 / 12.0)));
  vec3 p = pow(light / 10.0, vec3(M1));
  return pow((C1 + C2 * p) / (1.0 + C3 * p), vec3(M2));
}

vec3 light(vec3 code) {
  if (transfer == 7) return mix((exp((code - C) / A) + B) / 12.0, code * code / 3.0, lessThanEqual(code, vec3(0.5)));
  vec3 p = pow(code, vec3(1.0 / M2));
  return 10.0 * pow(max(p - C1, 0.0) / (C2 - C3 * p), vec3(1.0 / M1));
}

void main() {
  ivec2 at = ivec2(gl_FragCoord.xy);
  if (way == 0) { colour = texelFetch(frame, at, 0); return; }
  at.y = textureSize(frame, 0).y - 1 - at.y;
  if (transfer == 3) { colour = vec4(texelFetch(frame, at, 0).rgb, 1.0); return; }
  if (way == 1) {
    vec3 codes = floor(clamp(coded(texelFetch(frame, ivec2(at.x / 2, at.y), 0).rgb), 0.0, 1.0) * 65535.0 + 0.5);
    vec4 two = (at.x & 1) == 0 ? vec4(codes.rr, codes.gg) : vec4(codes.bb, 65535.0, 65535.0);
    vec4 high = floor(two / 256.0);
    colour = vec4(two.x - 256.0 * high.x, high.y, two.z - 256.0 * high.z, high.w) / 255.0;
  } else {
    vec4 rg = texelFetch(frame, ivec2(2 * at.x, at.y), 0), b = texelFetch(frame, ivec2(2 * at.x + 1, at.y), 0);
    colour = vec4(light(vec3(rg.x + 256.0 * rg.y, rg.z + 256.0 * rg.w, b.x + 256.0 * b.y) * 255.0 / 65535.0), 1.0);
  }
}
"""
