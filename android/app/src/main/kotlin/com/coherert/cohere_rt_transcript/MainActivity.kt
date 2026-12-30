package com.coherert.cohere_rt_transcript

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.coherert.ameano/island"
    private var methodChannel: MethodChannel? = null
    private var receiverRegistered = false

    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            methodChannel?.invokeMethod("onStopRequested", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getCapabilities" -> {
                    result.success(HyperOsHelper.getCapabilities(this))
                }

                "getDeviceInfo" -> {
                    result.success(HyperOsHelper.getDevicePerformanceInfo())
                }

                "start" -> {
                    val intent = Intent(this, RecordingIslandService::class.java).apply {
                        action = RecordingIslandService.ACTION_START
                        putExtra(
                            RecordingIslandService.EXTRA_START_TIME_MS,
                            call.argument<Number>("startTimeMs")?.toLong()
                                ?: System.currentTimeMillis(),
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_CHIP_TEXT,
                            call.argument<String>("chipText") ?: "Đang ghi",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_TITLE,
                            call.argument<String>("title") ?: "Ameano • Đang ghi âm",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_PREVIEW,
                            call.argument<String>("preview")
                                ?: "Đang lắng nghe và chuyển giọng nói thành văn bản…",
                        )
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    } catch (e: Throwable) {
                        result.success(false)
                    }
                }

                "update" -> {
                    val intent = Intent(this, RecordingIslandService::class.java).apply {
                        action = RecordingIslandService.ACTION_UPDATE
                        putExtra(
                            RecordingIslandService.EXTRA_CHIP_TEXT,
                            call.argument<String>("chipText") ?: "Đang ghi",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_TITLE,
                            call.argument<String>("title") ?: "Ameano • Đang ghi âm",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_PREVIEW,
                            call.argument<String>("preview") ?: "",
                        )
                    }
                    try {
                        startService(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }

                "finish" -> {
                    val intent = Intent(this, RecordingIslandService::class.java).apply {
                        action = RecordingIslandService.ACTION_FINISH
                        putExtra(
                            RecordingIslandService.EXTRA_CHIP_TEXT,
                            call.argument<String>("chipText") ?: "Đã lưu",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_TITLE,
                            call.argument<String>("title") ?: "Ameano • Đã lưu bản ghi",
                        )
                        putExtra(
                            RecordingIslandService.EXTRA_PREVIEW,
                            call.argument<String>("preview") ?: "",
                        )
                    }
                    try {
                        startService(intent)
                        result.success(true)
                    } catch (_: Throwable) {
                        result.success(false)
                    }
                }

                "stop" -> {
                    val intent = Intent(this, RecordingIslandService::class.java).apply {
                        action = RecordingIslandService.ACTION_STOP
                    }
                    try {
                        startService(intent)
                    } catch (_: Throwable) {
                    }
                    result.success(true)
                }

                "openPromotionSettings" -> {
                    result.success(HyperOsHelper.openPromotionSettings(this))
                }

                "openAppNotificationSettings" -> {
                    result.success(HyperOsHelper.openAppNotificationSettings(this))
                }

                else -> result.notImplemented()
            }
        }

        if (!receiverRegistered) {
            val filter = IntentFilter(RecordingIslandService.ACTION_REQUEST_FLUTTER_STOP)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(stopReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(stopReceiver, filter)
            }
            receiverRegistered = true
        }
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try {
                unregisterReceiver(stopReceiver)
            } catch (_: Throwable) {
            }
            receiverRegistered = false
        }
        methodChannel?.setMethodCallHandler(null)
        super.onDestroy()
    }
}
