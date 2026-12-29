package com.playeriv65.rife_kit

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.net.Uri

/** Web sites on the home screen. */
object WebShortcuts {
  private const val OPEN = "com.playeriv65.rife_kit.SITE"
  private const val SIDE = 432 // pixels of an adaptive icon, 108 dp

  /** The address that such an icon opens. */
  fun addressOf(intent: Intent): String? = intent.takeIf { it.action == OPEN }?.data?.takeIf { it.scheme == "https" }?.toString()

  /** Android asks the user. */
  fun pin(context: Context, name: String, address: String, icon: ByteArray?) {
    val manager = context.getSystemService(ShortcutManager::class.java)
    if (!manager.isRequestPinShortcutSupported) return
    val intent = Intent(OPEN, Uri.parse(address), context, MainActivity::class.java)
    val shortcut = ShortcutInfo.Builder(context, address).setShortLabel(name).setIcon(iconOf(context, icon)).setIntent(intent).build()
    manager.requestPinShortcut(shortcut, null)
  }

  /** The sign of the site on white, or ours where it has none. */
  private fun iconOf(context: Context, bytes: ByteArray?): Icon {
    val sign = bytes?.let { BitmapFactory.decodeByteArray(it, 0, it.size) } ?: return Icon.createWithResource(context, R.mipmap.ic_launcher)
    val bitmap = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
    val margin = SIDE * 3 / 10
    Canvas(bitmap).run {
      drawColor(Color.WHITE)
      drawBitmap(sign, null, Rect(margin, margin, SIDE - margin, SIDE - margin), Paint(Paint.FILTER_BITMAP_FLAG))
    }
    return Icon.createWithAdaptiveBitmap(bitmap)
  }
}
