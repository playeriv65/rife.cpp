package com.playeriv65.rife_kit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import kotlin.math.roundToInt

/** Keeps the app alive while `rife` works on a file, and shows how far it is. The work itself is that of Dart and of `rife`. */
class WorkService : Service() {
  override fun onBind(intent: Intent?) = null

  override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
    if (intent?.action == CANCEL) {
      cancelled?.invoke()
      return START_NOT_STICKY
    }
    val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
      ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
    } else {
      ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
    }
    startForeground(NOTIFICATION, notification(this), type)
    return START_NOT_STICKY
  }

  /** After six hours in the background the system wants it to end. */
  override fun onTimeout(id: Int, type: Int) {
    cancelled?.invoke()
    stopSelf()
  }

  companion object {
    private const val CHANNEL = "work"
    private const val CANCEL = "cancel"
    private const val NOTIFICATION = 1

    /** What the notification says: the file, the word for "cancel", and 0 to 1. */
    private var shown = Triple("", "", 0.0)
    var cancelled: (() -> Unit)? = null

    fun show(context: Context, title: String, cancel: String, fraction: Double) {
      val first = shown.first.isEmpty()
      if (!first && (fraction * 100).roundToInt() == (shown.third * 100).roundToInt() && title == shown.first) return
      shown = Triple(title, cancel, fraction)
      val notifications = context.getSystemService(NotificationManager::class.java)
      if (!first) return notifications.notify(NOTIFICATION, notification(context))
      notifications.createNotificationChannel(NotificationChannel(CHANNEL, "RIFE Kit", NotificationManager.IMPORTANCE_LOW))
      context.startForegroundService(Intent(context, WorkService::class.java))
    }

    fun hide(context: Context) {
      shown = Triple("", "", 0.0)
      context.stopService(Intent(context, WorkService::class.java))
    }

    private fun notification(context: Context): Notification {
      val (title, cancel, fraction) = shown
      val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
      val end = PendingIntent.getService(context, 0, Intent(context, WorkService::class.java).setAction(CANCEL), PendingIntent.FLAG_IMMUTABLE)
      return Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.notification).setContentTitle(title).setContentIntent(open)
        .setProgress(100, (fraction * 100).roundToInt(), fraction <= 0).setOngoing(true).setOnlyAlertOnce(true)
        .setCategory(Notification.CATEGORY_PROGRESS)
        .addAction(Notification.Action.Builder(null as Icon?, cancel, end).build()).build()
    }
  }
}
