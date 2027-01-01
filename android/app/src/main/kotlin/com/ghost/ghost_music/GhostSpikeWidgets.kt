package com.ghost.ghost_music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.net.Uri
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import com.ryanheise.audioservice.AudioService

/**
 * GhostMusic: widgets pixelados de Spike para Android (normal y consolita).
 * Cuando la música suena, un ViewFlipper recorre los 6 cuadros de baile.
 * Tocar a Spike (o la paleta en la consolita) cambia el color del fondo.
 */
abstract class GhostSpikeWidgetBase : AppWidgetProvider() {
    protected abstract val console: Boolean

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { id ->
            manager.updateAppWidget(id, GhostSpikeWidgets.render(context, console))
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == GhostSpikeWidgets.ACTION_NEXT_THEME &&
            intent.getBooleanExtra(GhostSpikeWidgets.EXTRA_CONSOLE, false) == console
        ) {
            GhostSpikeWidgets.nextTheme(context, console)
        }
    }
}

class GhostSpikeWidget : GhostSpikeWidgetBase() {
    override val console = false
}

class GhostSpikeConsoleWidget : GhostSpikeWidgetBase() {
    override val console = true
}

object GhostSpikeWidgets {
    const val ACTION_NEXT_THEME = "com.ghost.ghost_music.SPIKE_NEXT_THEME"
    const val EXTRA_CONSOLE = "console"
    private const val PREFS = "ghost_home_widget"
    private const val KEY_THEME_NORMAL = "spike_theme_normal"
    private const val KEY_THEME_CONSOLE = "spike_theme_console"

    private data class Palette(
        val top: Int,
        val bottom: Int,
        val dark: Int,
        val screenText: Int,
        val lightText: Boolean,
    )

    // Misma familia de colores suaves que los widgets pixelados de iPhone.
    private val palettes = listOf(
        Palette(Color.rgb(250, 200, 212), Color.rgb(232, 148, 172), Color.rgb(176, 86, 114), Color.rgb(28, 58, 43), false),
        Palette(Color.rgb(186, 166, 238), Color.rgb(118, 92, 198), Color.rgb(62, 46, 112), Color.rgb(28, 58, 43), true),
        Palette(Color.rgb(168, 224, 198), Color.rgb(92, 178, 142), Color.rgb(42, 108, 82), Color.rgb(28, 58, 43), false),
        Palette(Color.rgb(168, 212, 244), Color.rgb(96, 152, 214), Color.rgb(44, 86, 142), Color.rgb(28, 58, 43), false),
        Palette(Color.rgb(252, 212, 168), Color.rgb(238, 152, 108), Color.rgb(168, 82, 52), Color.rgb(28, 58, 43), false),
        Palette(Color.rgb(58, 46, 86), Color.rgb(28, 22, 46), Color.rgb(131, 116, 190), Color.rgb(28, 58, 43), true),
    )

    fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        listOf(
            GhostSpikeWidget::class.java to false,
            GhostSpikeConsoleWidget::class.java to true,
        ).forEach { (type, console) ->
            val ids = manager.getAppWidgetIds(ComponentName(context, type))
            if (ids.isNotEmpty()) {
                val views = runCatching { render(context, console) }.getOrNull() ?: return@forEach
                ids.forEach { id -> manager.updateAppWidget(id, views) }
            }
        }
    }

    fun nextTheme(context: Context, console: Boolean) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val key = if (console) KEY_THEME_CONSOLE else KEY_THEME_NORMAL
        val next = (prefs.getInt(key, 0) + 1) % palettes.size
        prefs.edit().putInt(key, next).apply()
        refreshAll(context)
    }

    fun render(context: Context, console: Boolean): RemoteViews {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val english = prefs.getString("language", "es") == "en"
        val title = prefs.getString("title", "").orEmpty()
            .ifEmpty { if (english) "GhostMusic" else "GhostMusic" }
        val artist = prefs.getString("artist", "").orEmpty()
            .ifEmpty { if (english) "Tap play" else "Toca play" }
        val playing = prefs.getBoolean("playing", false)
        val key = if (console) KEY_THEME_CONSOLE else KEY_THEME_NORMAL
        val themeIndex = prefs.getInt(key, if (console) 1 else 0).coerceIn(0, palettes.lastIndex)
        val palette = palettes[themeIndex]
        val layout = if (console) R.layout.ghost_widget_spike_console else R.layout.ghost_widget_spike

        return RemoteViews(context.packageName, layout).apply {
            setImageViewBitmap(R.id.gs_background, roundedGradient(palette.top, palette.bottom, 700, 320))
            setViewVisibility(R.id.gs_spike_sit, if (playing) View.GONE else View.VISIBLE)
            setViewVisibility(R.id.gs_spike_dance, if (playing) View.VISIBLE else View.GONE)
            setTextViewText(R.id.gs_title, title)
            setOnClickPendingIntent(R.id.gs_root, openApp(context))
            setOnClickPendingIntent(R.id.gs_spike_tap, nextThemeIntent(context, console))

            if (console) {
                setImageViewBitmap(
                    R.id.gs_screen_bg,
                    roundedGradient(Color.rgb(203, 234, 180), Color.rgb(169, 212, 155), 360, 260, 22f),
                )
                setTextColor(R.id.gs_title, palette.screenText)
                setOnClickPendingIntent(R.id.gs_palette, nextThemeIntent(context, true))
                setOnClickPendingIntent(R.id.gs_play, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                setOnClickPendingIntent(R.id.gs_next, mediaButton(context, KeyEvent.KEYCODE_MEDIA_NEXT))
                setTextViewText(R.id.gs_play_label, if (playing) "II" else "A")
            } else {
                val fg = if (palette.lightText) Color.WHITE else Color.rgb(35, 28, 48)
                val sub = if (palette.lightText) Color.argb(215, 255, 255, 255) else Color.argb(200, 35, 28, 48)
                setTextViewText(R.id.gs_artist, artist)
                setTextColor(R.id.gs_title, fg)
                setTextColor(R.id.gs_artist, sub)
                setInt(R.id.gs_previous, "setColorFilter", fg)
                setInt(R.id.gs_next, "setColorFilter", fg)
                setImageViewResource(
                    R.id.gs_play,
                    if (playing) R.drawable.ghost_widget_pause else R.drawable.ghost_widget_play,
                )
                setOnClickPendingIntent(R.id.gs_previous, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
                setOnClickPendingIntent(R.id.gs_play, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                setOnClickPendingIntent(R.id.gs_next, mediaButton(context, KeyEvent.KEYCODE_MEDIA_NEXT))
            }
        }
    }

    private fun roundedGradient(
        top: Int,
        bottom: Int,
        w: Int,
        h: Int,
        radius: Float = h * 0.20f,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), top, bottom, Shader.TileMode.CLAMP)
        canvas.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), radius, radius, paint)
        return bitmap
    }

    private fun openApp(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = "com.ryanheise.audioservice.NOTIFICATION_CLICK"
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context, 8400, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun nextThemeIntent(context: Context, console: Boolean): PendingIntent {
        val cls = if (console) GhostSpikeConsoleWidget::class.java else GhostSpikeWidget::class.java
        val intent = Intent(context, cls).apply {
            action = ACTION_NEXT_THEME
            putExtra(EXTRA_CONSOLE, console)
        }
        return PendingIntent.getBroadcast(
            context, if (console) 8412 else 8411, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun mediaButton(context: Context, keyCode: Int): PendingIntent {
        val intent = Intent(
            Intent.ACTION_MEDIA_BUTTON,
            Uri.parse("ghostwidget://spike/$keyCode"),
            context,
            AudioService::class.java,
        ).apply {
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        return PendingIntent.getService(
            context, 8450 + keyCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
