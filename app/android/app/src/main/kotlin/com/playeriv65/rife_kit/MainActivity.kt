package com.playeriv65.rife_kit

import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Bundle
import android.util.Rational
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** The window of the panel: the film below, Flutter above it. */
class MainActivity : FlutterActivity() {
  private lateinit var film: FilmView
  private lateinit var channel: MethodChannel
  private lateinit var phone: Phone
  private lateinit var web: WebPages
  private var dark = false // a film is behind the bars
  val small = SmallWindow { setPictureInPictureParams(smallWindow()) }

  /** Flutter's view is transparent and a layer above the window. */
  override fun getBackgroundMode() = BackgroundMode.transparent

  /** Without this a transparent view of Flutter is a part of the window, and the pages of the browser, which come after it, would hide our menus. */
  override fun getRenderMode() = RenderMode.surface

  override fun configureFlutterEngine(engine: FlutterEngine) {
    super.configureFlutterEngine(engine)
    film = FilmView(this)
    channel = MethodChannel(engine.dartExecutor.binaryMessenger, "app_window").apply { setMethodCallHandler(::onWindow) }
    web = WebPages(this, MethodChannel(engine.dartExecutor.binaryMessenger, "web_page"))
    phone = Phone(this, MethodChannel(engine.dartExecutor.binaryMessenger, "phone"))
  }

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    findViewById<ViewGroup>(android.R.id.content).addView(film, 0)
    film.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> placed() }
    findViewById<ViewGroup>(android.R.id.content).addView(web) // above Flutter's view for the fingers, below it for the eyes
  }

  override fun onStart() {
    super.onStart()
    FilmView.rest(false)
    web.wake()
  }

  override fun onStop() {
    FilmView.rest(true) // before the surfaces go, and with them the films
    web.rest()
    super.onStop()
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    phone.handOver(intent)
    web.handOver(intent)
  }

  override fun onActivityResult(request: Int, result: Int, data: Intent?) {
    if (!phone.onResult(request, result, data)) super.onActivityResult(request, result, data)
  }

  override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) {
    super.onRequestPermissionsResult(request, permissions, results)
    phone.onPermissions(request)
  }

  /** "Back" on the last page: as Android does it for apps without pages of their own, the app stays as it is behind the home screen. */
  override fun popSystemNavigator() = moveTaskToBack(true)

  override fun onDestroy() {
    web.close()
    phone.close()
    FilmView.end()
    super.onDestroy()
  }

  /** The method channel of the runners for Windows and Linux; places are in logical pixels. */
  private fun onWindow(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "createPicture" -> film.create { result.success(1) }
      "placePicture" -> {
        val scale = resources.displayMetrics.density
        val (left, top, width, height) = call.arguments<List<Int>>()!!.map { (it * scale).roundToInt() }
        film.place(left, top, width, height)
        result.success(null)
      }
      "hidePicture" -> {
        film.hide()
        result.success(null)
      }
      "setFullScreen" -> {
        setFullScreen(call.arguments as Boolean)
        result.success(null)
      }
      "setSmall" -> {
        if (call.arguments != null) enterPictureInPictureMode(smallWindow())
        result.success(null)
      }
      "setDark" -> {
        dark = call.arguments as Boolean
        setBars()
        result.success(null)
      }
      "setTitle" -> result.success(null)
      else -> result.notImplemented()
    }
  }

  /** Light signs in the system's bars above a film, and where the system is dark. */
  private fun setBars() {
    val night = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    WindowCompat.getInsetsController(window, window.decorView).run {
      isAppearanceLightStatusBars = !(dark || night)
      isAppearanceLightNavigationBars = !(dark || night)
    }
  }

  override fun onConfigurationChanged(configuration: Configuration) {
    super.onConfigurationChanged(configuration)
    setBars()
  }

  fun setFullScreen(on: Boolean) {
    val bars = WindowCompat.getInsetsController(window, window.decorView)
    bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
    if (on) bars.hide(WindowInsetsCompat.Type.systemBars()) else bars.show(WindowInsetsCompat.Type.systemBars())
    // Whichever side is up, also where the user has locked the rotation: a film is wide
    requestedOrientation = if (on) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
  }

  private fun smallWindow(): PictureInPictureParams {
    val place = Rect().takeIf { (if (small.pageFilm != null) web.film else film)?.getGlobalVisibleRect(it) == true } // from where it shrinks
    return PictureInPictureParams.Builder().setAspectRatio(Rational((small.ratio * 1000).roundToInt(), 1000)).setAutoEnterEnabled(small.byItself).setSourceRectHint(place).build()
  }

  /** A film has another place in the window. */
  fun placed() {
    if (small.byItself && !isInPictureInPictureMode) setPictureInPictureParams(smallWindow())
  }

  override fun onPictureInPictureModeChanged(small: Boolean, configuration: Configuration) {
    super.onPictureInPictureModeChanged(small, configuration)
    if (small) phone.shrunk() else phone.enlarged()
    web.small(small)
  }

  fun filmIs(width: Int, height: Int) {
    small.film = width to height
    film.filmIs(width, height)
  }

  /** While a film plays the screen stays on. */
  fun keepScreenOn(on: Boolean) =
    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
}
