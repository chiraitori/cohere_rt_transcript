package com.coherert.cohere_rt_transcript

import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File

/**
 * Probes Xiaomi HyperOS / Hyper Island, Android 16/17 Live Updates
 * (Promoted Ongoing Notifications), and SoC / CPU topology capabilities
 * without relying on any private vendor SDK.
 */
object HyperOsHelper {

    private val qualcommTokens = listOf(
        "qualcomm",
        "qti",
        "snapdragon",
        "oryon",
        "kona",
        "lahaina",
        "taro",
        "kalama",
        "pineapple",
        "sun",
        "canoe",
        "crow",
        "volcano",
        "cliffs",
        "bengal",
        "holi",
        "blair",
        "lito",
        "atoll",
        "trinket",
    )

    private val qualcommModelRegex = Regex("""^(sm|sdm|msm|qcm|qcs)\d+""", RegexOption.IGNORE_CASE)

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

    fun getDevicePerformanceInfo(): Map<String, Any> {
        val socManufacturer = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MANUFACTURER
        } else {
            ""
        }).ifBlank { getSystemProperty("ro.soc.manufacturer") }.trim()

        val platform = getSystemProperty("ro.board.platform").ifBlank { Build.HARDWARE.orEmpty() }.trim()

        val socModel = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MODEL
        } else {
            ""
        }).ifBlank { getSystemProperty("ro.soc.model") }
            .ifBlank { platform }
            .trim()

        val haystack = "$socManufacturer $socModel $platform ${Build.HARDWARE.orEmpty()}".lowercase()
        val isQualcomm = qualcommTokens.any { haystack.contains(it) } ||
            qualcommModelRegex.containsMatchIn(socModel) ||
            qualcommModelRegex.containsMatchIn(platform)

        val totalCores = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
        val coreMaxFreqsKhz = readCoreMaxFreqsKhz(totalCores)
        val highestKhz = coreMaxFreqsKhz.maxOrNull() ?: 0L
        val maxFreqMhz = (highestKhz / 1000L).toInt()
        val perfCores = if (highestKhz > 0L) {
            val threshold = (highestKhz * 0.72).toLong()
            coreMaxFreqsKhz.count { it >= threshold }.coerceAtLeast(1)
        } else {
            (totalCores / 2).coerceIn(2, 4)
        }

        val cpuFeatures = readCpuFeatures()
        val hasDotProd = cpuFeatures.contains("asimddp")
        val hasI8mm = cpuFeatures.contains("i8mm")
        val hasSme = cpuFeatures.contains("sme")

        // Avoid spilling ONNX Runtime barrier synchronization onto slow LITTLE cores.
        val recommendedThreads = when {
            maxFreqMhz >= 2800 && perfCores >= 6 -> 6
            perfCores >= 4 -> 4
            else -> perfCores.coerceIn(2, 4)
        }

        return mapOf(
            "socManufacturer" to socManufacturer,
            "socModel" to socModel,
            "platform" to platform,
            "isQualcomm" to isQualcomm,
            "totalCores" to totalCores,
            "performanceCores" to perfCores,
            "maxFreqMhz" to maxFreqMhz,
            "hasDotProd" to hasDotProd,
            "hasI8mm" to hasI8mm,
            "hasSme" to hasSme,
            "sdkInt" to Build.VERSION.SDK_INT,
            "supportsNnapi" to (Build.VERSION.SDK_INT >= 27),
            "recommendedThreads" to recommendedThreads,
            "recommendedProvider" to "cpu",
        )
    }

    private fun readCoreMaxFreqsKhz(totalCores: Int): List<Long> {
        val result = mutableListOf<Long>()
        val scanLimit = totalCores.coerceIn(1, 16)
        for (i in 0 until scanLimit) {
            try {
                val f = File("/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq")
                if (f.canRead()) {
                    val value = f.readText().trim().toLongOrNull()
                    if (value != null && value > 0L) {
                        result.add(value)
                    }
                }
            } catch (_: Throwable) {
                // Ignore restricted sysfs entries on locked-down OEM builds.
            }
        }
        return result
    }

    private fun readCpuFeatures(): Set<String> {
        return try {
            val file = File("/proc/cpuinfo")
            if (!file.canRead()) return emptySet()
            val features = mutableSetOf<String>()
            file.forEachLine { line ->
                if (line.startsWith("Features", ignoreCase = true)) {
                    val idx = line.indexOf(':')
                    if (idx >= 0) {
                        line.substring(idx + 1)
                            .trim()
                            .split(Regex("""\s+"""))
                            .filter { it.isNotEmpty() }
                            .forEach { features.add(it.lowercase()) }
                    }
                }
            }
            features
        } catch (_: Throwable) {
            emptySet()
        }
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
