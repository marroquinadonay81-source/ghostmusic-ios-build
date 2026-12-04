package com.ghost.ghost_music

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * GhostMusic: mantiene viva la app mientras descarga (aunque la mandes al
 * fondo) y muestra el progreso en las notificaciones, como el reproductor.
 */
class GhostDownloadService : Service() {
    companion object {
        const val CHANNEL_ID = "ghost_downloads"
        const val NOTIFICATION_ID = 7341
        const val DONE_NOTIFICATION_ID = 7342
        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_PERCENT = "percent"

        @Volatile
        var instance: GhostDownloadService? = null

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            if (manager.getNotificationChannel(CHANNEL_ID) != null) return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Descargas",
                NotificationManager.IMPORTANCE_LOW,
            )
            channel.description = "Progreso de las descargas de GhostMusic"
            channel.setShowBadge(false)
            manager.createNotificationChannel(channel)
        }

        private fun openApp(context: Context): PendingIntent {
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
            return PendingIntent.getActivity(context, 7340, launch, flags)
        }

        @Suppress("DEPRECATION")
        private fun builder(context: Context): Notification.Builder =
            if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                Notification.Builder(context)
            }

        fun progress(context: Context, title: String, text: String, percent: Int): Notification {
            ensureChannel(context)
            return builder(context)
                .setSmallIcon(R.drawable.ic_stat_ghost_music)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setProgress(100, percent.coerceIn(0, 100), percent < 0)
                .setContentIntent(openApp(context))
                .build()
        }

        fun finished(context: Context, title: String, text: String): Notification {
            ensureChannel(context)
            return builder(context)
                .setSmallIcon(R.drawable.ic_stat_ghost_music)
                .setContentTitle(title)
                .setContentText(text)
                .setAutoCancel(true)
                .setContentIntent(openApp(context))
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = progress(
            this,
            intent?.getStringExtra(EXTRA_TITLE) ?: "Descargando música",
            intent?.getStringExtra(EXTRA_TEXT) ?: "",
            intent?.getIntExtra(EXTRA_PERCENT, -1) ?: -1,
        )
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            instance = this
        } catch (_: Exception) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    fun stopNow() {
        instance = null
        if (Build.VERSION.SDK_INT >= 24) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    // Android 15 limita las descargas largas en segundo plano: se cierra bien.
    override fun onTimeout(startId: Int) {
        stopNow()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopNow()
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }
}

/** Canal "ghost_music/downloads": la app avisa cómo van las descargas. */
object GhostDownloadsPlugin {
    fun register(engine: FlutterEngine, activity: Activity) {
        val context = activity.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, "ghost_music/downloads")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "update" -> {
                            val title = call.argument<String>("title") ?: "Descargando música"
                            val text = call.argument<String>("text") ?: ""
                            val percent = call.argument<Int>("percent") ?: -1
                            val service = GhostDownloadService.instance
                            if (service != null) {
                                val manager = context.getSystemService(
                                    Context.NOTIFICATION_SERVICE,
                                ) as NotificationManager
                                manager.notify(
                                    GhostDownloadService.NOTIFICATION_ID,
                                    GhostDownloadService.progress(context, title, text, percent),
                                )
                            } else {
                                val intent = Intent(context, GhostDownloadService::class.java)
                                    .putExtra(GhostDownloadService.EXTRA_TITLE, title)
                                    .putExtra(GhostDownloadService.EXTRA_TEXT, text)
                                    .putExtra(GhostDownloadService.EXTRA_PERCENT, percent)
                                try {
                                    if (Build.VERSION.SDK_INT >= 26) {
                                        context.startForegroundService(intent)
                                    } else {
                                        context.startService(intent)
                                    }
                                } catch (_: Exception) {
                                    // Android no deja iniciarlo desde el fondo: al
                                    // menos se muestra el progreso.
                                    val manager = context.getSystemService(
                                        Context.NOTIFICATION_SERVICE,
                                    ) as NotificationManager
                                    manager.notify(
                                        GhostDownloadService.NOTIFICATION_ID,
                                        GhostDownloadService.progress(context, title, text, percent),
                                    )
                                }
                            }
                            result.success(null)
                        }
                        "finish" -> {
                            val title = call.argument<String>("title")
                            val text = call.argument<String>("text") ?: ""
                            GhostDownloadService.instance?.stopNow()
                            val manager = context.getSystemService(
                                Context.NOTIFICATION_SERVICE,
                            ) as NotificationManager
                            manager.cancel(GhostDownloadService.NOTIFICATION_ID)
                            if (!title.isNullOrEmpty()) {
                                manager.notify(
                                    GhostDownloadService.DONE_NOTIFICATION_ID,
                                    GhostDownloadService.finished(context, title, text),
                                )
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("downloads", error.message, null)
                }
            }
    }
}
