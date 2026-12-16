package com.quizapp.quizmo

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** Tells Dart about quizmo:// links (#176). */
    private var links: MethodChannel? = null

    /** The link that started the app, until Dart takes it. */
    private var startLink: String? = null

    private fun linkOf(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        // Reopened from the recent apps: the old link is long over.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return intent.data?.takeIf { it.scheme == "quizmo" }?.toString()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        linkOf(intent)?.let { links?.invokeMethod("link", it) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        startLink = linkOf(intent)
        links = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quizmo/links").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(startLink)
                    startLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quizmo/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Apps cannot read saved Wi-Fi passwords on Android. The
                    // system settings offer "Share" (confirmed with fingerprint
                    // or PIN), whose QR code the host can then import.
                    "openWifiSettings" -> try {
                        startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        result.success(false)
                    }
                    // "Du bist dran" (#84): a real vibration instead of a haptic
                    // tick, so it is felt even with touch feedback switched off.
                    "vibrate" -> {
                        val pattern = call.argument<List<Int>>("pattern") ?: emptyList()
                        val amplitude = call.argument<Int>("amplitude") ?: 255
                        result.success(vibrate(pattern, amplitude))
                    }
                    // Self-update (#86): the APK was downloaded and its SHA-256
                    // checked by the app; Android shows its own confirmation.
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        result.success(if (path == null) "missing" else installApk(File(path)))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun installApk(apk: File): String {
        if (!apk.isFile) return "missing"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            // Once per app: "Install unknown apps" for Quizmo.
            return try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                )
                "permission"
            } catch (_: ActivityNotFoundException) {
                "failed"
            }
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(intent)
            "started"
        } catch (_: ActivityNotFoundException) {
            "failed"
        }
    }

    private fun vibrate(pattern: List<Int>, amplitude: Int): Boolean {
        if (pattern.isEmpty()) return true
        val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
        if (vibrator == null || !vibrator.hasVibrator()) return false
        // Off phases first: the waveform starts with a pause of 0 ms.
        val timings = LongArray(pattern.size + 1)
        val amplitudes = IntArray(pattern.size + 1)
        pattern.forEachIndexed { index, ms ->
            timings[index + 1] = ms.toLong()
            amplitudes[index + 1] = if (index % 2 == 0) {
                if (vibrator.hasAmplitudeControl()) amplitude.coerceIn(1, 255)
                else VibrationEffect.DEFAULT_AMPLITUDE
            } else 0
        }
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(timings, -1)
            }
            true
        } catch (_: Exception) {
            false
        }
    }
}
