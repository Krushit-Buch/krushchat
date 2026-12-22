package com.app.krushchat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Screens showing secrets (recovery key, restore) turn this on:
        // FLAG_SECURE blocks screenshots and recording and blanks the
        // app-switcher preview. See lib/utils/secure_screen.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "krushchat/secure_screen")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        if (call.arguments == true) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(false) // Android blocks capture instead of reporting it.
                    }
                    "copySensitive" -> {
                        // Marked sensitive: Android 13+ shows dots instead of the
                        // text in the "copied" preview. Literal key so it is also
                        // set on older versions (ignored there).
                        val text = call.argument<String>("text") ?: ""
                        val clip = ClipData.newPlainText("", text)
                        clip.description.extras = PersistableBundle().apply {
                            putBoolean("android.content.extra.IS_SENSITIVE", true)
                        }
                        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        clipboard.setPrimaryClip(clip)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
