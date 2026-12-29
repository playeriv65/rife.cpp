package com.playeriv65.rife_kit

import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ApplicationInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.webkit.WebChromeClient
import android.webkit.WebIconDatabase
import android.webkit.WebView
import android.widget.FrameLayout
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.math.roundToInt
import org.json.JSONArray

/**
 * The web pages of the browser (lib/src/ui/browser), one for each tab, of which one is seen. As the film they are views of the window itself, seen through a hole in what Flutter draws, so their pictures take no way
 * through Flutter; unlike the film they lie above Flutter's view for the fingers, but where something of ours covers them.
 */
@SuppressLint("ViewConstructor")
class WebPages(private val activity: MainActivity, private val channel: MethodChannel) : FrameLayout(activity) {
  class Site(val folder: String, val hosts: Set<String>, val desktop: Boolean)

  private class Full(val tab: WebTab, val view: View, val callback: WebChromeClient.CustomViewCallback)

  private val scale = resources.displayMetrics.density
  private val sites = PageLink.text(activity.assets, "sites.json")
  val adapted = JSONArray(sites).let { all -> (0 until all.length()).map(all::getJSONObject) }.filter { it.has("folder") }.map { site ->
    val hosts = site.getJSONArray("hosts")
    Site(site.getString("folder"), (0 until hosts.length()).mapTo(HashSet()) { "https://${hosts.getString(it)}" }, site.optBoolean("desktop"))
  }
  private val files = WebFiles(activity)
  private val tabs = HashMap<Int, WebTab>()
  private var shown: WebTab? = null
  private var full: Full? = null
  private var place = LayoutParams(0, 0)
  private var covered = false
  private var wide = true // the film on full screen
  private var settings = "{}"
  private var films: FilmSettings? = null
  private var broken = 0L // when a page went last
  private var megahertz: Int? = null // until it is held
  private var small = false // only the film of the page is seen

  /** Of the page that is seen. */
  val film get() = shown?.film

  init {
    visibility = GONE
    channel.setMethodCallHandler(::onCall)
    ViewCompat.setOnApplyWindowInsetsListener(this) { _, _ -> WindowInsetsCompat.CONSUMED } // Flutter leaves the room for bars and keyboard
  }

  /** When the browser is opened first. */
  private val started by lazy {
    WebView.setWebContentsDebuggingEnabled(activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)
    @Suppress("DEPRECATION") WebIconDatabase.getInstance().open("") // without it no page tells its sign
    Incognito.begin()
  }

  private fun onCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "sites" -> return result.success(sites)
      "asked" -> return result.success(WebShortcuts.addressOf(activity.intent))
      "keepsApart" -> {
        started
        return result.success(Incognito.possible)
      }
      "open" -> {
        val id = call.argument<Int>("tab")!!
        val tab = tabs[id] ?: make(id, call.argument<Boolean>("incognito")!!)
        tab.present(call.argument<Boolean>("desktop")!!)
        tab.open(call.argument<String>("address")!!)
      }
      "show" -> show((call.arguments as Int?)?.let(tabs::get))
      "drop" -> tabs[call.arguments as Int]?.let(::drop)
      "forget" -> Incognito.forget()
      "back" -> shown?.view?.goBack()
      "forward" -> shown?.view?.goForward()
      "reload" -> shown?.view?.reload()
      "leaveFull" -> leaveFull()
      "picture" -> return picture(result)
      "place" -> {
        val (left, top, width, height) = call.arguments<List<Double>>()!!.map { (it * scale).roundToInt() }
        // The page stays as large as it was behind a small window: it is not to change for that
        if (!small) place = LayoutParams(width, height).apply { setMargins(left, top, 0, 0) }
        if (full == null && !small) layoutParams = place
      }
      "cover" -> covered = call.arguments as Boolean
      "frames" -> shown?.setFrames(call.arguments as Boolean)
      "settings" -> {
        settings = call.arguments as String
        tabs.values.forEach { it.change(settings) }
      }
      "clock" -> megahertz = call.arguments as Int
      "films" -> {
        films = call.arguments<Map<String, Any>>()?.let(::filmSettings)
        tabs.values.forEach { it.film?.change(films) }
      }
      "pin" -> WebShortcuts.pin(activity, call.argument<String>("name")!!, call.argument<String>("address")!!, call.argument<ByteArray>("icon"))
      "download" -> return result.success(tabs[call.argument<Int>("tab")]?.let { files.load(it, call.argument<String>("address")!!, call.argument<String>("name")!!, call.argument<String>("type")!!) })
      "downloads" -> return result.success(files.states(call.arguments<List<Number>>()!!.map(Number::toLong)))
      "openDownload" -> return result.success(files.open((call.arguments as Number).toLong()))
      "cancelDownload" -> files.cancel((call.arguments as Number).toLong())
      "close" -> close()
      else -> return result.notImplemented()
    }
    result.success(null)
  }

  /** What a tab has to say. */
  fun tellOf(tab: Int, what: String, values: Map<String, Any?>) = channel.invokeMethod(what, values + ("tab" to tab))

  /** From an icon on the home screen while the app runs. */
  fun handOver(intent: Intent) {
    WebShortcuts.addressOf(intent)?.let { channel.invokeMethod("asked", it) }
  }

  private fun make(id: Int, incognito: Boolean): WebTab {
    started
    if (incognito) Incognito.profile()
    return WebTab(this, id, incognito).also {
      it.change(settings)
      it.film?.change(films)
      it.room.visibility = GONE
      addView(it.room, MATCH_PARENT, MATCH_PARENT)
      tabs[id] = it
    }
  }

  private fun show(tab: WebTab?) {
    if (shown != tab) {
      leaveFull()
      small(false)
      activity.small.pageFilm = null
      shown?.rest()
      shown?.room?.visibility = GONE
      shown = tab
      tab?.room?.visibility = VISIBLE
      tab?.wake()
    }
    visibility = if (tab == null) GONE else VISIBLE
  }

  private fun drop(tab: WebTab) {
    if (shown == tab) show(null)
    tabs.remove(tab.id)
    removeView(tab.room)
    tab.close()
  }

  /** The process of the page is gone, for want of memory or by an error. A page that is seen is opened again, but not over and over. */
  fun gone(tab: WebTab) {
    val url = tab.view.url
    val seen = shown == tab
    val again = seen && System.currentTimeMillis() - broken > AGAIN
    broken = System.currentTimeMillis()
    drop(tab)
    if (!again || url == null) return channel.invokeMethod("gone", tab.id)
    make(tab.id, tab.incognito).run {
      present(tab.desktop!!)
      open(url)
      show(this)
    }
  }

  /** A page opens another one, in a new tab. */
  fun window(from: WebTab, message: Message) {
    channel.invokeMethod("window", from.id, Answer {
      val tab = (it as Int?)?.let { id -> make(id, from.incognito) }
      tab?.present(from.desktop!!)
      (message.obj as WebView.WebViewTransport).webView = tab?.view
      message.sendToTarget()
      tab?.let(::show)
    })
  }

  fun starts(tab: WebTab, answer: (Boolean) -> Unit) {
    val host = tab.view.url?.let { Uri.parse(it).host } ?: return answer(false)
    channel.invokeMethod("starts", mapOf("tab" to tab.id, "host" to host), Answer {
      if (it == true) megahertz?.let(::hold)
      megahertz = null
      answer(it == true)
    })
  }

  /**
   * The clock of the GPU before the first new frames: a page that draws lets it fall so far that WebGPU is late, and our player needs no higher one. The driver takes it only while the GPU is awake, says yes also when it
   * sleeps, and refuses it when it has it: so it is asked until then.
   */
  private fun hold(megahertz: Int, left: Int = 300) {
    if (left > 0 && MpvClient.holdClock(megahertz) == 0) postDelayed({ hold(megahertz, left - 1) }, 100)
  }

  private class Answer(private val take: (Any?) -> Unit) : MethodChannel.Result {
    override fun success(value: Any?) = take(value)

    override fun error(code: String, message: String?, details: Any?) = take(null)

    override fun notImplemented() = take(null)
  }

  /** What the window shows where the page is, and the film below it. Flutter's own surface is not in it. */
  private fun picture(result: MethodChannel.Result) {
    if (shown == null || full != null || width == 0 || height == 0) return result.success(null)
    val at = IntArray(2).also(::getLocationInWindow)
    val small = Bitmap.createBitmap((width / PART).coerceAtLeast(1), (height / PART).coerceAtLeast(1), Bitmap.Config.ARGB_8888)
    val main = Handler(Looper.getMainLooper())
    fun done(taken: Boolean) = result.success(if (taken) ByteArrayOutputStream().also { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }.toByteArray() else null)
    PixelCopy.request(activity.window, Rect(at[0], at[1], at[0] + width, at[1] + height), small, { page ->
      val film = shown?.film?.takeIf { page == PixelCopy.SUCCESS && it.seen && it.width > 0 && it.height > 0 && it.holder.surface.isValid } ?: return@request done(page == PixelCopy.SUCCESS)
      val own = Bitmap.createBitmap((film.width / PART).coerceAtLeast(1), (film.height / PART).coerceAtLeast(1), Bitmap.Config.ARGB_8888)
      PixelCopy.request(film, own, {
        if (it == PixelCopy.SUCCESS) Canvas(small).drawBitmap(own, film.x / PART, film.y / PART, null)
        done(true)
      }, main)
    }, main)
  }

  override fun dispatchTouchEvent(event: MotionEvent): Boolean = !(covered && full == null) && super.dispatchTouchEvent(event)

  /** Whether nothing of the browser is around it. */
  fun isFull(tab: WebTab) = full?.tab == tab || small && shown == tab

  /** What [tab] says of its film: its shape while it plays, else null. */
  fun plays(tab: WebTab, shape: Pair<Int, Int>?) {
    if (tab == shown) activity.small.pageFilm = shape
  }

  fun placed(tab: WebTab) {
    if (tab == shown) activity.placed()
  }

  /** The window has become a small one, or is large again. A film on full screen fills it anyway. */
  fun small(on: Boolean) {
    if (on == small || on && (full != null || film?.seen != true)) return
    small = on
    shown?.small(if (on) place.width to place.height else null)
    layoutParams = if (on) LayoutParams(MATCH_PARENT, MATCH_PARENT) else place
    shown?.tell()
  }

  fun enterFull(tab: WebTab, view: View, callback: WebChromeClient.CustomViewCallback) {
    full = Full(tab, view, callback)
    shows(tab)
    tab.view.alpha = 0f // its page is in the other view now, and it draws black over our film instead
    tab.room.setBackgroundColor(Color.BLACK) // seen between the film and the page around it
    addView(view, MATCH_PARENT, MATCH_PARENT)
    layoutParams = LayoutParams(MATCH_PARENT, MATCH_PARENT)
    activity.keepScreenOn(true)
    turn()
    tab.tell()
  }

  /** Whether the film of a tab is seen through its page may have changed. */
  fun shows(tab: WebTab) {
    full?.takeIf { it.tab == tab }?.view?.setBackgroundColor(if (tab.film?.seen == true) Color.TRANSPARENT else Color.BLACK)
  }

  fun leaveFull() {
    val was = full ?: return
    full = null
    removeView(was.view)
    was.tab.view.alpha = 1f
    was.tab.room.setBackgroundColor(Color.WHITE)
    layoutParams = place
    activity.keepScreenOn(false)
    turn()
    was.callback.onCustomViewHidden()
    was.tab.tell()
  }

  fun wide(on: Boolean) {
    wide = on
    turn()
  }

  private fun turn() {
    activity.setFullScreen(full != null)
    if (full != null && !wide) activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
  }

  fun rest() {
    shown?.rest()
  }

  fun wake() {
    shown?.wake()
  }

  /** All tabs go. */
  fun close() {
    covered = false
    show(null)
    val apart = tabs.values.any { it.incognito }
    tabs.values.toList().forEach(::drop)
    if (apart) Incognito.forget()
  }

  private companion object {
    const val AGAIN = 60_000L // ms
    const val PART = 3 // of the size of the page
  }
}

private fun filmSettings(all: Map<String, Any>): FilmSettings {
  val levels = (all["levels"] as List<*>).map { it as Map<*, *> }.map { it["lines"] as Int to it["level"] as String }
  return FilmSettings(all["model"] as String, all["kernels"] as String, all["certificates"] as String, all["megahertz"] as Int, levels)
}
