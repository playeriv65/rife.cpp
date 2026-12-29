package com.playeriv65.rife_kit

import android.app.DownloadManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment

/** Files from web pages, loaded by Android itself into the folder for downloads. */
class WebFiles(private val context: Context) {
  private val manager = context.getSystemService(DownloadManager::class.java)

  /** null: what only the page itself can read, or a site without https. */
  fun load(tab: WebTab, address: String, name: String, type: String): Long? {
    val uri = Uri.parse(address)
    if (uri.scheme != "https") return null
    val request = DownloadManager.Request(uri)
      .setMimeType(type)
      .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
      .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, name)
      .addRequestHeader("User-Agent", tab.view.settings.userAgentString)
    tab.cookies.getCookie(address)?.let { request.addRequestHeader("Cookie", it) }
    return manager.enqueue(request)
  }

  /** Bytes, all of them (-1: not known) and the phase, in the order of [ids]. */
  fun states(ids: List<Long>): List<List<Any>> {
    val found = HashMap<Long, List<Any>>()
    if (ids.isNotEmpty()) {
      manager.query(DownloadManager.Query().setFilterById(*ids.toLongArray())).use { rows ->
        fun column(name: String) = rows.getColumnIndexOrThrow(name)
        while (rows.moveToNext()) {
          val phase = when (rows.getInt(column(DownloadManager.COLUMN_STATUS))) {
            DownloadManager.STATUS_RUNNING -> "running"
            DownloadManager.STATUS_SUCCESSFUL -> "done"
            DownloadManager.STATUS_FAILED -> "failed"
            else -> "waiting"
          }
          found[rows.getLong(column(DownloadManager.COLUMN_ID))] =
            listOf(rows.getLong(column(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)), rows.getLong(column(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)), phase)
        }
      }
    }
    return ids.map { found[it] ?: listOf(0L, -1L, "gone") }
  }

  fun open(id: Long): Boolean {
    val uri = manager.getUriForDownloadedFile(id) ?: return false
    val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, manager.getMimeTypeForDownloadedFile(id)).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    return try {
      context.startActivity(intent)
      true
    } catch (_: ActivityNotFoundException) {
      false
    }
  }

  fun cancel(id: Long) {
    manager.remove(id)
  }
}
