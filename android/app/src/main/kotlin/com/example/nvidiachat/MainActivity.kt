package com.example.nvidiachat

import android.content.Context
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Reattach to the same Dart isolate after the user dismisses the task.
    companion object {
        private var sharedEngine: FlutterEngine? = null

        private fun createEngine(app: Context): FlutterEngine {
            val engine = FlutterEngine(app)
            MethodChannel(engine.dartExecutor.binaryMessenger, "chat/reply")
                .setMethodCallHandler { call, result ->
                    val intent = Intent(app, ReplyService::class.java)
                    try {
                        when (call.method) {
                            "start" -> if (Build.VERSION.SDK_INT >= 26) {
                                app.startForegroundService(intent)
                            } else {
                                app.startService(intent)
                            }
                            "stop" -> app.stopService(intent)
                            else -> return@setMethodCallHandler result.notImplemented()
                        }
                        result.success(null)
                    } catch (_: RuntimeException) {
                        result.error("unavailable", "Background transfer unavailable", null)
                    }
                }
            return engine
        }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        sharedEngine ?: createEngine(context.applicationContext).also { sharedEngine = it }

    override fun shouldDestroyEngineWithHost() = false
}
