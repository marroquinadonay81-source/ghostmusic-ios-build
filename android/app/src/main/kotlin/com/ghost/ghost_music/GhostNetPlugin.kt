package com.ghost.ghost_music

import android.content.Context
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
