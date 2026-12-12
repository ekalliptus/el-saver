package com.ekalliptus.saver

import android.app.PictureInPictureParams
import android.content.ContentValues
import android.content.Intent
import android.content.res.Configuration
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.util.Rational
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity: FlutterActivity() {
    private val CHANNEL = "pip_service"
    private val MEDIA_STORE_CHANNEL = "media_store"
    private val THUMBNAIL_CHANNEL = "video_thumbnail"
    private val DEVICE_ID_CHANNEL = "device_id"
    private val SHARE_INTENT_CHANNEL = "share_intent"
    private val DOWNLOAD_FG_CHANNEL = "download_foreground"
    private val MEDIA_MUXER_CHANNEL = "media_muxer"
    private var methodChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var pendingSharedText: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            pendingSharedText = extractSharedText(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val sharedText = extractSharedText(intent) ?: return
        val channel = shareChannel
        if (channel != null) {
            pendingSharedText = null
            channel.invokeMethod("onSharedText", sharedText)
        } else {
            pendingSharedText = sharedText
        }
    }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val type = intent.type ?: return null
        if (!type.startsWith("text/")) return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Stable per-device identifier for premium license binding
        // (unique per device + signing key, survives OS updates).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEVICE_ID_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method != "androidId") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                result.success(
                    android.provider.Settings.Secure.getString(
                        contentResolver,
                        android.provider.Settings.Secure.ANDROID_ID,
                    )
                )
            } catch (e: Exception) {
                result.error("DEVICE_ID_FAILED", e.message ?: "Unable to read Android ID.", null)
            }
        }

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "isPipSupported" -> {
                    result.success(isPipSupported())
                }
                "enterPipMode" -> {
                    val aspectRatio = call.argument<Double>("aspectRatio") ?: 16.0 / 9.0
                    val title = call.argument<String>("title") ?: "EL-Saver"
                    val subtitle = call.argument<String>("subtitle") ?: "Video Player"

                    result.success(enterPipMode(aspectRatio, title, subtitle))
                }
                "updatePipParams" -> {
                    val aspectRatio = call.argument<Double>("aspectRatio") ?: 16.0 / 9.0
                    val title = call.argument<String>("title") ?: "EL-Saver"
                    val subtitle = call.argument<String>("subtitle") ?: "Video Player"

                    updatePipParams(aspectRatio, title, subtitle)
                    result.success(null)
                }
                "exitPipMode" -> {
                    exitPipMode()
                    result.success(null)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            THUMBNAIL_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method != "thumbnailFile") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val videoPath = call.argument<String>("video")
            val maxWidth = (call.argument<Number>("maxWidth") ?: 0).toInt()
            val quality = (call.argument<Number>("quality") ?: 50).toInt()
            if (videoPath.isNullOrBlank()) {
                result.error("INVALID_PATH", "Video file path is required.", null)
                return@setMethodCallHandler
            }

            try {
                val path = generateThumbnail(videoPath, maxWidth, quality)
                result.success(path)
            } catch (e: Exception) {
                result.error("THUMBNAIL_FAILED", e.message ?: "Unable to generate thumbnail.", null)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_STORE_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method != "saveAudio") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val filePath = call.argument<String>("filePath")
            if (filePath.isNullOrBlank()) {
                result.error("INVALID_PATH", "Audio file path is required.", null)
                return@setMethodCallHandler
            }

            try {
                saveAudioToMusic(filePath)
                result.success(null)
            } catch (e: Exception) {
                e.printStackTrace()
                result.error("SAVE_AUDIO_FAILED", e.message ?: "Unable to save audio.", null)
            }
        }

        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARE_INTENT_CHANNEL
        )
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedText") {
                val initial = pendingSharedText
                pendingSharedText = null
                result.success(initial)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DOWNLOAD_FG_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val title = call.argument<String>("title") ?: "EL-Saver"
                    val svcIntent = Intent(this, DownloadForegroundService::class.java).apply {
                        action = DownloadForegroundService.ACTION_START
                        putExtra(DownloadForegroundService.EXTRA_TITLE, title)
                    }
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(svcIntent)
                        } else {
                            startService(svcIntent)
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "stop" -> {
                    try {
                        stopService(Intent(this, DownloadForegroundService::class.java))
                    } catch (_: Exception) {
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            MEDIA_MUXER_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method != "mux") {
                result.notImplemented()
                return@setMethodCallHandler
            }

            val videoPath = call.argument<String>("videoPath")?.trim()
            val audioPath = call.argument<String>("audioPath")?.trim()
            val outputPath = call.argument<String>("outputPath")?.trim()
            if (videoPath.isNullOrEmpty() || audioPath.isNullOrEmpty() || outputPath.isNullOrEmpty()) {
                result.error("INVALID_ARGS", "videoPath, audioPath, and outputPath are required.", null)
                return@setMethodCallHandler
            }

            MediaMuxerHelper.muxAsync(
                videoPath = videoPath,
                audioPath = audioPath,
                outputPath = outputPath,
                onSuccess = { path -> result.success(path) },
                onError = { code, message -> result.error(code, message, null) },
            )
        }
    }

    private fun thumbnailCacheKey(videoPath: String, lastModified: Long, maxWidth: Int, quality: Int): String {
        val raw = "$videoPath|$lastModified|$maxWidth|$quality"
        val digest = MessageDigest.getInstance("SHA-256").digest(raw.toByteArray(Charsets.UTF_8))
        return digest.take(12).joinToString("") { "%02x".format(it) }
    }

    private fun pruneThumbnailCache(cacheDir: File, maxFiles: Int = 80) {
        val files = cacheDir.listFiles { file ->
            file.isFile && file.name.endsWith(".png")
        } ?: return
        if (files.size <= maxFiles) return
        files.sortBy { it.lastModified() }
        val excess = files.size - maxFiles
        for (i in 0 until excess) {
            files[i].delete()
        }
    }

    // Extracts a poster frame and writes it as PNG into a bounded cache dir.
    private fun generateThumbnail(videoPath: String, maxWidth: Int, quality: Int): String {
        val videoFile = File(videoPath)
        val cacheDir = cacheDir.resolve("video_thumbnails").apply { mkdirs() }
        val cacheKey = thumbnailCacheKey(
            videoPath,
            videoFile.lastModified(),
            maxWidth,
            quality.coerceIn(0, 100)
        )
        val target = File(cacheDir, "thumb_$cacheKey.png")
        if (target.isFile && target.length() > 0L) {
            target.setLastModified(System.currentTimeMillis())
            return target.absolutePath
        }

        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(videoPath)
            var bitmap = retriever.getFrameAtTime(
                0,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            ) ?: throw IllegalStateException("No frame could be extracted.")

            try {
                if (maxWidth in 1 until bitmap.width) {
                    val scaledHeight = bitmap.height * maxWidth / bitmap.width
                    val scaled = android.graphics.Bitmap.createScaledBitmap(
                        bitmap, maxWidth, scaledHeight, true
                    )
                    if (scaled !== bitmap) {
                        bitmap.recycle()
                        bitmap = scaled
                    }
                }

                val temp = File.createTempFile("tmp_", ".png", cacheDir)
                try {
                    temp.outputStream().use { out ->
                        @Suppress("DEPRECATION")
                        bitmap.compress(
                            android.graphics.Bitmap.CompressFormat.PNG,
                            quality.coerceIn(0, 100),
                            out
                        )
                    }
                    if (!temp.renameTo(target)) {
                        temp.copyTo(target, overwrite = true)
                        temp.delete()
                    }
                } catch (e: Exception) {
                    temp.delete()
                    throw e
                }
            } finally {
                if (!bitmap.isRecycled) {
                    bitmap.recycle()
                }
            }
            pruneThumbnailCache(cacheDir)
            return target.absolutePath
        } finally {
            retriever.release()
        }
    }

    private fun saveAudioToMusic(filePath: String) {
        val source = File(filePath)
        if (!source.isFile) {
            throw IllegalArgumentException("Audio file not found: $filePath")
        }
        if (source.length() == 0L) {
            throw IllegalArgumentException("Audio file is empty.")
        }

        val extension = source.extension.lowercase()
        val mimeType = when (extension) {
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "wav" -> "audio/wav"
            "ogg" -> "audio/ogg"
            "opus" -> "audio/opus"
            "flac" -> "audio/flac"
            "amr" -> "audio/amr"
            else -> throw IllegalArgumentException("Unsupported audio file type: .$extension")
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveAudioWithMediaStore(source, mimeType)
        } else {
            saveLegacyAudio(source, mimeType)
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun saveAudioWithMediaStore(source: File, mimeType: String) {
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, source.name)
            put(MediaStore.Audio.Media.MIME_TYPE, mimeType)
            put(
                MediaStore.Audio.Media.RELATIVE_PATH,
                "${Environment.DIRECTORY_MUSIC}/EL-Saver"
            )
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Unable to create Music entry.")

        try {
            resolver.openOutputStream(uri)?.use { output ->
                FileInputStream(source).use { input -> input.copyTo(output) }
            } ?: throw IllegalStateException("Unable to open Music entry.")
            resolver.update(uri, ContentValues().apply {
                put(MediaStore.Audio.Media.IS_PENDING, 0)
            }, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }

    @Suppress("DEPRECATION")
    private fun saveLegacyAudio(source: File, mimeType: String) {
        val directory = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC),
            "EL-Saver"
        )
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("Unable to create Music/EL-Saver.")
        }

        var target = File(directory, source.name)
        var suffix = 1
        while (target.exists()) {
            target = File(directory, "${source.nameWithoutExtension}_$suffix.${source.extension}")
            suffix++
        }
        FileInputStream(source).use { input ->
            FileOutputStream(target).use { output -> input.copyTo(output) }
        }
        MediaScannerConnection.scanFile(
            this,
            arrayOf(target.absolutePath),
            arrayOf(mimeType),
            null
        )
    }

    private fun isPipSupported(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE)
        } else {
            false
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun enterPipMode(aspectRatio: Double, title: String, subtitle: String): Boolean {
        return try {
            if (!isPipSupported()) return false

            val rational = Rational(
                (aspectRatio * 1000).toInt(),
                1000
            )

            val params = PictureInPictureParams.Builder()
                .setAspectRatio(rational)
                .build()

            enterPictureInPictureMode(params)
        } catch (e: Exception) {
            e.printStackTrace()
            false
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun updatePipParams(aspectRatio: Double, title: String, subtitle: String) {
        try {
            if (!isPipSupported() || !isInPictureInPictureMode) return

            val rational = Rational(
                (aspectRatio * 1000).toInt(),
                1000
            )

            val params = PictureInPictureParams.Builder()
                .setAspectRatio(rational)
                .build()

            setPictureInPictureParams(params)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun exitPipMode() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode) {
                // Move task to front to exit PIP mode
                moveTaskToBack(false)
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)

        // Notify Flutter about PIP mode change
        methodChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()

        // Notify Flutter that user pressed home button
        methodChannel?.invokeMethod("onUserLeaveHint", null)
    }
}
