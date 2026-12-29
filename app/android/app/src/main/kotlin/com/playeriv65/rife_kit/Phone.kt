package com.playeriv65.rife_kit

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Process
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Base64
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import kotlin.concurrent.thread
import kotlin.math.roundToInt

/** What Dart asks of the phone: where things are, files, loudness and brightness. */
class Phone(private val activity: MainActivity, private val channel: MethodChannel) {
  private val sound = activity.getSystemService(AudioManager::class.java)
  private var asked: MethodChannel.Result? = null

  init {
    channel.setMethodCallHandler(::onCall)
    WorkService.cancelled = { channel.invokeMethod("cancelled", null) }
  }

  private fun onCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "folders" -> thread {
        val program = unpack()
        val folders = mapOf(
          "libraries" to activity.applicationInfo.nativeLibraryDir,
          "program" to program.path,
          "files" to activity.filesDir.path,
          "cache" to activity.cacheDir.path,
          "pictures" to Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES).path,
          "model" to "${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}",
        )
        activity.runOnUiThread { result.success(folders) }
      }
      "certificates" -> thread {
        val file = certificates()
        activity.runOnUiThread { result.success(file.path) }
      }
      "handed" -> result.success(handedOver(activity.intent))
      "pick" -> pick(call.argument<List<String>>("types")!!, call.argument<Boolean>("multiple")!!, result)
      "name" -> result.success(nameOf(Uri.parse(call.arguments as String)))
      "readable" -> result.success(call.arguments<List<String>>()!!.filter { mayRead(Uri.parse(it)) })
      "file" -> withPermission { result.success(fileOf(Uri.parse(call.arguments as String))) }
      // Tells the gallery and other apps about it, and returns its address for them
      "publish" -> MediaScannerConnection.scanFile(activity, arrayOf(call.arguments as String), null) { _, uri ->
        activity.runOnUiThread { result.success(uri?.toString()) }
      }
      "open" -> {
        activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as String)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        result.success(null)
      }
      "work" -> {
        WorkService.show(activity.applicationContext, call.argument<String>("title")!!, call.argument<String>("cancel")!!, call.argument<Double>("fraction")!!)
        result.success(null)
      }
      "rest" -> {
        WorkService.hide(activity.applicationContext)
        result.success(null)
      }
      "screen" -> {
        val size = activity.windowManager.maximumWindowMetrics.bounds
        result.success(listOf(maxOf(size.width(), size.height()), minOf(size.width(), size.height())))
      }
      "playing" -> {
        setPlaying(call.arguments as Boolean)
        result.success(null)
      }
      "smallAtHome" -> {
        activity.small.allowed = call.arguments as Boolean
        result.success(null)
      }
      "film" -> {
        val (width, height) = call.arguments<List<Int>>()!!
        activity.filmIs(width, height)
        result.success(null)
      }
      "volume" -> result.success(sound.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / sound.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
      "setVolume" -> {
        val steps = sound.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        sound.setStreamVolume(AudioManager.STREAM_MUSIC, ((call.arguments as Double) * steps).roundToInt(), 0)
        result.success(null)
      }
      // Of this window; the phone keeps its own for everything else
      "brightness" -> result.success(activity.window.attributes.screenBrightness.takeIf { it >= 0 }?.toDouble())
      "setBrightness" -> {
        val value = (call.arguments as Double?)?.toFloat() ?: WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        activity.window.attributes = activity.window.attributes.apply { screenBrightness = value }
        result.success(null)
      }
      else -> result.notImplemented()
    }
  }

  /** The system has made the window small. */
  fun shrunk() = channel.invokeMethod("shrunk", null)

  /** The film has the whole screen again, or its small window was closed. */
  fun enlarged() = channel.invokeMethod("enlarged", null)

  /** The settings of mpv and the model: mpv and `rife` read files, not parts of an APK. After an update they are written anew. */
  private fun unpack(): File {
    val folder = File(activity.filesDir, "program")
    val mark = File(folder, "installed")
    val version = activity.packageManager.getPackageInfo(activity.packageName, 0).lastUpdateTime.toString()
    if (mark.exists() && mark.readText() == version) return folder
    folder.deleteRecursively()
    fun copy(path: String) {
      val inside = activity.assets.list(path)!!
      if (inside.isNotEmpty()) return inside.forEach { copy("$path/$it") }
      val file = File(activity.filesDir, path)
      file.parentFile!!.mkdirs()
      activity.assets.open(path).use { from -> file.outputStream().use(from::copyTo) }
    }
    copy("program")
    mark.writeText(version)
    return folder
  }

  /**
   * The certificate authorities that Android trusts, in the one file that FFmpeg can read. Android keeps them in different folders, and leaves out those that
   * the user has switched off.
   */
  private fun certificates(): File {
    val trusted = KeyStore.getInstance("AndroidCAStore").apply { load(null) }
    val file = File(activity.filesDir, "certificates.pem")
    file.bufferedWriter().use { to ->
      // Not those that a user has added ("user:"): an app does not trust them unless it says so
      for (name in trusted.aliases().toList().filter { it.startsWith("system:") }) {
        val bytes = Base64.encodeToString(trusted.getCertificate(name).encoded, Base64.DEFAULT)
        to.write("-----BEGIN CERTIFICATE-----\n$bytes-----END CERTIFICATE-----\n")
      }
    }
    return file
  }

  private fun nameOf(uri: Uri): String? =
    if (uri.scheme != "content") {
      uri.lastPathSegment
    } else {
      runCatching {
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
      }.getOrNull()
    }

  /** What another app hands over may be read until this one ends, unless that app lets it be kept (see `described`). */
  private fun mayRead(uri: Uri) =
    activity.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED ||
      // Of the gallery's videos the app may read all, once the user has allowed it
      uri.authority == MediaStore.AUTHORITY && "video" in uri.pathSegments && activity.checkSelfPermission(wanted[0]) == PackageManager.PERMISSION_GRANTED

  private fun described(uri: Uri): Map<String, String?> {
    // So that the list of the last films works tomorrow too; what another app hands over cannot always be kept
    runCatching { activity.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    return mapOf("address" to uri.toString(), "name" to nameOf(uri))
  }

  private fun handedOver(intent: Intent): Map<String, String?>? = when (intent.action) {
    Intent.ACTION_VIEW -> intent.data
    // A film, or a text with a link in it
    Intent.ACTION_SEND -> intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
      ?: intent.getStringExtra(Intent.EXTRA_TEXT)?.let { Regex("https?://\\S+").find(it) }?.let { Uri.parse(it.value) }
    else -> null
  }?.let(::described)

  /** "Open with" and "Share" while the app runs. */
  fun handOver(intent: Intent) {
    handedOver(intent)?.let { channel.invokeMethod("handed", it) }
  }

  private fun pick(types: List<String>, multiple: Boolean, result: MethodChannel.Result) {
    asked?.success(emptyList<Any>())
    asked = result
    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType(types.singleOrNull() ?: "*/*")
      .putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray()).putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
    activity.startActivityForResult(intent, PICK)
  }

  fun onResult(request: Int, result: Int, data: Intent?): Boolean {
    if (request != PICK) return false
    val many = data?.clipData
    val uris = when {
      result != Activity.RESULT_OK || data == null -> emptyList()
      many != null -> (0 until many.itemCount).map { many.getItemAt(it).uri }
      else -> listOfNotNull(data.data)
    }
    asked?.success(uris.map(::described))
    asked = null
    return true
  }

  private val wanted = when {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> arrayOf(Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.POST_NOTIFICATIONS)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
  }
  private var allowed: (() -> Unit)? = null

  /** `rife` is another process, for which the address of the picker means nothing: it reads files by their path, with the permission to read videos. */
  private fun withPermission(then: () -> Unit) {
    if (activity.checkSelfPermission(wanted[0]) == PackageManager.PERMISSION_GRANTED) return then()
    allowed = then
    activity.requestPermissions(wanted, PERMISSION)
  }

  fun onPermissions(request: Int) {
    if (request != PERMISSION) return
    allowed?.invoke()
    allowed = null
  }

  /** Null for a film that is not on this phone, or that it may not read. */
  private fun fileOf(uri: Uri): String? = runCatching {
    val media = if (uri.authority == MediaStore.AUTHORITY) uri else MediaStore.getMediaUri(activity, uri)!!
    activity.contentResolver.query(media, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)!!.use { if (it.moveToFirst()) it.getString(0) else null }
  }.getOrNull()?.takeIf { File(it).canRead() }

  // A call, another player or headphones that are pulled out: the film waits
  private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
    .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
    .setWillPauseWhenDucked(true).setOnAudioFocusChangeListener { if (it < 0) channel.invokeMethod("interrupted", null) }.build()
  private val unplugged = object : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = channel.invokeMethod("interrupted", null)
  }
  private var playing = false

  private fun setPlaying(on: Boolean) {
    if (on == playing) return
    playing = on
    activity.keepScreenOn(on)
    activity.small.filmPlays = on
    if (on) {
      sound.requestAudioFocus(focus)
      activity.registerReceiver(unplugged, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
    } else {
      activity.unregisterReceiver(unplugged)
    }
  }

  fun close() {
    setPlaying(false)
    sound.abandonAudioFocusRequest(focus)
    WorkService.hide(activity.applicationContext)
    WorkService.cancelled = null
  }

  private companion object {
    const val PICK = 1
    const val PERMISSION = 2
  }
}
