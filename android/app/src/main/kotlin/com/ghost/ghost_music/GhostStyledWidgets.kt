package com.ghost.ghost_music

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.net.Uri
import android.view.KeyEvent
import android.widget.RemoteViews
import com.ryanheise.audioservice.AudioService
import java.io.File

/**
 * GhostMusic: tres widgets extra (Tarjeta, Vinilo y Píldora). Usan los mismos
 * datos que el widget principal (título, artista, portada y si suena).
 */
abstract class GhostStyledWidgetBase : AppWidgetProvider() {
    protected abstract val style: Int

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { id -> manager.updateAppWidget(id, GhostStyledWidgets.render(context, style)) }
    }
}

class GhostCardWidget : GhostStyledWidgetBase() {
    override val style = GhostStyledWidgets.STYLE_CARD
}

class GhostVinylWidget : GhostStyledWidgetBase() {
    override val style = GhostStyledWidgets.STYLE_VINYL
}

class GhostPillWidget : GhostStyledWidgetBase() {
    override val style = GhostStyledWidgets.STYLE_PILL
}

/** GhostMusic 1.6.95: cuadradito con la portada y play. */
class GhostMiniWidget : GhostStyledWidgetBase() {
    override val style = GhostStyledWidgets.STYLE_MINI
}

/** GhostMusic 1.6.95: ancho, portada grande y controles. */
class GhostWideWidget : GhostStyledWidgetBase() {
    override val style = GhostStyledWidgets.STYLE_WIDE
}

object GhostStyledWidgets {
    const val STYLE_CARD = 0
    const val STYLE_VINYL = 1
    const val STYLE_PILL = 2
    const val STYLE_MINI = 3
    const val STYLE_WIDE = 4
    private const val PREFS = "ghost_home_widget"

    fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        listOf(
            GhostCardWidget::class.java to STYLE_CARD,
            GhostVinylWidget::class.java to STYLE_VINYL,
            GhostPillWidget::class.java to STYLE_PILL,
            GhostMiniWidget::class.java to STYLE_MINI,
            GhostWideWidget::class.java to STYLE_WIDE,
        ).forEach { (type, style) ->
            val ids = manager.getAppWidgetIds(ComponentName(context, type))
            if (ids.isNotEmpty()) {
                val views = runCatching { render(context, style) }.getOrNull() ?: return@forEach
                ids.forEach { id -> manager.updateAppWidget(id, views) }
            }
        }
    }

    private fun cover(context: Context): Bitmap? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("hasCover", false)) return null
        val slot = prefs.getInt("coverSlot", 0).coerceIn(0, 1)
        val file = File(
            context.filesDir,
            if (slot == 0) "ghost_widget_cover.jpg" else "ghost_widget_cover_alternate.jpg",
        )
        if (!file.isFile) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        var sample = 1
        while (bounds.outWidth / sample > 400) sample *= 2
        return BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
    }

    fun render(context: Context, style: Int): RemoteViews {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val english = prefs.getString("language", "es") == "en"
        val title = prefs.getString("title", "").orEmpty()
            .ifEmpty { if (english) "Not playing" else "Sin reproducción" }
        val artist = prefs.getString("artist", "").orEmpty()
            .ifEmpty { if (english) "Tap to open" else "Toca para abrir GhostMusic" }
        val playing = prefs.getBoolean("playing", false)
        val base = prefs.getInt("paletteBase", Color.rgb(30, 22, 52))
        val highlight = prefs.getInt("paletteHighlight", Color.rgb(108, 75, 214))
        val art = cover(context)
        val layout = when (style) {
            STYLE_CARD -> R.layout.ghost_widget_card
            STYLE_VINYL -> R.layout.ghost_widget_vinyl
            STYLE_MINI -> R.layout.ghost_widget_mini
            STYLE_WIDE -> R.layout.ghost_widget_wide
            else -> R.layout.ghost_widget_pill
        }
        return RemoteViews(context.packageName, layout).apply {
            setTextViewText(R.id.gw_title, title)
            setTextViewText(R.id.gw_artist, artist)
            setImageViewResource(
                R.id.gw_play,
                if (playing) R.drawable.ghost_widget_pause else R.drawable.ghost_widget_play,
            )
            setOnClickPendingIntent(R.id.gw_play, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
            setOnClickPendingIntent(R.id.gw_next, mediaButton(context, KeyEvent.KEYCODE_MEDIA_NEXT))
            setOnClickPendingIntent(R.id.gw_previous, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
            setOnClickPendingIntent(R.id.gw_root, openApp(context))
            when (style) {
                STYLE_CARD -> {
                    setImageViewBitmap(R.id.gw_background, cardBackground(art, base, highlight))
                }
                STYLE_VINYL -> {
                    setImageViewBitmap(R.id.gw_background, gradient(base, highlight, 600, 300))
                    setImageViewBitmap(R.id.gw_art, vinyl(art, highlight))
                }
                STYLE_MINI -> {
                    setImageViewBitmap(R.id.gw_background, cardBackground(art, base, highlight))
                }
                STYLE_WIDE -> {
                    setImageViewBitmap(R.id.gw_background, gradient(base, highlight, 700, 340))
                    setImageViewBitmap(R.id.gw_art, roundedSquare(art, highlight, 300))
                }
                else -> {
                    setImageViewBitmap(R.id.gw_background, gradient(base, highlight, 700, 160))
                    setImageViewBitmap(R.id.gw_art, round(art, highlight, 160))
                }
            }
            art?.recycle()
        }
    }

    private fun gradient(base: Int, highlight: Int, w: Int, h: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(
            0f, 0f, w.toFloat(), h.toFloat(),
            mix(highlight, Color.BLACK, 0.35f), mix(base, Color.BLACK, 0.55f),
            Shader.TileMode.CLAMP,
        )
        canvas.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), h * 0.22f, h * 0.22f, paint)
        return bitmap
    }

    /** Tarjeta: la portada llena todo, con degradado oscuro abajo. */
    private fun cardBackground(art: Bitmap?, base: Int, highlight: Int): Bitmap {
        val size = 500
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val rect = RectF(0f, 0f, size.toFloat(), size.toFloat())
        val radius = 56f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (art != null) {
            val shader = BitmapShader(art, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val scale = maxOf(size.toFloat() / art.width, size.toFloat() / art.height)
            shader.setLocalMatrix(Matrix().apply {
                setScale(scale, scale)
                postTranslate((size - art.width * scale) / 2f, (size - art.height * scale) / 2f)
            })
            paint.shader = shader
        } else {
            paint.shader = LinearGradient(0f, 0f, size.toFloat(), size.toFloat(), highlight, base, Shader.TileMode.CLAMP)
        }
        canvas.drawRoundRect(rect, radius, radius, paint)
        val shade = Paint(Paint.ANTI_ALIAS_FLAG)
        shade.shader = LinearGradient(
            0f, size * 0.35f, 0f, size.toFloat(),
            Color.TRANSPARENT, Color.argb(235, 0, 0, 0), Shader.TileMode.CLAMP,
        )
        canvas.drawRoundRect(rect, radius, radius, shade)
        return bitmap
    }

    /** Vinilo: disco negro con surcos y la portada en el centro. */
    private fun vinyl(art: Bitmap?, highlight: Int): Bitmap {
        val size = 400
        val c = size / 2f
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = RadialGradient(
            c, c, c,
            intArrayOf(Color.rgb(40, 40, 40), Color.rgb(12, 12, 12), Color.rgb(28, 28, 28), Color.rgb(6, 6, 6)),
            floatArrayOf(0.3f, 0.55f, 0.8f, 1f),
            Shader.TileMode.CLAMP,
        )
        canvas.drawCircle(c, c, c, paint)
        val groove = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1.5f
            color = Color.argb(28, 255, 255, 255)
        }
        var r = c * 0.45f
        while (r < c * 0.97f) {
            canvas.drawCircle(c, c, r, groove)
            r += 9f
        }
        val shine = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(0f, 0f, size.toFloat(), size.toFloat(),
                Color.argb(40, 255, 255, 255), Color.TRANSPARENT, Shader.TileMode.CLAMP)
        }
        canvas.drawCircle(c, c, c, shine)
        val label = round(art, highlight, (c * 0.8f).toInt())
        canvas.drawBitmap(label, c - label.width / 2f, c - label.height / 2f, null)
        label.recycle()
        canvas.drawCircle(c, c, 8f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK })
        return bitmap
    }

    /** Portada cuadrada con esquinas redondeadas. */
    private fun roundedSquare(art: Bitmap?, fallback: Int, size: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (art != null) {
            val shader = BitmapShader(art, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val scale = maxOf(size.toFloat() / art.width, size.toFloat() / art.height)
            shader.setLocalMatrix(Matrix().apply {
                setScale(scale, scale)
                postTranslate((size - art.width * scale) / 2f, (size - art.height * scale) / 2f)
            })
            paint.shader = shader
        } else {
            paint.color = fallback
        }
        val r = size * 0.14f
        canvas.drawRoundRect(RectF(0f, 0f, size.toFloat(), size.toFloat()), r, r, paint)
        return bitmap
    }

    private fun round(art: Bitmap?, fallback: Int, size: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        if (art != null) {
            val shader = BitmapShader(art, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            val scale = maxOf(size.toFloat() / art.width, size.toFloat() / art.height)
            shader.setLocalMatrix(Matrix().apply {
                setScale(scale, scale)
                postTranslate((size - art.width * scale) / 2f, (size - art.height * scale) / 2f)
            })
            paint.shader = shader
        } else {
            paint.color = fallback
        }
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        return bitmap
    }

    private fun mix(first: Int, second: Int, amount: Float): Int = Color.rgb(
        (Color.red(first) * (1 - amount) + Color.red(second) * amount).toInt().coerceIn(0, 255),
        (Color.green(first) * (1 - amount) + Color.green(second) * amount).toInt().coerceIn(0, 255),
        (Color.blue(first) * (1 - amount) + Color.blue(second) * amount).toInt().coerceIn(0, 255),
    )

    private fun openApp(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = "com.ryanheise.audioservice.NOTIFICATION_CLICK"
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context, 8100, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun mediaButton(context: Context, keyCode: Int): PendingIntent {
        val intent = Intent(
            Intent.ACTION_MEDIA_BUTTON,
            Uri.parse("ghostwidget://styled/$keyCode"),
            context,
            AudioService::class.java,
        ).apply {
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        return PendingIntent.getService(
            context, 8200 + keyCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
