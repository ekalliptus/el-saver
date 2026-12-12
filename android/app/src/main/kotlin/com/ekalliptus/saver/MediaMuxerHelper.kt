package com.ekalliptus.saver

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors

object MediaMuxerHelper {
    private const val DEFAULT_BUFFER_BYTES = 2 * 1024 * 1024
    private const val MAX_BUFFER_BYTES = 16 * 1024 * 1024

    private val executor = Executors.newFixedThreadPool(2) { runnable ->
        Thread(runnable, "el-saver-muxer").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    fun muxAsync(
        videoPath: String,
        audioPath: String,
        outputPath: String,
        onSuccess: (String) -> Unit,
        onError: (String, String) -> Unit,
    ) {
        executor.execute {
            try {
                val resultPath = mux(videoPath, audioPath, outputPath)
                mainHandler.post { onSuccess(resultPath) }
            } catch (e: Exception) {
                val msg = e.message?.takeIf { it.isNotBlank() } ?: "Media muxing failed"
                mainHandler.post { onError("MUX_FAILED", msg) }
            }
        }
    }

    private fun mux(videoPath: String, audioPath: String, outputPath: String): String {
        val videoFile = File(videoPath)
        if (!videoFile.isFile || videoFile.length() <= 0L) {
            throw IllegalArgumentException("Video source file missing or empty")
        }
        val audioFile = File(audioPath)
        if (!audioFile.isFile || audioFile.length() <= 0L) {
            throw IllegalArgumentException("Audio source file missing or empty")
        }

        val outputFile = File(outputPath)
        outputFile.parentFile?.mkdirs()
        if (outputFile.exists()) {
            outputFile.delete()
        }

        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null

        try {
            videoExtractor.setDataSource(videoPath)
            val (videoSrcTrack, videoFormat) = selectTrackByMimePrefix(videoExtractor, "video/")
                ?: throw IllegalStateException("No video track found in $videoPath")
            videoExtractor.selectTrack(videoSrcTrack)

            audioExtractor.setDataSource(audioPath)
            val (audioSrcTrack, audioFormat) = selectTrackByMimePrefix(audioExtractor, "audio/")
                ?: throw IllegalStateException("No audio track found in $audioPath")
            audioExtractor.selectTrack(audioSrcTrack)

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            if (videoFormat.containsKey("rotation-degrees")) {
                muxer.setOrientationHint(videoFormat.getInteger("rotation-degrees"))
            }

            val muxVideoTrack = muxer.addTrack(videoFormat)
            val muxAudioTrack = muxer.addTrack(audioFormat)
            muxer.start()

            val videoBufHint = if (videoFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                videoFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
            } else {
                DEFAULT_BUFFER_BYTES
            }
            val audioBufHint = if (audioFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                audioFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
            } else {
                DEFAULT_BUFFER_BYTES
            }

            val videoCount = copyTrack(videoExtractor, muxer, muxVideoTrack, videoBufHint)
            val audioCount = copyTrack(audioExtractor, muxer, muxAudioTrack, audioBufHint)
            if (videoCount <= 0 || audioCount <= 0) {
                throw IllegalStateException(
                    "Empty media samples after muxing (video=$videoCount, audio=$audioCount)"
                )
            }

            muxer.stop()
            if (!outputFile.isFile || outputFile.length() <= 0L) {
                throw IllegalStateException("Muxed output file missing or empty")
            }
            return outputPath
        } catch (e: Exception) {
            try {
                if (outputFile.exists()) outputFile.delete()
            } catch (_: Exception) {
            }
            throw e
        } finally {
            try {
                videoExtractor.release()
            } catch (_: Exception) {
            }
            try {
                audioExtractor.release()
            } catch (_: Exception) {
            }
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun selectTrackByMimePrefix(
        extractor: MediaExtractor,
        prefix: String,
    ): Pair<Int, MediaFormat>? {
        for (i in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(i)
            val mime = format.getString(MediaFormat.KEY_MIME)?.lowercase() ?: continue
            if (mime.startsWith(prefix)) {
                return i to format
            }
        }
        return null
    }

    private fun copyTrack(
        extractor: MediaExtractor,
        muxer: MediaMuxer,
        dstTrackIndex: Int,
        initialBufferSize: Int,
    ): Int {
        var buffer = ByteBuffer.allocate(
            initialBufferSize.coerceIn(DEFAULT_BUFFER_BYTES, MAX_BUFFER_BYTES)
        )
        val bufferInfo = MediaCodec.BufferInfo()
        var ptsOffsetUs: Long? = null
        var sampleCount = 0

        while (true) {
            buffer.clear()
            val sampleSize = try {
                extractor.readSampleData(buffer, 0)
            } catch (e: IllegalArgumentException) {
                if (buffer.capacity() < MAX_BUFFER_BYTES) {
                    val nextCap = (buffer.capacity() * 2).coerceAtMost(MAX_BUFFER_BYTES)
                    buffer = ByteBuffer.allocate(nextCap)
                    continue
                }
                throw e
            }

            if (sampleSize < 0) break

            val rawPtsUs = extractor.sampleTime
            if (ptsOffsetUs == null) {
                ptsOffsetUs = if (rawPtsUs < 0L) -rawPtsUs else 0L
            }

            var codecFlags = 0
            val sampleFlags = extractor.sampleFlags
            if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                codecFlags = codecFlags or MediaCodec.BUFFER_FLAG_KEY_FRAME
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                (sampleFlags and MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME) != 0
            ) {
                codecFlags = codecFlags or MediaCodec.BUFFER_FLAG_PARTIAL_FRAME
            }

            bufferInfo.offset = 0
            bufferInfo.size = sampleSize
            bufferInfo.presentationTimeUs = (rawPtsUs + (ptsOffsetUs ?: 0L)).coerceAtLeast(0L)
            bufferInfo.flags = codecFlags

            muxer.writeSampleData(dstTrackIndex, buffer, bufferInfo)
            sampleCount++
            if (!extractor.advance()) break
        }

        return sampleCount
    }
}
