package com.playeriv65.rife_kit

import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.os.Bundle
import android.util.Rational
import android.view.ViewGroup
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** The window of the panel: the film below, Flutter above it. */
class MainActivity : FlutterActivity() {
  private lateinit var film: FilmView
  private lateinit var channel: MethodChannel
  private lateinit var phone: Phone

  /** Flutter's view is transparent and a layer above the window. */
  override fun getBackgroundMode() = BackgroundMode.transparent

  override fun configureFlutterEngine(engine: FlutterEngine) {
    super.configureFlutterEngine(engine)
    film = FilmView(this)
    channel = MethodChannel(engine.dartExecutor.binaryMessenger, "app_window").apply { setMethodCallHandler(::onWindow) }
    phone = Phone(this, MethodChannel(engine.dartExecutor.binaryMessenger, "phone"))
  }

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    findViewById<ViewGroup>(android.R.id.content).addView(film, 0)
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    phone.handOver(intent)
  }

  override fun onActivityResult(request: Int, result: Int, data: Intent?) {
    if (!phone.onResult(request, result, data)) super.onActivityResult(request, result, data)
  }

  override fun onRequestPermissionsResult(request: Int, permissions: Array<out String>, results: IntArray) {
    super.onRequestPermissionsResult(request, permissions, results)
    phone.onPermissions(request)
  }

  override fun onDestroy() {
    phone.close()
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
        (call.arguments as Double?)?.let(::setSmall)
        result.success(null)
      }
      "setDark" -> {
        WindowCompat.getInsetsController(window, window.decorView).run {
          isAppearanceLightStatusBars = !(call.arguments as Boolean)
          isAppearanceLightNavigationBars = !(call.arguments as Boolean)
        }
        result.success(null)
      }
      "setTitle" -> result.success(null)
      else -> result.notImplemented()
    }
  }

  private fun setFullScreen(on: Boolean) {
    val bars = WindowCompat.getInsetsController(window, window.decorView)
    bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
    if (on) bars.hide(WindowInsetsCompat.Type.systemBars()) else bars.show(WindowInsetsCompat.Type.systemBars())
    // Whichever side is up, also where the user has locked the rotation: a film is wide
    requestedOrientation = if (on) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
  }

  /** Android takes 0.42 to 2.39 as the ratio of a small window. */
  private fun setSmall(ratio: Double) {
    val taken = ratio.coerceIn(0.42, 2.39)
    enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational((taken * 1000).roundToInt(), 1000)).build())
  }

  override fun onPictureInPictureModeChanged(small: Boolean, configuration: Configuration) {
    super.onPictureInPictureModeChanged(small, configuration)
    channel.invokeMethod("small", small)
  }

  /** While a film plays the screen stays on. */
  fun keepScreenOn(on: Boolean) =
    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
}
