package com.ghost.ghost_music

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * GhostMusic: códec Bluetooth real (SBC, AAC, aptX, aptX HD, LDAC, LC3…).
 *
 * Android no lo da en su API pública: se lee por reflexión del perfil A2DP
 * (getCodecStatus) y también del aviso que manda el sistema cuando el códec
 * cambia (CODEC_CONFIG_CHANGED). Si no se puede, la app dice "Bluetooth".
 */
object GhostBtCodecPlugin {
    private const val CHANNEL = "ghost_music/bt_codec"
    private const val ACTION_CODEC_CHANGED =
        "android.bluetooth.a2dp.profile.action.CODEC_CONFIG_CHANGED"
    private const val EXTRA_CODEC_STATUS = "android.bluetooth.extra.CODEC_STATUS"
    private const val PERMISSION_CODE = 4129

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var activity: Activity? = null
    private var a2dp: BluetoothA2dp? = null
    private var lastStatus: Any? = null
    private var receiverRegistered = false
    private val handler = Handler(Looper.getMainLooper())

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == ACTION_CODEC_CHANGED) {
                @Suppress("DEPRECATION")
                val status: Any? = intent.extras?.get(EXTRA_CODEC_STATUS)
                if (status != null) lastStatus = status
            }
            handler.postDelayed({ channel?.invokeMethod("changed", null) }, 300)
        }
    }

    fun register(engine: FlutterEngine, activity: Activity) {
        this.activity = activity
        val ctx = activity.applicationContext
        appContext = ctx
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        if (!receiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(ACTION_CODEC_CHANGED)
                addAction(BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED)
                addAction(BluetoothA2dp.ACTION_PLAYING_STATE_CHANGED)
            }
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    ctx.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                } else {
                    @Suppress("UnspecifiedRegisterReceiverFlag")
                    ctx.registerReceiver(receiver, filter)
                }
                receiverRegistered = true
            } catch (_: Throwable) {
            }
        }
        connectProxy()
        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hasPermission" -> result.success(hasPermission())
                    "requestPermission" -> {
                        requestPermission()
                        result.success(null)
                    }
                    "codec" -> {
                        connectProxy()
                        result.success(readCodec())
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("bt_codec", error.message, null)
            }
        }
    }

    private fun hasPermission(): Boolean {
        val ctx = appContext ?: return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return ctx.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun requestPermission() {
        val act = activity ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || hasPermission()) return
        act.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), PERMISSION_CODE)
    }

    private fun connectProxy() {
        if (a2dp != null || !hasPermission()) return
        val ctx = appContext ?: return
        val adapter: BluetoothAdapter? =
            (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        try {
            adapter?.getProfileProxy(
                ctx,
                object : BluetoothProfile.ServiceListener {
                    override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                        if (profile == BluetoothProfile.A2DP) {
                            a2dp = proxy as BluetoothA2dp
                            channel?.invokeMethod("changed", null)
                        }
                    }

                    override fun onServiceDisconnected(profile: Int) {
                        if (profile == BluetoothProfile.A2DP) a2dp = null
                    }
                },
                BluetoothProfile.A2DP,
            )
        } catch (_: Throwable) {
        }
    }

    private fun activeDevice(proxy: BluetoothA2dp): BluetoothDevice? {
        try {
            val active = proxy.javaClass.getMethod("getActiveDevice").invoke(proxy)
            if (active is BluetoothDevice) return active
        } catch (_: Throwable) {
        }
        return try {
            proxy.connectedDevices.firstOrNull()
        } catch (_: Throwable) {
            null
        }
    }

    private fun statusFor(proxy: BluetoothA2dp, device: BluetoothDevice): Any? {
        try {
            return proxy.javaClass
                .getMethod("getCodecStatus", BluetoothDevice::class.java)
                .invoke(proxy, device)
        } catch (_: Throwable) {
        }
        return try {
            proxy.javaClass.getMethod("getCodecStatus").invoke(proxy)
        } catch (_: Throwable) {
            null
        }
    }

    private fun call(target: Any, name: String): Any? = try {
        target.javaClass.getMethod(name).invoke(target)
    } catch (_: Throwable) {
        null
    }

    private fun codecName(type: Int): String? = when (type) {
        0 -> "SBC"
        1 -> "AAC"
        2 -> "aptX"
        3 -> "aptX HD"
        4 -> "LDAC"
        5 -> "LC3"
        6 -> "Opus"
        else -> null
    }

    private fun rateHz(mask: Int): Int = when {
        mask and 0x20 != 0 -> 192000
        mask and 0x10 != 0 -> 176400
        mask and 0x08 != 0 -> 96000
        mask and 0x04 != 0 -> 88200
        mask and 0x02 != 0 -> 48000
        mask and 0x01 != 0 -> 44100
        else -> 0
    }

    private fun bits(mask: Int): Int = when {
        mask and 0x04 != 0 -> 32
        mask and 0x02 != 0 -> 24
        mask and 0x01 != 0 -> 16
        else -> 0
    }

    private fun readCodec(): Map<String, Any?>? {
        if (!hasPermission()) return mapOf("permission" to false)
        val proxy = a2dp
        var device: BluetoothDevice? = null
        var status: Any? = null
        if (proxy != null) {
            device = activeDevice(proxy)
            if (device != null) status = statusFor(proxy, device)
        }
        if (status == null) status = lastStatus
        if (status == null) return null
        lastStatus = status
        val config = call(status, "getCodecConfig") ?: return null
        val type = (call(config, "getCodecType") as? Number)?.toInt() ?: return null
        val name = codecName(type)
        val rate = rateHz((call(config, "getSampleRate") as? Number)?.toInt() ?: 0)
        val bitDepth = bits((call(config, "getBitsPerSample") as? Number)?.toInt() ?: 0)
        val specific = (call(config, "getCodecSpecific1") as? Number)?.toLong() ?: 0L
        val quality = if (type == 4) {
            when (specific % 10) {
                0L -> "990 kbps"
                1L -> "660 kbps"
                2L -> "330 kbps"
                3L -> "adaptativo"
                else -> null
            }
        } else {
            null
        }
        val deviceName = try {
            device?.name
        } catch (_: Throwable) {
            null
        }
        return mapOf(
            "permission" to true,
            "codec" to (name ?: "Códec $type"),
            "known" to (name != null),
            "rate" to rate,
            "bits" to bitDepth,
            "quality" to quality,
            "device" to deviceName,
        )
    }
}
