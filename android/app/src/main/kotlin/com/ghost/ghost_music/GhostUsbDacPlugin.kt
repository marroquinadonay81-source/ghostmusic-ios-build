package com.ghost.ghost_music

import android.app.Activity
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * GhostMusic: DAC USB bit-perfect (Android 14+).
 *
 * Le pide a Android que la salida USB use exactamente el formato de la
 * canción (misma frecuencia y bits), sin mezclar ni remuestrear. Así el DAC
 * recibe el audio tal cual lo entrega el reproductor.
 */
object GhostUsbDacPlugin {
    private const val CHANNEL = "ghost_music/usb_dac"
    private var channel: MethodChannel? = null
    private var audio: AudioManager? = null
    private val handler = Handler(Looper.getMainLooper())
    private var callbackRegistered = false

    private var activeRate = 0
    private var activeEncoding = 0
    private var activeDeviceId = 0

    private val mediaAttributes: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
            val usbAdded = addedDevices.any { isUsb(it) }
            if (!usbAdded) {
                changed()
                return
            }
            // GhostMusic: al volver a conectar el DAC, Android tarda un poco
            // en dejarlo listo y a veces todavía no ofrece sus formatos. Se
            // limpia cualquier ajuste viejo y se avisa varias veces, para que
            // la app lo vuelva a tomar sin reiniciar el teléfono.
            activeRate = 0
            activeEncoding = 0
            activeDeviceId = 0
            for (device in addedDevices.filter { isUsb(it) }) clearPreference(device)
            changed()
            for (delay in longArrayOf(400L, 1200L, 2500L, 5000L)) {
                handler.postDelayed({ changed() }, delay)
            }
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
            if (removedDevices.any { it.id == activeDeviceId || isUsb(it) }) {
                activeRate = 0
                activeEncoding = 0
                activeDeviceId = 0
            }
            changed()
        }
    }

    private fun isUsb(device: AudioDeviceInfo): Boolean =
        device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
            device.type == AudioDeviceInfo.TYPE_USB_HEADSET

    private fun clearPreference(device: AudioDeviceInfo) {
        val manager = audio ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        try {
            manager.clearPreferredMixerAttributes(mediaAttributes, device)
        } catch (_: Throwable) {
        }
    }

    fun register(engine: FlutterEngine, activity: Activity) {
        audio = activity.applicationContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        if (!callbackRegistered) {
            audio?.registerAudioDeviceCallback(deviceCallback, handler)
            callbackRegistered = true
        }
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "status" -> result.success(status())
                    "enable" -> {
                        val rate = call.argument<Int>("sampleRate") ?: 48000
                        result.success(enable(rate))
                    }
                    "disable" -> {
                        disable()
                        result.success(status())
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("usb_dac", error.message, null)
            }
        }
    }

    private fun changed() {
        handler.post { channel?.invokeMethod("changed", status()) }
    }

    private fun usbDevices(): List<AudioDeviceInfo> {
        val manager = audio ?: return emptyList()
        return manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsb(it) }
    }

    private fun encodingName(encoding: Int): String = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> "16-bit"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "24-bit"
        AudioFormat.ENCODING_PCM_32BIT -> "32-bit"
        AudioFormat.ENCODING_PCM_FLOAT -> "32-bit float"
        AudioFormat.ENCODING_PCM_8BIT -> "8-bit"
        else -> "formato $encoding"
    }

    private fun status(): Map<String, Any?> {
        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
        val device = usbDevices().firstOrNull()
        val info = HashMap<String, Any?>()
        info["sdk"] = Build.VERSION.SDK_INT
        info["supported"] = supported
        info["active"] = activeRate > 0 && device != null && device.id == activeDeviceId
        info["rate"] = activeRate
        info["bits"] = if (activeEncoding == 0) "" else encodingName(activeEncoding)
        if (device != null) {
            info["device"] = device.productName?.toString() ?: "DAC USB"
            info["rates"] = device.sampleRates.toList().sorted()
            info["bitPerfect"] = if (supported) bitPerfectFormats(device) else emptyList<String>()
        }
        return info
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun bitPerfectOptions(device: AudioDeviceInfo): List<AudioMixerAttributes> {
        val manager = audio ?: return emptyList()
        return try {
            manager.getSupportedMixerAttributes(device).filter {
                it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
            }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun bitPerfectFormats(device: AudioDeviceInfo): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return emptyList()
        return bitPerfectOptions(device)
            .map { "${it.format.sampleRate / 1000.0} kHz · ${encodingName(it.format.encoding)}" }
            .distinct()
    }

    private fun enable(rate: Int): Map<String, Any?> {
        val result = HashMap<String, Any?>()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            result["ok"] = false
            result["reason"] = "old"
            return result
        }
        val device = usbDevices().firstOrNull()
        if (device == null) {
            result["ok"] = false
            result["reason"] = "nodac"
            return result
        }
        val options = bitPerfectOptions(device)
        if (options.isEmpty()) {
            result["ok"] = false
            result["reason"] = "nobitperfect"
            return result
        }
        fun stereo(a: AudioMixerAttributes) =
            a.format.channelCount == 2 || a.format.channelMask == AudioFormat.CHANNEL_OUT_STEREO
        // El reproductor entrega PCM de 16 bits: ese es el formato exacto.
        val chosen = options.firstOrNull {
            it.format.sampleRate == rate && it.format.encoding == AudioFormat.ENCODING_PCM_16BIT && stereo(it)
        } ?: options.firstOrNull {
            it.format.sampleRate == rate && it.format.encoding == AudioFormat.ENCODING_PCM_16BIT
        } ?: options.firstOrNull { it.format.sampleRate == rate }
            ?: options.minByOrNull { kotlin.math.abs(it.format.sampleRate - rate) }!!
        val manager = audio!!
        // Si el ajuste viejo quedó pegado (por ejemplo, de antes de
        // desconectar el DAC), se limpia antes de poner el nuevo.
        if (device.id != activeDeviceId) clearPreference(device)
        val ok = try {
            manager.setPreferredMixerAttributes(mediaAttributes, device, chosen)
        } catch (_: Throwable) {
            false
        }
        if (ok) {
            activeRate = chosen.format.sampleRate
            activeEncoding = chosen.format.encoding
            activeDeviceId = device.id
        }
        result["ok"] = ok
        result["rate"] = chosen.format.sampleRate
        result["bits"] = encodingName(chosen.format.encoding)
        result["exact"] = chosen.format.sampleRate == rate &&
            chosen.format.encoding == AudioFormat.ENCODING_PCM_16BIT
        result["status"] = status()
        return result
    }

    private fun disable() {
        val manager = audio ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            for (device in usbDevices()) {
                try {
                    manager.clearPreferredMixerAttributes(mediaAttributes, device)
                } catch (_: Throwable) {
                }
            }
        }
        activeRate = 0
        activeEncoding = 0
        activeDeviceId = 0
    }
}
