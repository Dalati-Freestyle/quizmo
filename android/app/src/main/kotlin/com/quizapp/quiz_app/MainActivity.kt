package com.quizapp.quizmo

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.net.ConnectivityManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileInputStream
import android.app.Activity
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** Tells Dart about quizmo:// links (#176). */
    private var links: MethodChannel? = null

    /** The room that is open, for its notification once it may be shown. */
    private var hosting: Intent? = null

    /** The export waiting for its save dialog (#210): source, then result. */
    private var pendingSave: Pair<File, MethodChannel.Result>? = null

    /** Moving memes as MP4 files. */
    private val memeVideos = MemeVideoCalls()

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
                    // Meme sets follow the server by themselves only where
                    // the data costs nothing.
                    "isMetered" -> result.success(
                        (getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)
                            ?.isActiveNetworkMetered ?: true
                    )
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
                    // Large exports (#210): the file lies on the disk and is
                    // copied as a stream into the place the person picks, so
                    // it never has to be in memory as a whole.
                    "saveFileFromPath" -> saveFileFromPath(
                        File(call.argument<String>("path") ?: ""),
                        call.argument<String>("name") ?: "export",
                        call.argument<String>("mimeType") ?: "application/octet-stream",
                        result,
                    )
                    // Animated export of a video meme (#217).
                    "videoFrames" -> {
                        val source = call.argument<String>("source") ?: ""
                        val target = call.argument<String>("target") ?: ""
                        val maxSide = call.argument<Int>("maxSide") ?: 480
                        val fps = call.argument<Int>("fps") ?: 10
                        val maxMs = call.argument<Int>("maxMs") ?: 8000
                        val main = Handler(Looper.getMainLooper())
                        Thread {
                            val frames = try {
                                captureVideoFrames(source, File(target), maxSide, fps, maxMs)
                            } catch (_: Exception) {
                                null
                            } catch (_: OutOfMemoryError) {
                                null
                            }
                            main.post { result.success(frames) }
                        }.start()
                    }
                    // Hosting in the background (#211).
                    "hostingStarted" -> {
                        val intent = Intent(this, HostService::class.java)
                            .putExtra(HostService.EXTRA_TITLE, call.argument<String>("title"))
                            .putExtra(HostService.EXTRA_TEXT, call.argument<String>("text"))
                        hosting = intent
                        askForNotifications()
                        result.success(
                            try {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    startForegroundService(intent)
                                } else {
                                    startService(intent)
                                }
                                true
                            } catch (_: Exception) {
                                false
                            },
                        )
                    }
                    "hostingStopped" -> {
                        hosting = null
                        stopService(Intent(this, HostService::class.java))
                        result.success(true)
                    }
                    else -> if (!memeVideos.handle(call, result)) result.notImplemented()
                }
            }
    }

    private fun saveFileFromPath(
        source: File,
        name: String,
        mimeType: String,
        result: MethodChannel.Result,
    ) {
        if (!source.isFile) {
            result.error("missing", "The file to save does not exist.", null)
            return
        }
        if (pendingSave != null) {
            result.error("busy", "Another file is being saved.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mimeType)
            .putExtra(Intent.EXTRA_TITLE, name)
        pendingSave = source to result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, SAVE_FILE_REQUEST)
        } catch (_: ActivityNotFoundException) {
            pendingSave = null
            result.error("unavailable", "No app can save files here.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_FILE_REQUEST) return
        val (source, result) = pendingSave ?: return
        pendingSave = null
        val target = data?.data
        if (resultCode != Activity.RESULT_OK || target == null) {
            result.success(false)
            return
        }
        val main = Handler(Looper.getMainLooper())
        Thread {
            try {
                val output = contentResolver.openOutputStream(target, "w")
                    ?: throw IllegalStateException("The place cannot be written.")
                output.use { out -> FileInputStream(source).use { it.copyTo(out, 1 shl 16) } }
                main.post { result.success(true) }
            } catch (error: Exception) {
                main.post { result.error("failed", error.message, null) }
            }
        }.start()
    }

    companion object {
        private const val SAVE_FILE_REQUEST = 4711
        private const val NOTIFICATION_REQUEST = 4713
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

    /**
     * Since Android 13 the notification of the open room only shows with the
     * host's consent; hosting itself works without it. Android stops asking by
     * itself once the host said no.
     */
    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return
        requestPermissions(arrayOf(permission), NOTIFICATION_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATION_REQUEST) return
        if (grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED) return
        // The service runs already; starting it again posts the notification.
        val room = hosting ?: return
        try {
            startService(room)
        } catch (_: IllegalStateException) {
            // The app left the foreground meanwhile; the room stays open.
        }
    }
}
