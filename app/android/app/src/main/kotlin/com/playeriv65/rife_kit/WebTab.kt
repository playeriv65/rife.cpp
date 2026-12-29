package com.playeriv65.rife_kit

import android.annotation.SuppressLint
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.net.http.SslError
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.webkit.CookieManager
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.URLUtil
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.webkit.ScriptHandler
import androidx.webkit.UserAgentMetadata
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.io.ByteArrayOutputStream
import org.json.JSONObject

/** The page in a tab of the browser, with new frames in its videos. Pages stay as they are but for the style sheet and the script that a site may have here (web/webview/sites). */
@SuppressLint("SetJavaScriptEnabled")
class WebTab(private val all: WebPages, val id: Int, val incognito: Boolean) : PageLink.Told, WebFilm.Told {
  val view = WebView(all.context)

  /** What the tab shows: the page, and below it the film that is seen through it. */
  val room = FrameLayout(all.context)
  val cookies get() = if (incognito) Incognito.profile().cookieManager else CookieManager.getInstance()
  val film: WebFilm?
  private val link: PageLink?
  private var scripts = emptyList<ScriptHandler>()
  var desktop: Boolean? = null
    private set
  private var progress = 100
  private var makes = false // new frames
  private var problem: String?
  private var raised: String? = null // from http to https
  private var side = 0 // of the largest sign of this page

  init {
    if (incognito) WebViewCompat.setProfile(view, Incognito.NAME) // before anything else
    view.settings.run {
      javaScriptEnabled = true
      domStorageEnabled = true
      allowFileAccess = false
      allowContentAccess = false
      useWideViewPort = true
      loadWithOverviewMode = true
      builtInZoomControls = true // with two fingers
      displayZoomControls = false
      setSupportMultipleWindows(true) // onCreateWindow
    }
    // Sites are not told which app this is
    if (WebViewFeature.isFeatureSupported(WebViewFeature.REQUESTED_WITH_HEADER_ALLOW_LIST)) WebSettingsCompat.setRequestedWithHeaderOriginAllowList(view.settings, emptySet())
    film = if (PageLink.possible) WebFilm(all.context, { view.settings.userAgentString }, ::cookies, this) else null
    film?.let(room::addView)
    film?.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> all.placed(this) }
    room.setBackgroundColor(Color.WHITE) // what a page without a color of its own has behind it
    room.addView(view, MATCH_PARENT, MATCH_PARENT)
    link = if (film != null) PageLink(view, this, film) else null
    problem = if (link == null) "old" else null
    view.webViewClient = Client()
    view.webChromeClient = Chrome()
    view.setDownloadListener { address, _, disposition, type, length ->
      say("file", "address" to address, "name" to URLUtil.guessFileName(address, disposition, type), "type" to type, "bytes" to length.takeIf { it > 0 })
    }
    view.setOnLongClickListener { held() }
  }

  fun open(address: String) = view.loadUrl(address)

  /** As what the browser presents itself, a phone or a computer, and the style sheets and scripts that are made for that page of a site. */
  fun present(asDesktop: Boolean) {
    if (desktop == asDesktop) return
    desktop = asDesktop
    val own = WebSettings.getDefaultUserAgent(view.context)
    // It still says that it is a WebView: some sites have rules for these
    view.settings.userAgentString = if (asDesktop) onComputer(own) else own
    if (WebViewFeature.isFeatureSupported(WebViewFeature.USER_AGENT_METADATA)) {
      val told = UserAgentMetadata.Builder(WebSettingsCompat.getUserAgentMetadata(view.settings)).setMobile(!asDesktop).setPlatform(if (asDesktop) "Linux" else "Android")
      WebSettingsCompat.setUserAgentMetadata(view.settings, told.build())
    }
    scripts.forEach(ScriptHandler::remove)
    if (link == null) return
    val wide = if (asDesktop) listOf(PageLink.adapt(view, "wide", setOf("*"))) else emptyList()
    scripts = wide + all.adapted.filter { it.desktop == asDesktop }.map { PageLink.adapt(view, "site_${it.folder}", it.hosts) }
  }

  fun change(settings: String) = link?.change(settings)

  fun setFrames(on: Boolean) = link?.tell(if (on) "start" else "stop")

  /** Films stop, and so do new frames. */
  fun rest() {
    link?.tell("rest")
    film?.rest()
    view.onPause()
  }

  fun wake() = view.onResume()

  fun close() {
    film?.close()
    view.destroy()
  }

  fun tell() {
    say(
      "state",
      "address" to view.url, "title" to view.title, "progress" to progress, "back" to view.canGoBack(), "forward" to view.canGoForward(), "makes" to makes, "full" to all.isFull(this),
      "problem" to problem,
    )
  }

  private fun say(what: String, vararg values: Pair<String, Any?>) = all.tellOf(id, what, mapOf(*values))

  private fun fails(why: String) {
    problem = why
    tell()
  }

  /** On a link, also on a picture that is one. */
  private fun held(): Boolean {
    val at = view.hitTestResult
    when (at.type) {
      WebView.HitTestResult.SRC_ANCHOR_TYPE -> at.extra?.let(::pressed)
      WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE -> {
        val answer = Handler(Looper.getMainLooper()) { message ->
          message.data.getString("url")?.let(::pressed)
          true
        }
        view.requestFocusNodeHref(answer.obtainMessage())
      }
      else -> return false // text is marked
    }
    return true
  }

  private fun pressed(address: String) {
    if (Uri.parse(address).scheme == "https") say("pressed", "address" to address)
  }

  private inner class Client : WebViewClient() {
    /** Only https. Addresses of other apps lead nowhere. */
    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
      if (request.url.scheme == "https") return false
      if (request.url.scheme == "http" && request.isForMainFrame) raise(request)
      return true
    }

    /** The same with https. A site that leads back to http would go round for ever. */
    private fun raise(request: WebResourceRequest) {
      val safe = "${request.url.buildUpon().scheme("https").build()}"
      if (request.isRedirect && safe == raised) return fails("no_https")
      raised = safe
      view.loadUrl(safe)
    }

    override fun onPageStarted(view: WebView, url: String, icon: Bitmap?) {
      makes = false
      side = 0
      if (problem != "old") problem = null
      tell()
    }

    override fun onPageFinished(view: WebView, url: String) {
      raised = null
      tell()
    }

    /** Also where a page changes its address by itself. */
    override fun doUpdateVisitedHistory(view: WebView, url: String, again: Boolean) = tell()

    override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
      handler.cancel()
      if (error.url == view.url || view.url == null) fails("certificate")
    }

    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
      all.gone(this@WebTab)
      return true
    }
  }

  private inner class Chrome : WebChromeClient() {
    override fun onProgressChanged(view: WebView, now: Int) {
      progress = now
      tell()
    }

    override fun onReceivedTitle(view: WebView, name: String?) = tell()

    override fun onReceivedIcon(view: WebView, icon: Bitmap) {
      if (icon.width <= side) return
      side = icon.width
      say("icon", "picture" to ByteArrayOutputStream().also { icon.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray())
    }

    /** Only after a touch: nothing opens by itself. */
    override fun onCreateWindow(view: WebView, dialog: Boolean, touched: Boolean, message: Message): Boolean {
      if (touched) all.window(this@WebTab, message)
      return touched
    }

    override fun onCloseWindow(window: WebView) = say("closed")

    override fun onShowCustomView(view: View, callback: CustomViewCallback) = all.enterFull(this@WebTab, view, callback)

    override fun onHideCustomView() = all.leaveFull()

    /** A film with copy protection needs the number that Android gives this phone for it, as in every browser. A page gets neither camera nor microphone. */
    override fun onPermissionRequest(request: PermissionRequest) =
      if (request.resources.all { it == PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID }) request.grant(request.resources) else request.deny()
  }

  /** Comes a little before or after the view of the full screen. */
  override fun wide(on: Boolean) = all.wide(on)

  override fun said(what: JSONObject) {
    link?.tell("film", what)
  }

  override fun plays(shape: Pair<Int, Int>?) = all.plays(this, shape)

  /** Only the film is seen, in the whole window; the page behind it keeps [page], its size. null: as always. */
  fun small(page: Pair<Int, Int>?) {
    view.layoutParams = page?.let { FrameLayout.LayoutParams(it.first, it.second) } ?: FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT)
    view.alpha = if (page == null) 1f else 0f
    room.setBackgroundColor(if (page == null) Color.WHITE else Color.BLACK)
    film?.fill(page != null)
  }

  override fun shows(on: Boolean) {
    view.setBackgroundColor(if (on) Color.TRANSPARENT else Color.WHITE)
    all.shows(this)
  }

  override fun runs(on: Boolean) {
    makes = on
    tell()
  }

  override fun starts(answer: (Boolean) -> Unit) = all.starts(this, answer)
}

/** The name of the browser as on a computer: the first bracket has the system and the phone. */
internal fun onComputer(name: String) = name.replaceFirst(Regex("\\([^)]*\\)"), "(X11; Linux x86_64; wv)").replace(" Mobile ", " ")
