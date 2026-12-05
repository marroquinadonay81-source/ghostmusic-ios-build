package com.ghost.ghost_music

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** GhostMusic: proxy configurado en el Wi-Fi del celular (Diagnóstico de Wi-Fi). */
object GhostNetPlugin {
    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "ghost_music/net")
            .setMethodCallHandler { call, result ->
                if (call.method == "isTv") {
                    // Android TV / Google TV: activa el control remoto y el Modo TV.
                    val tv = try {
                        val ui = context.getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                        ui.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                    } catch (_: Exception) {
                        false
                    }
                    result.success(tv)
                    return@setMethodCallHandler
                }
                if (call.method == "isMetered") {
                    // Descargas automáticas "solo con Wi-Fi".
                    val metered = try {
                        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        cm.isActiveNetworkMetered
                    } catch (_: Exception) {
                        false
                    }
                    result.success(metered)
                    return@setMethodCallHandler
                }
                if (call.method != "systemProxy") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val out = HashMap<String, Any>()
                try {
                    if (Build.VERSION.SDK_INT >= 23) {
                        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                        val proxy = cm.defaultProxy
                        if (proxy != null) {
                            val host = proxy.host
                            if (!host.isNullOrEmpty() && proxy.port > 0) {
                                out["httpsHost"] = host
                                out["httpsPort"] = proxy.port.toString()
                            }
                            val pac = proxy.pacFileUrl
                            if (pac != null && pac != Uri.EMPTY && pac.toString().isNotEmpty()) {
                                out["pac"] = pac.toString()
                            }
                        }
                    }
                } catch (_: Exception) {
                }
                if (!out.containsKey("httpsHost")) {
                    val host = System.getProperty("http.proxyHost")
                    val port = System.getProperty("http.proxyPort")
                    if (!host.isNullOrEmpty()) {
                        out["httpsHost"] = host
                        out["httpsPort"] = port ?: "80"
                    }
                }
                result.success(out)
            }
    }
}
