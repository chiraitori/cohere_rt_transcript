package com.coherert.cohere_rt_transcript

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings

/**
 * Probes Xiaomi HyperOS / Hyper Island and Android 16/17 Live Updates
 * (Promoted Ongoing Notifications) capabilities without relying on any
 * private Xiaomi SDK.
 */
object HyperOsHelper {

    private fun getSystemProperty(key: String): String {
        return try {
            val clazz = Class.forName("android.os.SystemProperties")
            val get = clazz.getMethod("get", String::class.java, String::class.java)
            (get.invoke(null, key, "") as? String)?.trim() ?: ""
        } catch (_: Throwable) {
            ""
        }
    }

    fun osVersionName(): String = getSystemProperty("ro.mi.os.version.name")

    fun isXiaomiHyperOs(): Boolean {
        return osVersionName().isNotEmpty() ||
            getSystemProperty("ro.miui.ui.version.name").isNotEmpty()
    }

    fun hasHyperIslandFeature(): Boolean {
        return getSystemProperty("persist.sys.feature.island") == "1"
    }

    fun focusProtocol(context: Context): Int {
        return try {
            Settings.System.getInt(context.contentResolver, "notification_focus_protocol", 0)
        } catch (_: Throwable) {
            0
        }
    }

    fun canPostPromotedNotifications(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.canPostPromotedNotifications()
        } catch (_: Throwable) {
            false
        }
    }

    fun getCapabilities(context: Context): Map<String, Any> {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val notificationsEnabled = nm.areNotificationsEnabled()
        return mapOf(
            "isXiaomi" to isXiaomiHyperOs(),
            "osVersionName" to osVersionName(),
            "hasHyperIsland" to hasHyperIslandFeature(),
            "focusProtocol" to focusProtocol(context),
            "sdkInt" to Build.VERSION.SDK_INT,
            "supportsLiveUpdates" to (Build.VERSION.SDK_INT >= 36),
            "canPostPromoted" to canPostPromotedNotifications(context),
            "notificationsEnabled" to notificationsEnabled,
        )
    }

    fun openPromotionSettings(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 36) {
            try {
                val intent = Intent(Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // Fall through to standard app notification settings.
            } catch (_: Throwable) {
                // Fall through to standard app notification settings.
            }
        }
        return openAppNotificationSettings(context)
    }

    fun openAppNotificationSettings(context: Context): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            true
        } catch (_: Throwable) {
            try {
                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.fromParts("package", context.packageName, null)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                context.startActivity(fallback)
                true
            } catch (_: Throwable) {
                false
            }
        }
    }
}
