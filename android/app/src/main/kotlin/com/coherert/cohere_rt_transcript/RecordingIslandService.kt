package com.coherert.cohere_rt_transcript

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Foreground microphone service that renders an AOSP Promoted Ongoing
 * (Live Updates) notification — natively displayed on Xiaomi HyperOS 4
 * Hyper Island (smallIcon + shortCriticalText) without needing root or a
 * whitelisted Xiaomi APP_ID.
 */
class RecordingIslandService : Service() {

    private val handler = Handler(Looper.getMainLooper())
    private var autoDismissRunnable: Runnable? = null
    private var startTimestampMs: Long = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureNotificationChannel(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                cancelAutoDismiss()
                startTimestampMs = intent.getLongExtra(
                    EXTRA_START_TIME_MS,
                    System.currentTimeMillis(),
                )
                val chipText = intent.getStringExtra(EXTRA_CHIP_TEXT) ?: "Đang ghi"
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Ameano • Đang ghi âm"
                val preview = intent.getStringExtra(EXTRA_PREVIEW)
                    ?: "Đang lắng nghe và chuyển giọng nói thành văn bản…"
                val notification = buildNotification(
                    chipText = chipText,
                    title = title,
                    preview = preview,
                    ongoing = true,
                    includeStopAction = true,
                )
                promoteForegroundOrNotify(notification)
            }

            ACTION_UPDATE -> {
                cancelAutoDismiss()
                val chipText = intent.getStringExtra(EXTRA_CHIP_TEXT) ?: "Đang ghi"
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Ameano • Đang ghi âm"
                val preview = intent.getStringExtra(EXTRA_PREVIEW) ?: ""
                val notification = buildNotification(
                    chipText = chipText,
                    title = title,
                    preview = preview.ifBlank { "Đang lắng nghe…" },
                    ongoing = true,
                    includeStopAction = true,
                )
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIFICATION_ID, notification)
            }

            ACTION_FINISH -> {
                cancelAutoDismiss()
                val chipText = intent.getStringExtra(EXTRA_CHIP_TEXT) ?: "Đã lưu"
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Ameano • Đã lưu bản ghi"
                val preview = intent.getStringExtra(EXTRA_PREVIEW) ?: "Phiên ghi âm đã hoàn tất."
                val notification = buildNotification(
                    chipText = chipText,
                    title = title,
                    preview = preview,
                    ongoing = true,
                    includeStopAction = false,
                )
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIFICATION_ID, notification)

                // Mirror HyperOS 4 best practice: keep completion capsule briefly, then collapse.
                val runnable = Runnable {
                    stopForegroundCompat()
                    stopSelf()
                }
                autoDismissRunnable = runnable
                handler.postDelayed(runnable, FINISH_DISPLAY_DURATION_MS)
            }

            ACTION_STOP_FROM_NOTIFICATION -> {
                // Relay to Flutter so audio file header & SQLite session save cleanly.
                sendBroadcast(Intent(ACTION_REQUEST_FLUTTER_STOP).setPackage(packageName))
            }

            ACTION_STOP -> {
                cancelAutoDismiss()
                stopForegroundCompat()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        cancelAutoDismiss()
        super.onDestroy()
    }

    private fun cancelAutoDismiss() {
        autoDismissRunnable?.let { handler.removeCallbacks(it) }
        autoDismissRunnable = null
    }

    private fun promoteForegroundOrNotify(notification: Notification) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Throwable) {
            // Fall back to standard promoted ongoing notification if OS restricts FGS start.
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NOTIFICATION_ID)
    }

    private fun buildNotification(
        chipText: String,
        title: String,
        preview: String,
        ongoing: Boolean,
        includeStopAction: Boolean,
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_mic)
            .setContentTitle(title)
            .setContentText(preview)
            .setStyle(Notification.BigTextStyle().bigText(preview))
            .setContentIntent(openPending)
            .setOngoing(ongoing)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(if (startTimestampMs > 0L) startTimestampMs else System.currentTimeMillis())
            .setUsesChronometer(ongoing && includeStopAction)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)

        if (includeStopAction) {
            val stopIntent = Intent(this, RecordingIslandService::class.java).apply {
                action = ACTION_STOP_FROM_NOTIFICATION
            }
            val stopPending = PendingIntent.getService(
                this,
                1,
                stopIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            builder.addAction(
                Notification.Action.Builder(null, "Dừng", stopPending).build(),
            )
        }

        // Android 16/17 Promoted Ongoing (Live Updates) — natively accepted by Xiaomi HyperOS 4 Hyper Island.
        if (Build.VERSION.SDK_INT >= 36) {
            val safeChip = chipText.take(12)
            val extras = Bundle().apply {
                putBoolean("android.requestPromotedOngoing", true)
            }
            builder.addExtras(extras)
            try {
                builder.setRequestPromotedOngoing(true)
            } catch (_: Throwable) {
                // API 36.0 fallback uses the string extra above safely.
            }
            try {
                builder.setShortCriticalText(safeChip)
            } catch (_: Throwable) {
            }
        }

        return builder.build()
    }

    companion object {
        const val CHANNEL_ID = "ameano_recording_live"
        const val NOTIFICATION_ID = 4201
        const val FINISH_DISPLAY_DURATION_MS = 6000L

        const val ACTION_START = "com.coherert.ameano.action.START"
        const val ACTION_UPDATE = "com.coherert.ameano.action.UPDATE"
        const val ACTION_FINISH = "com.coherert.ameano.action.FINISH"
        const val ACTION_STOP = "com.coherert.ameano.action.STOP"
        const val ACTION_STOP_FROM_NOTIFICATION = "com.coherert.ameano.action.STOP_FROM_NOTIFICATION"
        const val ACTION_REQUEST_FLUTTER_STOP = "com.coherert.ameano.action.REQUEST_FLUTTER_STOP"

        const val EXTRA_START_TIME_MS = "start_time_ms"
        const val EXTRA_CHIP_TEXT = "chip_text"
        const val EXTRA_TITLE = "title"
        const val EXTRA_PREVIEW = "preview"

        fun ensureNotificationChannel(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = nm.getNotificationChannel(CHANNEL_ID)
            if (existing != null) return

            // IMPORTANCE_DEFAULT (not MIN) is required for Live Updates / Hyper Island promotion.
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Ghi âm & Hyper Island",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Hiển thị trạng thái ghi âm & phụ đề trực tiếp trên Hyper Island / Live Updates."
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }
}
