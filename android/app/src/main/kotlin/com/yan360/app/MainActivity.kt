package com.yan360.app

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CALL_SERVICE_CHANNEL = "com.yan360.app/call_service"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Block screenshots, screen recording, and Recent Apps preview app-wide
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALL_SERVICE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "startCallService" -> {
                    val title = call.argument<String>("title")
                        ?: "YAN360 • Qo‘ng‘iroq davom etmoqda"
                    val body = call.argument<String>("body")
                        ?: "Qo‘ng‘iroqqa qaytish uchun bosing"
                    val isVideo = call.argument<Boolean>("isVideo") ?: false

                    try {
                        val intent = Intent(this, YanActiveCallService::class.java).apply {
                            action = YanActiveCallService.ACTION_START
                            putExtra(YanActiveCallService.EXTRA_TITLE, title)
                            putExtra(YanActiveCallService.EXTRA_BODY, body)
                            putExtra(YanActiveCallService.EXTRA_IS_VIDEO, isVideo)
                        }
                        ContextCompat.startForegroundService(this, intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CALL_SERVICE_START_ERROR", e.message, null)
                    }
                }

                "stopCallService" -> {
                    try {
                        val intent = Intent(this, YanActiveCallService::class.java).apply {
                            action = YanActiveCallService.ACTION_STOP
                        }
                        stopService(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CALL_SERVICE_STOP_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }
}