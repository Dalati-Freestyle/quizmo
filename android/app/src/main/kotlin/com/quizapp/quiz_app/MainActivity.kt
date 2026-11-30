package com.quizapp.quizmo

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                    else -> result.notImplemented()
                }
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
