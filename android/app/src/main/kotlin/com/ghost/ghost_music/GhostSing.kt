package com.ghost.ghost_music

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.MirrorMode
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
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
import com.ryanheise.just_audio.GhostKaraokeAudioProcessor
import com.ryanheise.just_audio.GhostSingTap
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.ShortBuffer
import java.nio.channels.FileChannel
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * GhostMusic: "Cantar con cámara" en Android (como Selfie Sing de Apple
 * Music). La cámara de enfrente te graba mientras pasa la letra; al terminar
 * se arma un video con tu cámara, tu voz (con efecto), la música sin voz y la
 * letra encima.
 *
 * Graba desde donde va la canción (no la regresa al inicio): el reproductor
 * avisa en qué segundo va cada pedazo de música y cuándo se oye.
 */
object GhostSingPlugin {
    var channel: MethodChannel? = null
    val main = Handler(Looper.getMainLooper())

    // Lo que manda Dart (canción, letra y reloj).
    var title = ""
    var artist = ""
    var lines: List<Pair<Double, String>> = emptyList()
    var basePos = 0.0
    var baseNs = System.nanoTime()
    var playing = false
    var vocals = 0.15f

    var activity: GhostSingActivity? = null

    fun register(engine: FlutterEngine, host: Activity) {
        val sing = MethodChannel(engine.dartExecutor.binaryMessenger, "ghost_music/sing")
        channel = sing
        sing.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "singOpen" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        val newTitle = args["title"] as? String ?: ""
                        val newArtist = args["artist"] as? String ?: ""
                        val changed = newTitle != title || newArtist != artist
                        title = newTitle
                        artist = newArtist
                        val parsed = ArrayList<Pair<Double, String>>()
                        (args["lines"] as? List<*>)?.forEach { item ->
                            val pair = item as? List<*> ?: return@forEach
                            if (pair.size < 2) return@forEach
                            val time = (pair[0] as? Number)?.toDouble() ?: return@forEach
                            val text = (pair[1] as? String)?.trim() ?: return@forEach
                            parsed.add(Pair(time, text))
                        }
                        parsed.sortBy { it.first }
                        lines = parsed
                        (args["vocals"] as? Number)?.let { vocals = it.toFloat() }
                        sync(
                            (args["position"] as? Number)?.toDouble() ?: basePos,
                            args["playing"] as? Boolean ?: playing,
                        )
                        val open = activity
                        if (open == null) {
                            host.startActivity(Intent(host, GhostSingActivity::class.java))
                        } else {
                            open.onSongChanged(changed)
                        }
                        result.success(null)
                    }
                    "singSync" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                        sync(
                            (args["position"] as? Number)?.toDouble() ?: 0.0,
                            args["playing"] as? Boolean ?: false,
                        )
                        result.success(null)
                    }
                    "singDismiss" -> {
                        activity?.closeSing()
                        result.success(null)
                    }
                    "isSupported" -> result.success(true)
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("sing", error.message ?: "$error", null)
            }
        }
    }

    private fun sync(position: Double, nowPlaying: Boolean) {
        val now = System.nanoTime()
        val open = activity
        if (open != null && !open.acceptSync(position, nowPlaying, now)) return
        basePos = position
        baseNs = now
        playing = nowPlaying
    }

    fun currentPosition(): Double =
        if (playing) basePos + (System.nanoTime() - baseNs) / 1e9 else basePos

    fun send(method: String, value: Any? = null) {
        main.post { channel?.invokeMethod(method, value) }
    }
}

/** Botón rojo de grabar (círculo; cuadrito mientras graba). */
private class GhostRecordButton(context: Context) : View(context) {
    var recording = false
        set(value) {
            field = value
            invalidate()
        }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.WHITE
    }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(255, 59, 48) }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val size = min(width, height).toFloat()
        val cx = width / 2f
        val cy = height / 2f
        ring.strokeWidth = size * 0.07f
        canvas.drawCircle(cx, cy, size / 2f - ring.strokeWidth, ring)
        if (recording) {
            val half = size * 0.18f
            canvas.drawRoundRect(cx - half, cy - half, cx + half, cy + half, size * 0.06f, size * 0.06f, dot)
        } else {
            canvas.drawCircle(cx, cy, size * 0.38f, dot)
        }
    }
}

@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
class GhostSingActivity : ComponentActivity() {
    private val handler = Handler(Looper.getMainLooper())
    private val effectNames = listOf("Sin efecto", "Eco", "Estudio", "Estadio", "Radio")

    private lateinit var previewView: PreviewView
    private lateinit var titleLabel: TextView
    private lateinit var timeLabel: TextView
    private lateinit var currentLabel: TextView
    private lateinit var nextLabel: TextView
    private lateinit var hintLabel: TextView
    private lateinit var effectButton: TextView
    private lateinit var recordButton: GhostRecordButton
    private lateinit var vocalsBar: SeekBar
    private lateinit var busyView: LinearLayout

    private var videoCapture: VideoCapture<Recorder>? = null
    private var recording: Recording? = null
    private var effect = 0
    private var shownIndex = -2
    private var busy = false

    // Grabación.
    private var isRecording = false
    private var awaitingRestart = false
    private var sawPlaying = false
    private var recordStartNs = 0L
    private var videoStartNs = 0L
    private var anchorPos = Double.NaN
    private var anchorNs = 0L
    private var videoFile: File? = null
    private var micFile: File? = null
    private var musicFile: File? = null
    @Volatile private var micRunning = false
    @Volatile private var micStartNs = 0L
    private var micRate = 48000
    private var micThread: Thread? = null
    @Volatile private var musicRunning = false
    private var musicThread: Thread? = null
    private var discardOnFinalize = false

    private val ticker = object : Runnable {
        override fun run() {
            tick()
            handler.postDelayed(this, 50)
        }
    }

    private fun dp(value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics).toInt()

    private fun pill(color: Int): GradientDrawable = GradientDrawable().apply {
        cornerRadius = dp(22f).toFloat()
        setColor(color)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        GhostSingPlugin.activity = this
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)

        val root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        previewView = PreviewView(this).apply {
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        root.addView(previewView, FrameLayout.LayoutParams(-1, -1))

        // Sombras arriba y abajo para que se lea la letra.
        root.addView(View(this).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(Color.argb(150, 0, 0, 0), Color.TRANSPARENT),
            )
        }, FrameLayout.LayoutParams(-1, dp(170f), Gravity.TOP))
        root.addView(View(this).apply {
            background = GradientDrawable(
                GradientDrawable.Orientation.BOTTOM_TOP,
                intArrayOf(Color.argb(190, 0, 0, 0), Color.TRANSPARENT),
            )
        }, FrameLayout.LayoutParams(-1, -1).apply { topMargin = resources.displayMetrics.heightPixels / 2 })

        val top = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16f), dp(36f), dp(16f), 0)
        }
        val close = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.WHITE)
            background = pill(Color.argb(90, 0, 0, 0))
            setOnClickListener { closeSing() }
        }
        top.addView(close, LinearLayout.LayoutParams(dp(42f), dp(42f)))
        titleLabel = TextView(this).apply {
            setTextColor(Color.argb(230, 255, 255, 255))
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setPadding(dp(12f), 0, 0, 0)
        }
        top.addView(titleLabel, LinearLayout.LayoutParams(0, -2, 1f))
        root.addView(top, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))

        timeLabel = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = pill(Color.rgb(255, 59, 48))
            setPadding(dp(12f), dp(3f), dp(12f), dp(3f))
            visibility = View.GONE
        }
        root.addView(timeLabel, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply {
            topMargin = dp(92f)
        })

        val bottom = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(24f), 0, dp(24f), dp(28f))
        }
        currentLabel = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 28f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
            maxLines = 3
            setShadowLayer(14f, 0f, 0f, Color.BLACK)
        }
        bottom.addView(currentLabel, LinearLayout.LayoutParams(-1, -2))
        nextLabel = TextView(this).apply {
            setTextColor(Color.argb(140, 255, 255, 255))
            textSize = 19f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            maxLines = 2
            setShadowLayer(10f, 0f, 0f, Color.BLACK)
            setPadding(0, dp(8f), 0, dp(18f))
        }
        bottom.addView(nextLabel, LinearLayout.LayoutParams(-1, -2))
        hintLabel = TextView(this).apply {
            text = "🎧 Con audífonos tu voz queda más limpia"
            setTextColor(Color.argb(190, 255, 255, 255))
            textSize = 12f
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, dp(12f))
        }
        bottom.addView(hintLabel, LinearLayout.LayoutParams(-1, -2))

        val vocalsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, 0, 0, dp(16f))
        }
        vocalsRow.addView(TextView(this).apply {
            text = "Voz"
            setTextColor(Color.WHITE)
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
        }, LinearLayout.LayoutParams(-2, -2))
        vocalsBar = SeekBar(this).apply {
            max = 90
            progress = (GhostSingPlugin.vocals * 100).toInt().coerceIn(0, 90)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(bar: SeekBar?, value: Int, fromUser: Boolean) {
                    if (!fromUser) return
                    GhostKaraokeAudioProcessor.setEnabled(true)
                    GhostKaraokeAudioProcessor.setVocals(value / 100f)
                }

                override fun onStartTrackingTouch(bar: SeekBar?) {}

                override fun onStopTrackingTouch(bar: SeekBar?) {
                    val value = (bar?.progress ?: 15) / 100f
                    GhostSingPlugin.vocals = value
                    GhostSingPlugin.send("singVocals", value.toDouble())
                }
            })
        }
        vocalsRow.addView(vocalsBar, LinearLayout.LayoutParams(0, -2, 1f))
        bottom.addView(vocalsRow, LinearLayout.LayoutParams(-1, -2))

        val controls = FrameLayout(this)
        effectButton = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = pill(Color.argb(110, 0, 0, 0))
            setPadding(dp(14f), dp(9f), dp(14f), dp(9f))
            setOnClickListener {
                if (!isRecording) {
                    effect = (effect + 1) % effectNames.size
                    refreshEffect()
                }
            }
        }
        controls.addView(effectButton, FrameLayout.LayoutParams(-2, -2, Gravity.START or Gravity.CENTER_VERTICAL))
        recordButton = GhostRecordButton(this).apply {
            setOnClickListener { recordTapped() }
        }
        controls.addView(recordButton, FrameLayout.LayoutParams(dp(76f), dp(76f), Gravity.CENTER))
        bottom.addView(controls, LinearLayout.LayoutParams(-1, dp(80f)))
        root.addView(bottom, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM))

        busyView = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.argb(160, 0, 0, 0))
            visibility = View.GONE
            isClickable = true
            addView(ProgressBar(this@GhostSingActivity), LinearLayout.LayoutParams(dp(56f), dp(56f)))
            addView(TextView(this@GhostSingActivity).apply {
                text = "Armando tu video…"
                setTextColor(Color.WHITE)
                textSize = 16f
                typeface = Typeface.DEFAULT_BOLD
                setPadding(0, dp(14f), 0, 0)
            })
        }
        root.addView(busyView, FrameLayout.LayoutParams(-1, -1))

        setContentView(root)
        refreshEffect()
        onSongChanged(false)
        handler.post(ticker)
        if (!hasPermissions()) askPermissions()
    }

    override fun onPause() {
        super.onPause()
        // Si salís de la pantalla, la grabación termina con lo que hay.
        if (isRecording) stopRecording(discard = false)
    }

    override fun onDestroy() {
        handler.removeCallbacks(ticker)
        if (isRecording) stopRecording(discard = true)
        if (GhostSingPlugin.activity === this) GhostSingPlugin.activity = null
        GhostSingPlugin.send("singClosed")
        super.onDestroy()
    }

    fun closeSing() {
        if (isRecording) stopRecording(discard = true)
        finish()
    }

    fun onSongChanged(changed: Boolean) {
        if (changed && isRecording && !awaitingRestart) stopRecording(discard = false)
        val title = GhostSingPlugin.title
        val artist = GhostSingPlugin.artist
        if (::titleLabel.isInitialized) {
            titleLabel.text = if (artist.isEmpty()) title else "$title · $artist"
            vocalsBar.progress = (GhostSingPlugin.vocals * 100).toInt().coerceIn(0, 90)
        }
        shownIndex = -2
    }

    /** Dart mandó la posición. false = ya se manejó aquí. */
    fun acceptSync(position: Double, nowPlaying: Boolean, now: Long): Boolean {
        if (!isRecording) return true
        if (awaitingRestart) {
            // Esperando que la canción vuelva al inicio.
            if (nowPlaying && position < 3.0) {
                awaitingRestart = false
                sawPlaying = true
                anchorPos = position
                anchorNs = now
            }
            return true
        }
        val plugin = GhostSingPlugin
        if (sawPlaying && !nowPlaying) {
            plugin.basePos = position
            plugin.baseNs = now
            plugin.playing = false
            stopRecording(discard = false)
            return false
        }
        if (plugin.playing && nowPlaying) {
            val expected = plugin.basePos + (now - plugin.baseNs) / 1e9
            if (abs(position - expected) > 2.5) {
                plugin.basePos = position
                plugin.baseNs = now
                stopRecording(discard = false)
                return false
            }
        }
        if (nowPlaying) {
            anchorPos = position
            anchorNs = now
        }
        return true
    }

    private fun refreshEffect() {
        effectButton.text = "🎙 ${effectNames[effect]}"
    }

    private fun tick() {
        val pos = GhostSingPlugin.currentPosition()
        val list = GhostSingPlugin.lines
        var index = -1
        for (i in list.indices) {
            if (list[i].first <= pos + 0.05) index = i else break
        }
        if (index != shownIndex) {
            shownIndex = index
            when {
                list.isEmpty() -> {
                    currentLabel.text = "Esta canción no tiene letra sincronizada"
                    nextLabel.text = ""
                }
                index < 0 -> {
                    currentLabel.text = "♪"
                    nextLabel.text = list.first().second
                }
                else -> {
                    currentLabel.text = list[index].second.ifEmpty { "♪" }
                    nextLabel.text = if (index + 1 < list.size) list[index + 1].second else ""
                }
            }
            currentLabel.alpha = 0f
            currentLabel.animate().alpha(1f).setDuration(220).start()
        }
        if (isRecording) {
            val seconds = ((System.nanoTime() - recordStartNs) / 1_000_000_000L).toInt()
            timeLabel.text = String.format("● %d:%02d", seconds / 60, seconds % 60)
        }
    }

    // ---------------------------------------------------------------- Cámara

    private fun hasPermissions(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun askPermissions() {
        askedOnce = true
        requestPermissions(arrayOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO), 4021)
    }

    private var askedOnce = false

    override fun onResume() {
        super.onResume()
        // Al volver del permiso: si ya lo diste, se abre la cámara.
        if (videoCapture != null) return
        if (hasPermissions()) {
            startCamera()
        } else if (askedOnce) {
            hintLabel.text = "Dale permiso a la cámara y al micrófono para grabarte"
            recordButton.alpha = 0.4f
        }
    }

    private var cameraStarting = false

    private fun startCamera() {
        if (cameraStarting) return
        cameraStarting = true
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            try {
                val provider = future.get()
                val preview = Preview.Builder().build()
                preview.setSurfaceProvider(previewView.surfaceProvider)
                val recorder = Recorder.Builder()
                    .setQualitySelector(
                        QualitySelector.from(
                            Quality.HD,
                            FallbackStrategy.lowerQualityOrHigherThan(Quality.SD),
                        ),
                    )
                    .build()
                val capture = VideoCapture.Builder(recorder)
                    .setMirrorMode(MirrorMode.MIRROR_MODE_ON_FRONT_ONLY)
                    .build()
                provider.unbindAll()
                provider.bindToLifecycle(this, CameraSelector.DEFAULT_FRONT_CAMERA, preview, capture)
                videoCapture = capture
                recordButton.alpha = 1f
            } catch (error: Exception) {
                cameraStarting = false
                hintLabel.text = "No se pudo abrir la cámara de enfrente"
                recordButton.alpha = 0.4f
            }
        }, ContextCompat.getMainExecutor(this))
    }

    // -------------------------------------------------------------- Grabar

    private fun recordTapped() {
        if (busy) return
        if (isRecording) {
            stopRecording(discard = false)
            return
        }
        if (!hasPermissions()) {
            askPermissions()
            return
        }
        startRecording()
    }

    @SuppressLint("MissingPermission")
    private fun startRecording() {
        val capture = videoCapture ?: return
        val dir = File(cacheDir, "ghost_sing").apply { mkdirs() }
        val video = File(dir, "camara.mp4").apply { delete() }
        val mic = File(dir, "voz.pcm").apply { delete() }
        val music = File(dir, "musica.pcm").apply { delete() }
        videoFile = video
        micFile = mic
        musicFile = music

        // Micrófono.
        micRate = 48000
        val minBuffer = AudioRecord.getMinBufferSize(micRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (minBuffer <= 0) {
            hintLabel.text = "No se pudo abrir el micrófono"
            return
        }
        val record = try {
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                micRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minBuffer * 4,
            )
        } catch (error: Exception) {
            null
        }
        if (record == null || record.state != AudioRecord.STATE_INITIALIZED) {
            record?.release()
            hintLabel.text = "No se pudo abrir el micrófono"
            return
        }
        micStartNs = 0L
        micRunning = true
        micThread = thread(name = "ghost-sing-mic") {
            val buffer = ShortArray(2048)
            val bytes = ByteBuffer.allocate(buffer.size * 2).order(ByteOrder.LITTLE_ENDIAN)
            val stamp = AudioTimestamp()
            try {
                BufferedOutputStream(FileOutputStream(mic)).use { out ->
                    record.startRecording()
                    while (micRunning) {
                        val read = record.read(buffer, 0, buffer.size)
                        if (read <= 0) continue
                        if (micStartNs == 0L) {
                            micStartNs = if (record.getTimestamp(stamp, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS) {
                                stamp.nanoTime - (stamp.framePosition * 1_000_000_000L / micRate)
                            } else {
                                System.nanoTime() - read * 1_000_000_000L / micRate
                            }
                        }
                        bytes.clear()
                        for (i in 0 until read) bytes.putShort(buffer[i])
                        out.write(bytes.array(), 0, read * 2)
                    }
                }
            } catch (_: Exception) {
            } finally {
                try { record.stop() } catch (_: Exception) {}
                record.release()
            }
        }

        // Música (sale del reproductor, ya sin voz).
        GhostSingTap.arm()
        musicRunning = true
        musicThread = thread(name = "ghost-sing-music") {
            try {
                BufferedOutputStream(FileOutputStream(music)).use { out ->
                    while (true) {
                        val running = musicRunning
                        val chunk = GhostSingTap.drain()
                        if (chunk.isNotEmpty()) {
                            val bytes = ByteBuffer.allocate(chunk.size * 2).order(ByteOrder.LITTLE_ENDIAN)
                            for (v in chunk) {
                                bytes.putShort((max(-1f, min(1f, v)) * 32767f).toInt().toShort())
                            }
                            out.write(bytes.array())
                        }
                        if (!running) break
                        Thread.sleep(80)
                    }
                }
            } catch (_: Exception) {
            }
        }
        // Graba desde donde va. Si estaba en pausa, que suene.
        if (!GhostSingPlugin.playing) GhostSingPlugin.send("singPlay")

        // Cámara (sin sonido: el sonido lo armamos nosotros).
        videoStartNs = 0L
        discardOnFinalize = false
        recording = capture.output
            .prepareRecording(this, FileOutputOptions.Builder(video).build())
            .start(ContextCompat.getMainExecutor(this)) { event ->
                when (event) {
                    is VideoRecordEvent.Start -> videoStartNs = System.nanoTime()
                    is VideoRecordEvent.Finalize -> onVideoFinalized(event)
                    else -> {}
                }
            }

        isRecording = true
        awaitingRestart = false
        sawPlaying = GhostSingPlugin.playing
        anchorPos = if (GhostSingPlugin.playing) GhostSingPlugin.basePos else Double.NaN
        anchorNs = GhostSingPlugin.baseNs
        recordStartNs = System.nanoTime()
        recordButton.recording = true
        hintLabel.animate().alpha(0f).setDuration(200).start()
        effectButton.alpha = 0.5f
        timeLabel.text = "● 0:00"
        timeLabel.visibility = View.VISIBLE
    }

    private fun stopRecording(discard: Boolean) {
        if (!isRecording) return
        isRecording = false
        discardOnFinalize = discard
        micRunning = false
        musicRunning = false
        GhostSingTap.disarm()
        recordButton.recording = false
        hintLabel.animate().alpha(1f).setDuration(200).start()
        effectButton.alpha = 1f
        timeLabel.visibility = View.GONE
        if (!discard) {
            busy = true
            busyView.visibility = View.VISIBLE
        }
        val active = recording
        recording = null
        if (active == null) {
            finishBusy(null, "No se pudo grabar. Probá otra vez.")
        } else {
            active.stop()
        }
    }

    private fun onVideoFinalized(event: VideoRecordEvent.Finalize) {
        val discard = discardOnFinalize
        val video = videoFile
        val ok = video != null && video.exists() && video.length() > 0 &&
            (!event.hasError() || event.error == VideoRecordEvent.Finalize.ERROR_SOURCE_INACTIVE)
        if (discard) return
        if (!ok || video == null) {
            finishBusy(null, "No se pudo guardar la grabación.")
            return
        }
        val songAtVideoStart = if (anchorPos.isNaN() || videoStartNs == 0L) {
            Double.NaN
        } else {
            anchorPos + (videoStartNs - anchorNs) / 1e9
        }
        val micOffset = if (micStartNs == 0L || videoStartNs == 0L) 0.0 else (micStartNs - videoStartNs) / 1e9
        // Cuándo se oyó la primera parte de la música guardada, respecto al video.
        val musicStartNs = GhostSingTap.musicStartNanos()
        val musicOffset = if (musicStartNs == 0L || videoStartNs == 0L) Double.NaN else (musicStartNs - videoStartNs) / 1e9
        val chosen = effect
        val lyricLines = GhostSingPlugin.lines
        val title = GhostSingPlugin.title
        val artist = GhostSingPlugin.artist
        val musicRate = GhostSingTap.sampleRate()
        thread(name = "ghost-sing-mix") {
            // Que terminen de escribir la voz y la música.
            try { micThread?.join(3000) } catch (_: Exception) {}
            try { musicThread?.join(3000) } catch (_: Exception) {}
            val info = GhostSingMedia.videoInfo(video)
            val wav = File(video.parentFile, "mezcla.wav")
            val mixed = try {
                GhostSingMedia.mix(
                    out = wav,
                    durationSec = info.durationSec,
                    music = musicFile,
                    musicRate = musicRate,
                    musicOffset = if (musicOffset.isNaN()) 0.0 else musicOffset,
                    hasMusicTiming = !musicOffset.isNaN(),
                    mic = micFile,
                    micRate = micRate,
                    micOffset = micOffset,
                    effect = chosen,
                )
            } catch (_: Exception) {
                false
            }
            GhostSingPlugin.main.post {
                if (!mixed) {
                    finishBusy(null, "No se pudo armar el sonido del video.")
                    return@post
                }
                compose(video, wav, info, lyricLines, songAtVideoStart, title, artist)
            }
        }
    }

    private var transformer: Transformer? = null

    private fun compose(
        video: File,
        wav: File,
        info: GhostSingMedia.VideoInfo,
        lyricLines: List<Pair<Double, String>>,
        songAtVideoStart: Double,
        title: String,
        artist: String,
    ) {
        val out = File(getExternalFilesDir(null) ?: cacheDir, "GhostMusic-Karaoke-${System.currentTimeMillis()}.mp4")
        try {
            val width = (info.width / 2) * 2
            val height = (info.height / 2) * 2
            val overlay = GhostSingLyricsOverlay(width, height, lyricLines, songAtVideoStart, title, artist)
            val videoItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(video)))
                .setRemoveAudio(true)
                .setEffects(
                    Effects(
                        listOf(),
                        listOf(
                            Presentation.createForWidthAndHeight(width, height, Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP),
                            OverlayEffect(ImmutableList.of(overlay)),
                        ),
                    ),
                )
                .build()
            val audioItem = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(wav)))
                .setRemoveVideo(true)
                .build()
            val composition = Composition.Builder(
                EditedMediaItemSequence(videoItem),
                EditedMediaItemSequence(audioItem),
            ).build()
            val builder = Transformer.Builder(this)
                .setVideoMimeType(MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        transformer = null
                        finishBusy(out, null)
                    }

                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        transformer = null
                        finishBusy(null, "Android no pudo armar el video (${exportException.errorCodeName})")
                    }
                })
            val t = builder.build()
            transformer = t
            t.start(composition, out.absolutePath)
        } catch (error: Exception) {
            finishBusy(null, "No se pudo armar el video.")
        }
    }

    private fun finishBusy(file: File?, message: String?) {
        busy = false
        busyView.visibility = View.GONE
        if (isFinishing || isDestroyed) return
        if (message != null || file == null) {
            AlertDialog.Builder(this).setMessage(message ?: "No se pudo armar el video.").setPositiveButton("OK", null).show()
            return
        }
        AlertDialog.Builder(this)
            .setTitle("¡Listo tu karaoke! 🎤")
            .setItems(arrayOf("Guardar en la galería", "Compartir", "Descartar")) { _, which ->
                when (which) {
                    0 -> save(file) { uri ->
                        toastLike(if (uri != null) "Guardado en la galería ✅" else "No se pudo guardar en la galería")
                    }
                    1 -> save(file) { uri ->
                        if (uri == null) {
                            toastLike("No se pudo preparar el video para compartir")
                        } else {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "video/mp4"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(send, "Compartir karaoke"))
                        }
                    }
                    else -> file.delete()
                }
            }
            .show()
    }

    private fun toastLike(text: String) {
        if (isFinishing || isDestroyed) return
        AlertDialog.Builder(this).setMessage(text).setPositiveButton("OK", null).show()
    }

    private var savedUri: Uri? = null

    /** Lo pasa a la galería (Películas › GhostMusic). */
    private fun save(file: File, done: (Uri?) -> Unit) {
        savedUri?.let {
            done(it)
            return
        }
        thread(name = "ghost-sing-save") {
            var uri: Uri? = null
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val values = ContentValues().apply {
                        put(MediaStore.Video.Media.DISPLAY_NAME, file.name)
                        put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                        put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/GhostMusic")
                        put(MediaStore.Video.Media.IS_PENDING, 1)
                    }
                    val target = contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                    if (target != null) {
                        contentResolver.openOutputStream(target)?.use { out ->
                            file.inputStream().use { it.copyTo(out) }
                        }
                        values.clear()
                        values.put(MediaStore.Video.Media.IS_PENDING, 0)
                        contentResolver.update(target, values, null, null)
                        uri = target
                    }
                    GhostSingPlugin.main.post {
                        savedUri = uri
                        done(uri)
                    }
                } else {
                    @Suppress("DEPRECATION")
                    val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), "GhostMusic")
                    dir.mkdirs()
                    val dest = File(dir, file.name)
                    file.copyTo(dest, overwrite = true)
                    MediaScannerConnection.scanFile(this, arrayOf(dest.absolutePath), arrayOf("video/mp4")) { _, scanned ->
                        GhostSingPlugin.main.post {
                            savedUri = scanned
                            done(scanned)
                        }
                    }
                }
            } catch (_: Exception) {
                GhostSingPlugin.main.post { done(null) }
            }
        }
    }
}

/** La letra encima del video (se dibuja de nuevo solo cuando cambia la línea). */
@androidx.annotation.OptIn(markerClass = [UnstableApi::class])
private class GhostSingLyricsOverlay(
    private val width: Int,
    private val height: Int,
    private val lines: List<Pair<Double, String>>,
    private val songAtVideoStart: Double,
    private val title: String,
    private val artist: String,
) : BitmapOverlay() {
    private var lastIndex = Int.MIN_VALUE
    private var bitmap: Bitmap? = null

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val index = if (songAtVideoStart.isNaN()) {
            -2
        } else {
            val songTime = presentationTimeUs / 1e6 + songAtVideoStart
            var found = -1
            for (i in lines.indices) {
                if (lines[i].first <= songTime + 0.05) found = i else break
            }
            found
        }
        val cached = bitmap
        if (cached != null && index == lastIndex) return cached
        lastIndex = index
        val drawn = draw(index)
        bitmap = drawn
        return drawn
    }

    private fun layout(text: String, size: Float, alpha: Int, maxWidth: Int): StaticLayout {
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(alpha, 255, 255, 255)
            textSize = size
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setShadowLayer(size * 0.25f, 0f, 0f, Color.argb(200, 0, 0, 0))
        }
        @Suppress("DEPRECATION")
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            StaticLayout.Builder.obtain(text, 0, text.length, paint, maxWidth)
                .setAlignment(Layout.Alignment.ALIGN_CENTER)
                .setMaxLines(3)
                .build()
        } else {
            StaticLayout(text, paint, maxWidth, Layout.Alignment.ALIGN_CENTER, 1f, 0f, false)
        }
    }

    private fun draw(index: Int): Bitmap {
        val out = Bitmap.createBitmap(max(2, width), max(2, height), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val w = width.toFloat()
        val h = height.toFloat()
        val textWidth = (w * 0.86f).toInt()
        val left = w * 0.07f
        val header = if (artist.isEmpty()) "♪ $title" else "♪ $title · $artist"
        canvas.save()
        canvas.translate(left, h * 0.05f)
        layout(header, w * 0.035f, 230, textWidth).draw(canvas)
        canvas.restore()
        canvas.save()
        canvas.translate(left, h * 0.93f)
        layout("GhostMusic 🎤", w * 0.03f, 180, textWidth).draw(canvas)
        canvas.restore()
        if (index >= 0 && index < lines.size) {
            val current = lines[index].second
            if (current.isNotEmpty()) {
                canvas.save()
                canvas.translate(left, h * 0.6f)
                layout(current, w * 0.066f, 255, textWidth).draw(canvas)
                canvas.restore()
            }
            if (index + 1 < lines.size && lines[index + 1].second.isNotEmpty()) {
                canvas.save()
                canvas.translate(left, h * 0.78f)
                layout(lines[index + 1].second, w * 0.045f, 150, textWidth).draw(canvas)
                canvas.restore()
            }
        }
        return out
    }
}

/** Mezcla del sonido y datos del video. */
object GhostSingMedia {
    class VideoInfo(val width: Int, val height: Int, val durationSec: Double)

    fun videoInfo(file: File): VideoInfo {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.absolutePath)
            var w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 720
            var h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 1280
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (rotation == 90 || rotation == 270) {
                val t = w
                w = h
                h = t
            }
            val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            return VideoInfo(w, h, ms / 1000.0)
        } catch (_: Exception) {
            return VideoInfo(720, 1280, 0.0)
        } finally {
            try { retriever.release() } catch (_: Exception) {}
        }
    }

    private fun map(file: File?): ShortBuffer? {
        if (file == null || !file.exists() || file.length() < 4) return null
        RandomAccessFile(file, "r").use { raf ->
            val buffer = raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, raf.length())
            return buffer.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        }
    }

    /** Efecto para la voz (mismos nombres que en iPhone). */
    private class VoiceFx(private val effect: Int, rate: Int) {
        private val echo = FloatArray(max(1, (rate * 0.28).toInt()))
        private var echoPos = 0
        private val combLengths = when (effect) {
            2 -> intArrayOf(1116, 1188, 1277, 1356)
            else -> intArrayOf(1557, 1617, 1491, 1422)
        }.map { max(1, (it * rate / 44100f * (if (effect == 3) 1.6f else 1f)).toInt()) }
        private val combs = combLengths.map { FloatArray(it) }
        private val combPos = IntArray(4)
        private val allpass = listOf(FloatArray(max(1, 556 * rate / 44100)), FloatArray(max(1, 441 * rate / 44100)))
        private val allPos = IntArray(2)
        private val feedback = if (effect == 3) 0.84f else 0.74f
        private val wet = if (effect == 3) 0.38f else 0.22f
        // Radio: sin graves ni agudos.
        private val hp = coefficients(450f, rate, true)
        private val lp = coefficients(3200f, rate, false)
        private val zs = FloatArray(4)

        private fun coefficients(freq: Float, rate: Int, high: Boolean): FloatArray {
            val w0 = 2 * Math.PI * freq / rate
            val c = cos(w0)
            val alpha = sin(w0) / (2 * 0.7071)
            val a0 = 1 + alpha
            val b0 = (if (high) (1 + c) else (1 - c)) / 2 / a0
            val b1 = (if (high) -(1 + c) else (1 - c)) / a0
            return floatArrayOf(b0.toFloat(), b1.toFloat(), b0.toFloat(), (-2 * c / a0).toFloat(), ((1 - alpha) / a0).toFloat())
        }

        private fun biquad(x: Float, k: FloatArray, z: Int): Float {
            val y = k[0] * x + zs[z]
            zs[z] = k[1] * x - k[3] * y + zs[z + 1]
            zs[z + 1] = k[2] * x - k[4] * y
            return y
        }

        fun process(x: Float): Float {
            return when (effect) {
                1 -> {
                    val delayed = echo[echoPos]
                    echo[echoPos] = x + delayed * 0.35f
                    echoPos = (echoPos + 1) % echo.size
                    x + delayed * 0.3f
                }
                2, 3 -> {
                    var sum = 0f
                    for (i in 0 until 4) {
                        val line = combs[i]
                        val out = line[combPos[i]]
                        line[combPos[i]] = x + out * feedback
                        combPos[i] = (combPos[i] + 1) % line.size
                        sum += out
                    }
                    var y = sum * 0.25f
                    for (i in 0 until 2) {
                        val line = allpass[i]
                        val buffered = line[allPos[i]]
                        val out = -y + buffered
                        line[allPos[i]] = y + buffered * 0.5f
                        allPos[i] = (allPos[i] + 1) % line.size
                        y = out
                    }
                    x * (1 - wet * 0.5f) + y * wet
                }
                4 -> biquad(biquad(x, hp, 0), lp, 2) * 1.6f
                else -> x
            }
        }
    }

    private fun sample(buffer: ShortBuffer, index: Double, channels: Int, channel: Int): Float {
        if (index < 0) return 0f
        val i = floor(index).toLong()
        val frames = buffer.limit() / channels
        if (i + 1 >= frames) return 0f
        val frac = (index - i).toFloat()
        val a = buffer.get((i * channels + channel).toInt()) / 32768f
        val b = buffer.get(((i + 1) * channels + channel).toInt()) / 32768f
        return a + (b - a) * frac
    }

    /**
     * Arma un WAV del largo del video: música sin voz + tu voz con efecto.
     * [musicOffset]: segundo del video en que se oyó el inicio de la música
     * guardada.
     */
    fun mix(
        out: File,
        durationSec: Double,
        music: File?,
        musicRate: Int,
        musicOffset: Double,
        hasMusicTiming: Boolean,
        mic: File?,
        micRate: Int,
        micOffset: Double,
        effect: Int,
    ): Boolean {
        if (durationSec <= 0.3) return false
        val rate = if (musicRate > 0) musicRate else 48000
        val frames = (durationSec * rate).toLong()
        val musicBuffer = if (hasMusicTiming && musicRate > 0) map(music) else null
        val micBuffer = map(mic)
        val fx = VoiceFx(effect, rate)
        val dataBytes = frames * 4
        BufferedOutputStream(FileOutputStream(out), 1 shl 16).use { stream ->
            val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
            header.put("RIFF".toByteArray())
            header.putInt((36 + dataBytes).toInt())
            header.put("WAVE".toByteArray())
            header.put("fmt ".toByteArray())
            header.putInt(16)
            header.putShort(1)
            header.putShort(2)
            header.putInt(rate)
            header.putInt(rate * 4)
            header.putShort(4)
            header.putShort(16)
            header.put("data".toByteArray())
            header.putInt(dataBytes.toInt())
            stream.write(header.array())
            val chunk = ByteBuffer.allocate(4096 * 4).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until frames) {
                val t = i.toDouble() / rate
                var l = 0f
                var r = 0f
                if (musicBuffer != null) {
                    val pos = (t - musicOffset) * musicRate
                    l = sample(musicBuffer, pos, 2, 0) * 0.8f
                    r = sample(musicBuffer, pos, 2, 1) * 0.8f
                }
                if (micBuffer != null) {
                    val voice = fx.process(sample(micBuffer, (t - micOffset) * micRate, 1, 0))
                    l += voice
                    r += voice
                }
                chunk.putShort((max(-1f, min(1f, l)) * 32767f).toInt().toShort())
                chunk.putShort((max(-1f, min(1f, r)) * 32767f).toInt().toShort())
                if (!chunk.hasRemaining()) {
                    stream.write(chunk.array(), 0, chunk.position())
                    chunk.clear()
                }
            }
            if (chunk.position() > 0) stream.write(chunk.array(), 0, chunk.position())
        }
        return true
    }
}
