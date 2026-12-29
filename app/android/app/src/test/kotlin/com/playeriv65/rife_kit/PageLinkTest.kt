package com.playeriv65.rife_kit

import androidx.webkit.JavaScriptExecutionException
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewOutcomeReceiver
import org.junit.Assert.assertEquals
import org.junit.Test

class PageLinkTest {
  /** As WebView 159 does it: whoever asked is told, also where nobody wants to be. */
  private class Frame(private val fails: Boolean) : JavaScriptReplyProxy() {
    val ran = mutableListOf<String>()

    override fun executeJavaScript(script: String, asked: WebViewOutcomeReceiver<String, JavaScriptExecutionException>?) {
      ran += script
      if (fails) asked!!.onError(JavaScriptExecutionException(0, "the frame is gone")) else asked!!.onResult("null")
    }

    override fun postMessage(message: String) = Unit

    override fun postMessage(message: ByteArray) = Unit
  }

  @Test fun `a script that has run is told to somebody`() {
    for (fails in listOf(false, true)) {
      val frame = Frame(fails)
      frame.execute("1")
      assertEquals(listOf("1"), frame.ran)
    }
  }
}
