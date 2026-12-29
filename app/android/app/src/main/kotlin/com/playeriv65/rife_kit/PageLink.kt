package com.playeriv65.rife_kit

import android.content.res.AssetManager
import android.net.Uri
import android.util.Log
import android.webkit.WebView
import androidx.webkit.JavaScriptExecutionException
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.ScriptHandler
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import androidx.webkit.WebViewOutcomeReceiver
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.json.JSONObject

/**
 * The scripts of `web/webview` in the pages of a [view], and what they ask. They and the way to them live in a JavaScript world of their own: a page sees neither. Even so nothing here gives more than the
 * engine, its model and three settings (level, language, monitor), and nothing is sent anywhere. With a [film] the videos are shown by our own player where it can (WebFilm.kt).
 */
class PageLink(private val view: WebView, private val told: Told, private val film: WebFilm? = null) {
  interface Told {
    /** Whether new frames start by themselves on this page. */
    fun starts(answer: (Boolean) -> Unit)

    /** New frames are made. */
    fun runs(on: Boolean)

    /** The film on full screen. */
    fun wide(on: Boolean)
  }

  private val assets = view.context.assets
  private val frames = mutableListOf<JavaScriptReplyProxy>()
  private var settings = "{}"
  private val measured = File(view.context.cacheDir, "web_times.json")

  /** What new frames took on this phone, by size of the video. */
  private var times: JSONObject
    get() = runCatching { JSONObject(measured.readText()) }.getOrDefault(JSONObject()) // none yet, or damaged
    set(all) = measured.writeText(all.toString())

  init {
    val everywhere = setOf("*") // there is no rule for "every site with https": `heard` looks at that
    WebViewCompat.addWebMessageListener(view, NAME, everywhere, world(view)) { _, message, from, main, frame -> heard(message, from, main, frame) }
    WebViewCompat.addJavaScriptOnEvent(view, text("start"), WebViewCompat.INJECTION_EVENT_DOCUMENT_START, everywhere, world(view))
    if (film != null) WebViewCompat.addDocumentStartJavaScript(view, text("tap"), everywhere) // in the page's own world: what it gives to its player
  }

  private fun heard(message: WebMessageCompat, from: Uri, main: Boolean, frame: JavaScriptReplyProxy) {
    if (from.scheme != "https") return
    if (message.type == WebMessageCompat.TYPE_ARRAY_BUFFER) return if (main) film?.piece(message.arrayBuffer) ?: Unit else Unit
    if (message.type != WebMessageCompat.TYPE_STRING) return
    val said = JSONObject(message.data!!)
    val id = said.getInt("id")
    val value = said.opt("value")
    val answer: Any? = when (said.getString("ask")) {
      "here" -> {
        if (main) { // another page
          frames.clear()
          film?.leave()
        }
        frames += frame
        null
      }
      "starts" -> return told.starts { frame.postMessage(answered(id, it)) }
      "engine", "monitor" -> {
        frame.execute(text(if (said.getString("ask") == "engine") "page" else "monitor"))
        null
      }
      "text" -> if (value == "worker") text("worker") else null
      "file" -> return when (value) {
        "model" -> frame.postMessage(numbered(id, model()))
        "plan" -> frame.postMessage(numbered(id, assets.open("$FOLDER/plan.wasm").use { it.readBytes() }))
        else -> Unit
      }
      "get" -> when (value) {
        SETTINGS -> settings
        TIMES -> times
        else -> null
      }
      "set" -> {
        (value as JSONObject).optJSONObject(TIMES)?.let { times = it }
        null
      }
      "button" -> {
        told.runs(value == true)
        null
      }
      "wide" -> {
        told.wide(value == true)
        null
      }
      "film", "film.open", "film.clock", "film.place", "film.close" -> if (main) film?.asked(said.getString("ask"), value) else false
      else -> null // what only a browser with tabs has
    }
    frame.postMessage(answered(id, answer))
  }

  /** The settings as JSON, now and whenever they are others. */
  fun change(all: String) {
    val before = settings
    settings = all
    tell("changed", JSONObject().put(SETTINGS, JSONObject().put("newValue", all).put("oldValue", before)))
  }

  /** Tells all frames of the page: start.js, `told`. */
  fun tell(name: String, value: Any? = null) {
    val message = JSONObject().put("name", name).put("value", value).toString()
    frames.forEach { it.postMessage(message) }
  }

  private fun text(name: String) = text(assets, "$name.js")

  /** The one model of the package, the same file as the engine for Vulkan reads. */
  private fun model(): ByteArray {
    val name = assets.list(MODELS)!!.single { it.endsWith(".gguf") }
    return assets.open("$MODELS/$name").use { it.readBytes() }
  }

  companion object {
    private const val NAME = "rifeKit"
    private const val FOLDER = "web"
    private const val MODELS = "program/models"
    private const val SETTINGS = "rife-kit"
    private const val TIMES = "rife-times"

    /** The WebView of the system is new enough for scripts in a world of their own. */
    val possible get() = WebViewFeature.isFeatureSupported(WebViewFeature.JS_INJECTION_IN_FRAME_AND_WORLD) && WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_ARRAY_BUFFER)

    fun text(assets: AssetManager, file: String) = assets.open("$FOLDER/$file").use { it.reader().readText() }

    /** Runs a script in every page of these [hosts] (rules for origins) before its own, in our world. */
    fun adapt(view: WebView, name: String, hosts: Set<String>): ScriptHandler =
      WebViewCompat.addJavaScriptOnEvent(view, text(view.context.assets, "$name.js"), WebViewCompat.INJECTION_EVENT_DOCUMENT_START, hosts, world(view))

    private fun world(view: WebView) = WebViewCompat.getExecutionWorld(view, "rife")

    private fun answered(id: Int, value: Any?): String = JSONObject().put("answer", id).put("value", value ?: JSONObject.NULL).toString()

    private fun numbered(id: Int, bytes: ByteArray): ByteArray = ByteBuffer.allocate(4 + bytes.size).order(ByteOrder.LITTLE_ENDIAN).putInt(id).put(bytes).array()
  }
}

/** WebView 159 tells the end of a script also where nobody asked for it, and the app falls with a receiver that is null. */
internal fun JavaScriptReplyProxy.execute(script: String) = executeJavaScript(script, object : WebViewOutcomeReceiver<String, JavaScriptExecutionException> {
  override fun onResult(result: String?) = Unit

  override fun onError(error: JavaScriptExecutionException) {
    Log.w("PageLink", "a script in a page: ${error.message}")
  }
})
