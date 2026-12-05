package com.ghost.ghost_music

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import com.google.common.collect.ImmutableList
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * GhostMusic: arma en Android el video para compartir (igual que el iPhone).
 *
 * - makeShareStill: la carátula quieta con la canción sonando.
 * - makeShareCanvas: el video musical moviéndose detrás de la tarjeta, con
 *   la canción sonando (como el Canvas de Spotify).
 *
 * Usa Media3 Transformer en la misma versión que el reproductor (1.4.1).
 */
@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
object GhostShareVideoPlugin {
    private val main = Handler(Looper.getMainLooper())

    // Se guarda mientras exporta para que no lo recoja la basura.
    private var active: Transformer? = null

    fun register(engine: FlutterEngine, activity: Activity) {
        val context = activity.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, "ghost_music/share_video")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "makeShareStill" -> still(context, call, result)
                        "makeShareCanvas" -> canvas(context, call, result)
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("share_video", error.message ?: "$error", null)
                }
            }
    }

    private fun long(call: MethodCall, key: String, fallback: Long): Long =
        (call.argument<Any>(key) as? Number)?.toLong() ?: fallback

    private fun even(value: Int): Int = (value / 2) * 2

    /** Tamaño final (par y como mucho 1080 de ancho) para el codificador. */
    private fun outputSize(width: Int, height: Int): Pair<Int, Int> {
        var w = width.coerceAtLeast(2)
        var h = height.coerceAtLeast(2)
        if (w > 1080) {
            h = (h * 1080f / w).toInt()
            w = 1080
        }
        return Pair(even(w), even(h))
    }

    private fun audioItem(path: String, startMs: Long, durationMs: Long): EditedMediaItem {
        val item = MediaItem.Builder()
            .setUri(Uri.fromFile(File(path)))
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(startMs.coerceAtLeast(0))
                    .setEndPositionMs(startMs.coerceAtLeast(0) + durationMs)
                    .build(),
            )
            .build()
        return EditedMediaItem.Builder(item).setRemoveVideo(true).build()
    }

    private fun still(context: Context, call: MethodCall, result: MethodChannel.Result) {
        val image = call.argument<String>("image") ?: throw IllegalArgumentException("Falta la carátula")
        val audio = call.argument<String>("audio") ?: throw IllegalArgumentException("Falta la canción")
        val out = call.argument<String>("out") ?: throw IllegalArgumentException("Falta el destino")
        val startMs = long(call, "startMs", 0)
        val durationMs = long(call, "durationMs", 30000)

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(image, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            throw IllegalStateException("No se pudo leer la carátula")
        }
        val (w, h) = outputSize(bounds.outWidth, bounds.outHeight)

        val imageItem = EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uri.fromFile(File(image)))
                .setMimeType(MimeTypes.IMAGE_PNG)
                .setImageDurationMs(durationMs)
                .build(),
        )
            .setFrameRate(30)
            .setEffects(
                Effects(
                    listOf(),
                    listOf(
                        Presentation.createForWidthAndHeight(
                            w,
                            h,
                            Presentation.LAYOUT_SCALE_TO_FIT,
                        ),
                    ),
                ),
            )
            .build()

        val composition = Composition.Builder(
            EditedMediaItemSequence(imageItem),
            EditedMediaItemSequence(audioItem(audio, startMs, durationMs)),
        ).build()
        export(context, composition, out, result)
    }

    private fun canvas(context: Context, call: MethodCall, result: MethodChannel.Result) {
        val overlayPath = call.argument<String>("overlay") ?: throw IllegalArgumentException("Falta la tarjeta")
        val video = call.argument<String>("video") ?: throw IllegalArgumentException("Falta el video")
        val audio = call.argument<String>("audio") ?: throw IllegalArgumentException("Falta la canción")
        val out = call.argument<String>("out") ?: throw IllegalArgumentException("Falta el destino")
        val clipStartMs = long(call, "clipStartMs", 0)
        val audioStartMs = long(call, "audioStartMs", 0)
        val durationMs = long(call, "durationMs", 15000)

        val decoded = BitmapFactory.decodeFile(overlayPath)
            ?: throw IllegalStateException("No se pudo leer la tarjeta")
        val (w, h) = outputSize(decoded.width, decoded.height)
        // La tarjeta (fondo transparente) del mismo tamaño que el video final.
        val overlay: Bitmap = if (decoded.width == w && decoded.height == h) {
            decoded
        } else {
            Bitmap.createScaledBitmap(decoded, w, h, true)
        }

        val videoItem = EditedMediaItem.Builder(
            MediaItem.Builder()
                .setUri(Uri.fromFile(File(video)))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(clipStartMs.coerceAtLeast(0))
                        .setEndPositionMs(clipStartMs.coerceAtLeast(0) + durationMs)
                        .build(),
                )
                .build(),
        )
            .setRemoveAudio(true)
            .setEffects(
                Effects(
                    listOf(),
                    listOf(
                        // El video llena la pantalla vertical (se recorta a los lados).
                        Presentation.createForWidthAndHeight(
                            w,
                            h,
                            Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP,
                        ),
                        OverlayEffect(
                            ImmutableList.of(BitmapOverlay.createStaticBitmapOverlay(overlay)),
                        ),
                    ),
                ),
            )
            .build()

        val composition = Composition.Builder(
            EditedMediaItemSequence(videoItem),
            EditedMediaItemSequence(audioItem(audio, audioStartMs, durationMs)),
        ).build()
        export(context, composition, out, result)
    }

    private fun export(
        context: Context,
        composition: Composition,
        out: String,
        result: MethodChannel.Result,
    ) {
        main.post {
            try {
                File(out).delete()
                val transformer = Transformer.Builder(context)
                    .setVideoMimeType(MimeTypes.VIDEO_H264)
                    .setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(
                            composition: Composition,
                            exportResult: ExportResult,
                        ) {
                            active = null
                            result.success(out)
                        }

                        override fun onError(
                            composition: Composition,
                            exportResult: ExportResult,
                            exportException: ExportException,
                        ) {
                            active = null
                            result.error(
                                "share_video",
                                "Android no pudo armar el video (${exportException.errorCodeName})",
                                null,
                            )
                        }
                    })
                    .build()
                active = transformer
                transformer.start(composition, out)
            } catch (error: Exception) {
                active = null
                result.error("share_video", error.message ?: "$error", null)
            }
        }
    }
}
