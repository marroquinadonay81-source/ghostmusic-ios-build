package com.ghost.ghost_music

import android.app.Activity
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Acceso directo de GhostMusic con el icono que eligio el usuario.
 * Android no deja cambiar el icono del cajon de apps por una foto, asi que
 * se ancla un acceso directo en la pantalla de inicio y se actualiza solo.
 */
class GhostShortcutPlugin(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "ghostmusic/launcher_icon"
        private const val SHORTCUT_ID = "ghostmusic_custom_icon"

        fun register(engine: FlutterEngine, activity: Activity) {
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler(GhostShortcutPlugin(activity))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(if (call.method == "isSupported") false else "unsupported")
            return
        }
        val manager = activity.getSystemService(ShortcutManager::class.java)
        if (manager == null) {
            result.success(if (call.method == "isSupported") false else "unsupported")
            return
        }
        try {
            when (call.method) {
                "isSupported" -> result.success(manager.isRequestPinShortcutSupported)
                "pinShortcut", "updateIfPinned" -> {
                    val png = call.argument<ByteArray>("png")
                    val label = call.argument<String>("label") ?: "GhostMusic"
                    if (png == null) {
                        result.error("no_icon", "Falta el icono", null)
                        return
                    }
                    val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
                    val intent = Intent(activity, LauncherActivity::class.java).apply {
                        action = Intent.ACTION_MAIN
                        addCategory(Intent.CATEGORY_LAUNCHER)
                    }
                    val info = ShortcutInfo.Builder(activity, SHORTCUT_ID)
                        .setShortLabel(label)
                        .setLongLabel(label)
                        .setIcon(Icon.createWithAdaptiveBitmap(bitmap))
                        .setIntent(intent)
                        .build()
                    val pinned = manager.pinnedShortcuts.any { it.id == SHORTCUT_ID }
                    when {
                        pinned -> {
                            manager.updateShortcuts(listOf(info))
                            result.success("updated")
                        }
                        call.method == "updateIfPinned" -> result.success("not_pinned")
                        manager.isRequestPinShortcutSupported -> {
                            manager.requestPinShortcut(info, null)
                            result.success("requested")
                        }
                        else -> result.success("unsupported")
                    }
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("shortcut_failed", error.message, null)
        }
    }
}
