package com.ghost.ghost_music

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * GhostMusic: la letra fuera de la app (Android).
 *
 * - Letra flotante: una ventanita encima de otras apps (permiso "mostrar
 *   sobre otras apps"); se arrastra y se cierra con la ✕.
 * - Letra en vivo: notificación que se actualiza con cada línea. En
 *   Android 16 se pide como "Live Update" (pastillita en la barra de arriba
 *   y pantalla de bloqueo); en versiones viejas es una notificación normal.
 */
object GhostLyricsLivePlugin {
    private const val CHANNEL = "ghost_music/lyrics_live"
    private const val NOTIFY_CHANNEL = "ghost_lyrics_live"
    private const val NOTIFY_ID = 4171

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var activity: Activity? = null

    // Ventanita flotante
    private var overlay: View? = null
    private var lineView: TextView? = null
    private var nextView: TextView? = null
    private var params: WindowManager.LayoutParams? = null

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        appContext = activity.applicationContext
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "canOverlay" -> result.success(canOverlay())
                    "requestOverlay" -> {
                        requestOverlay()
                        result.success(null)
                    }
                    "overlayShow" -> {
                        result.success(showOverlay())
                    }
                    "overlayHide" -> {
                        hideOverlay()
                        result.success(null)
                    }
                    "overlayUpdate" -> {
                        updateOverlay(
                            call.argument<String>("line") ?: "",
                            call.argument<String>("next") ?: "",
                        )
                        result.success(null)
                    }
                    "notify" -> {
                        notifyLine(
                            call.argument<String>("line") ?: "",
                            call.argument<String>("next") ?: "",
                            call.argument<String>("song") ?: "",
                            call.argument<Boolean>("playing") ?: true,
                        )
                        result.success(null)
                    }
                    "cancel" -> {
                        cancelNotification()
                        result.success(null)
                    }
                    "liveSupported" -> result.success(Build.VERSION.SDK_INT >= 36)
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("lyrics_live", error.message, null)
            }
        }
    }

    // ---- Letra flotante ---------------------------------------------------

    private fun canOverlay(): Boolean {
        val ctx = appContext ?: return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(ctx)
    }

    private fun requestOverlay() {
        val act = activity ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val intent = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${act.packageName}"),
        )
        act.startActivity(intent)
    }

    private fun dp(ctx: Context, value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, ctx.resources.displayMetrics).toInt()

    @SuppressLint("ClickableViewAccessibility")
    private fun showOverlay(): Boolean {
        val ctx = appContext ?: return false
        if (!canOverlay()) return false
        if (overlay != null) return true
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager

        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 18f), dp(ctx, 12f), dp(ctx, 36f), dp(ctx, 12f))
            background = GradientDrawable(
                GradientDrawable.Orientation.TL_BR,
                intArrayOf(Color.parseColor("#E61B1030"), Color.parseColor("#E60B1A24")),
            ).apply {
                cornerRadius = dp(ctx, 22f).toFloat()
                setStroke(dp(ctx, 1f), Color.parseColor("#33FFFFFF"))
            }
        }
        val line = TextView(ctx).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            text = "🎵"
        }
        val next = TextView(ctx).apply {
            setTextColor(Color.parseColor("#99FFFFFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        card.addView(line)
        card.addView(next)

        val close = TextView(ctx).apply {
            text = "✕"
            setTextColor(Color.parseColor("#CCFFFFFF"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setPadding(dp(ctx, 10f), dp(ctx, 6f), dp(ctx, 12f), dp(ctx, 6f))
            setOnClickListener {
                hideOverlay()
                channel?.invokeMethod("overlayClosed", null)
            }
        }
        val root = FrameLayout(ctx)
        root.addView(card)
        root.addView(
            close,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP or Gravity.END,
            ),
        )

        val width = (ctx.resources.displayMetrics.widthPixels * 0.92).toInt()
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val lp = WindowManager.LayoutParams(
            width,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = dp(ctx, 90f)
        }

        // Arrastrar hacia arriba o abajo.
        var startY = 0
        var touchY = 0f
        root.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    startY = lp.y
                    touchY = event.rawY
                    false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = event.rawY - touchY
                    if (abs(dy) > 4) {
                        lp.y = (startY + dy).toInt().coerceAtLeast(0)
                        try {
                            wm.updateViewLayout(root, lp)
                        } catch (_: Throwable) {
                        }
                    }
                    true
                }
                else -> false
            }
        }

        return try {
            wm.addView(root, lp)
            overlay = root
            lineView = line
            nextView = next
            params = lp
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun hideOverlay() {
        val ctx = appContext ?: return
        val view = overlay ?: return
        try {
            (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager).removeView(view)
        } catch (_: Throwable) {
        }
        overlay = null
        lineView = null
        nextView = null
        params = null
    }

    private fun updateOverlay(line: String, next: String) {
        val lineTv = lineView ?: return
        if (lineTv.text.toString() == line && nextView?.text.toString() == next) return
        lineTv.animate().alpha(0f).setDuration(90).withEndAction {
            lineTv.text = line.ifEmpty { "♪" }
            nextView?.text = next
            lineTv.animate().alpha(1f).setDuration(160).start()
        }.start()
    }

    // ---- Letra en vivo (notificación) ------------------------------------

    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(NOTIFY_CHANNEL) != null) return
        val ch = NotificationChannel(
            NOTIFY_CHANNEL,
            "Letra en vivo",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "La línea de la letra que va sonando"
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(ch)
    }

    private fun notifyLine(line: String, next: String, song: String, playing: Boolean) {
        val ctx = appContext ?: return
        ensureChannel(ctx)
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        val pending = launch?.let {
            PendingIntent.getActivity(
                ctx,
                NOTIFY_ID,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(ctx, NOTIFY_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(ctx)
        }
        val shown = line.ifEmpty { "♪" }
        builder
            .setSmallIcon(R.drawable.ic_stat_ghost_music)
            .setContentTitle(shown)
            .setContentText(next)
            .setSubText(if (playing) song else "⏸ $song")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_STATUS)
            .setStyle(Notification.BigTextStyle().bigText(if (next.isEmpty()) shown else "$shown\n$next"))
        if (pending != null) builder.setContentIntent(pending)

        // Android 16: pedir que sea "Live Update" (barra de arriba y bloqueo).
        if (Build.VERSION.SDK_INT >= 36) {
            val extras = android.os.Bundle()
            extras.putBoolean("android.requestPromotedOngoing", true)
            builder.addExtras(extras)
            try {
                Notification.Builder::class.java
                    .getMethod("setRequestPromotedOngoing", Boolean::class.javaPrimitiveType)
                    .invoke(builder, true)
            } catch (_: Throwable) {
            }
            try {
                val chip = if (shown.length > 18) shown.take(17) + "…" else shown
                Notification.Builder::class.java
                    .getMethod("setShortCriticalText", String::class.java)
                    .invoke(builder, chip)
            } catch (_: Throwable) {
            }
        }
        try {
            manager.notify(NOTIFY_ID, builder.build())
        } catch (_: Throwable) {
        }
    }

    private fun cancelNotification() {
        val ctx = appContext ?: return
        (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIFY_ID)
    }
}
