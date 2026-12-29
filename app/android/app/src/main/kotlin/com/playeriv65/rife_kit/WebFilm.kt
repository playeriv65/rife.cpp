package com.playeriv65.rife_kit

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.WindowManager
import android.webkit.CookieManager
import android.widget.FrameLayout
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import kotlin.concurrent.thread
import kotlin.math.roundToInt
import org.json.JSONObject

/**
 * The video of a web page in our own player, with new frames from the engine for Vulkan and the DSP: a view that lies directly below the WebView, which gets a hole there (web/webview/native/film.js says what the two
 * tell each other). The page's own <video> goes on, unseen, with the sound; the player only follows its time (FilmPlayer.kt). Nothing of the video is kept.
 */
@SuppressLint("ViewConstructor")
class WebFilm(context: Context, private val agent: () -> String, private val cookies: () -> CookieManager, private val told: Told) : SurfaceView(context), SurfaceHolder.Callback {
  /** Both in the thread of the interface. */
  interface Told {
    /** For the page, as `film`. */
    fun said(what: JSONObject)

    /** Before the first picture is to be seen through the page, and when there are no more. */
    fun shows(on: Boolean)

    /** The width and height of the video while it plays and is seen, else null. */
    fun plays(shape: Pair<Int, Int>?)
  }

  private val threads = HandlerThread("web film").apply { start() }
  private val works = Handler(threads.looper) // everything of the player
  private val main = Handler(Looper.getMainLooper())
  private var surface: Surface? = null
  private var size = 0 to 0
  private var shape = 0 to 0 // of the video
  private var available = false
  private var open = false // through the page
  private var asked = 0 // videos
  private var runs = false // the page's own
  private var fills = false // the window, wherever the page has it
  private var place: FilmPlace? = null // in the page

  /** Pictures of it are, or were a moment ago, to be seen in the page. */
  val seen get() = open

  private val player = FilmPlayer(
    works = object : Works {
      override val now get() = System.currentTimeMillis().toDouble()

      override fun later(ms: Long, work: () -> Unit) {
        works.postDelayed(work, ms)
      }
    },
    make = ::start,
    pipe = { write ->
      val (from, to) = ParcelFileDescriptor.createPipe()
      thread(name = "web film pieces") { write(ParcelFileDescriptor.AutoCloseOutputStream(to)) }
      "fdclose://${from.detachFd()}"
    },
    screen = context.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds.run { minOf(width(), height()) to maxOf(width(), height()) },
    say = { said -> main.post { heard(said) } },
  )

  init {
    visibility = View.GONE
    holder.addCallback(this)
  }

  /** null: no new frames from here. */
  fun change(settings: FilmSettings?) {
    available = settings != null
    works.post { player.change(settings) }
  }

  /** What the page asks: whether there is a player for it at all, and the rest of film.js. */
  fun asked(ask: String, value: Any?): Any? {
    if (ask == "film") return available
    val said = value as JSONObject
    val n = said.getInt("n")
    when (ask) {
      "film.open" -> {
        val place = placeOf(said)
        ++asked
        shape = shapeOf(said)
        runs = clockOf(said).runs
        tell()
        put(place)
        // The WebView answers only in this thread
        val address = said.optString("address").ifEmpty { null }
        val headers = Film.Headers(
          agent(),
          FilmPlayer.referrer(said.getString("referrer"), said.getString("page"), address.orEmpty()),
          address?.let { FilmPlayer.cookiesFor(it, cookies().getCookie(it)) }.orEmpty(),
        )
        val film = Film(n, address, shape.first, shape.second, clockOf(said), place, headers)
        works.post { player.open(film) }
      }
      "film.clock" -> {
        val next = shapeOf(said)
        if (next != shape && next.first > 0) {
          shape = next
          fit()
        }
        runs = clockOf(said).runs
        tell()
        works.post {
          player.sized(n, next.first, next.second)
          player.clock(n, clockOf(said))
        }
      }
      "film.place" -> {
        val place = placeOf(said)
        if (visibility == View.VISIBLE) put(place)
        // The view moves with the next picture of the window
        postOnAnimation { postOnAnimation { works.post { player.moved(n, place) } } }
      }
      "film.close" -> works.post { player.close(n) }
    }
    return null
  }

  /** A piece of a stream: the length of a head in JSON, the head, the bytes. */
  fun piece(all: ByteArray) {
    works.post {
      val length = ByteBuffer.wrap(all).order(ByteOrder.LITTLE_ENDIAN).int
      val head = JSONObject(String(all, 4, length))
      val bytes = all.copyOfRange(4 + length, all.size)
      val n = head.getInt("n")
      if (head.getBoolean("init")) return@post player.begins(n, bytes)
      player.piece(n, FilmParts.Part(head.getDouble("start"), head.getDouble("end"), head.getBoolean("key"), head.getDouble("offset"), head.getBoolean("webm"), bytes))
    }
  }

  private fun clockOf(said: JSONObject) = said.getJSONObject("clock").run { PageClock(getDouble("time"), getDouble("at"), getDouble("rate"), getBoolean("runs")) }

  private fun shapeOf(said: JSONObject) = said.getJSONArray("size").run { getInt(0) to getInt(1) }

  private fun placeOf(said: JSONObject) = said.getJSONObject("place").run { FilmPlace(getDouble("left"), getDouble("top"), getDouble("width"), getDouble("height"), getString("fit")) }

  private fun heard(said: FilmSaid) {
    if (said.state == "over") {
      show(false)
      // The next video often comes at once
      postDelayed({
        val before = asked
        works.post { if (player.film == null) main.post { if (asked == before) visibility = View.GONE } }
      }, REST)
      return
    }
    if (said.state == "shows") show(true)
    val place = said.place?.run { JSONObject().put("left", left).put("top", top).put("width", width).put("height", height).put("fit", fit) }
    told.said(JSONObject().put("n", said.n).put("state", said.state).put("place", place).put("why", said.why).put("filter", said.filter?.let(::JSONObject)))
    if (Log.isLoggable(TAG, Log.DEBUG)) Log.d(TAG, "$said")
  }

  private fun show(on: Boolean) {
    if (on == open) return
    open = on
    told.shows(on)
    tell()
  }

  private fun tell() = told.plays(shape.takeIf { open && runs })

  /** For a small window, which has the shape of the video. */
  fun fill(on: Boolean) {
    fills = on
    place?.let(::put)
  }

  // The view

  private fun put(place: FilmPlace) {
    this.place = place
    if (fills) {
      layoutParams = FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT)
      visibility = View.VISIBLE
      return
    }
    layoutParams = FrameLayout.LayoutParams(place.width.roundToInt(), place.height.roundToInt()).apply { setMargins(place.left.roundToInt(), place.top.roundToInt(), 0, 0) }
    fit()
    visibility = View.VISIBLE
  }

  override fun onSizeChanged(width: Int, height: Int, oldWidth: Int, oldHeight: Int) {
    super.onSizeChanged(width, height, oldWidth, oldHeight)
    if (fills) post(::fit)
  }

  private fun fit() {
    val (width, height) = if (fills) filmSurface(this.width, this.height, shape.first, shape.second) else filmSurface(layoutParams.width, layoutParams.height, shape.first, shape.second)
    if (width > 0 && height > 0) holder.setFixedSize(width, height)
  }

  override fun surfaceCreated(holder: SurfaceHolder) {
    holder.surface.setFrameRate(FilmPlayer.RATE.toFloat(), Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
    works.post {
      val new = surface !== holder.surface
      surface = holder.surface
      size = width to height
      val client = player.player as MpvClient?
      if (new) client?.show(surface, width, height) else client?.set("android-surface-size", "${width}x$height")
      player.canDraw(true)
    }
  }

  override fun surfaceDestroyed(holder: SurfaceHolder) {
    val gone = CountDownLatch(1)
    val taken = works.post {
      surface = null
      player.canDraw(false)
      (player.player as MpvClient?)?.show(null)
      gone.countDown()
    }
    if (taken) gone.await() // the system takes the surface back when this returns
  }

  private fun start(settings: FilmSettings): Mpv {
    val made = MpvClient(
      mapOf(
        "config" to "no", "idle" to "yes", "terminal" to "no", "osd-level" to "0", "input-default-bindings" to "no",
        // The page has the sound and the words
        "audio" to "no", "sub" to "no", "sub-auto" to "no",
        "gpu-context" to "android", "opengl-es" to "yes",
        // As in lib/src/android/phone_mpv.dart and player/mpv.conf
        "hwdec" to "mediacodec", "vd-queue-enable" to "no", "display-fps-override" to "${FilmPlayer.RATE}",
        "profile" to "fast", "scale" to "lanczos", "cscale" to "bilinear", "dscale" to "hermite", "correct-downscaling" to "yes", "dither" to "fruit",
        "demuxer-max-bytes" to "64MiB", "demuxer-max-back-bytes" to "16MiB", // A stream goes on as soon as there is more of it
        "cache" to "yes", "cache-pause" to "no", "rebase-start-time" to "no",
        "keep-open" to "always", "keep-open-pause" to "no", "hr-seek" to "yes",
        "tls-ca-file" to settings.certificates, "tls-verify" to "yes",
      ),
    )
    surface?.let { made.show(it, size.first, size.second) }
    thread(name = "web film events") {
      while (true) {
        val event = made.next(-1.0) ?: continue
        if (event == "shutdown") break
        if (event.startsWith("log ")) Log.w(TAG, event)
        works.post { if (player.player === made) player.happened(event) }
      }
      made.close()
    }
    return made
  }

  /** Another page. */
  fun leave() {
    works.post { player.leave() }
  }

  /** The page is not seen any more: the memory of player and network goes back. */
  fun rest() {
    works.post { player.rest()?.command("quit") } // ends its thread, which frees it
  }

  /** For ever. */
  fun close() {
    rest()
    threads.quitSafely()
  }

  private companion object {
    const val TAG = "RifeWebFilm"
    const val REST = 2000L // ms
  }
}
