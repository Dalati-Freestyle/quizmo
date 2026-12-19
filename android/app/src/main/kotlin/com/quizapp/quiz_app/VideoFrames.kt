package com.quizapp.quizmo

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Frames of the video at [source] for an animated meme export (#217): scaled
 * to [maxSide], [fps] per second and at most [maxMs] long, written to [target]
 * as raw RGBA one after the other. Returns width, height and their number, or
 * `null` when the video cannot be read.
 */
fun captureVideoFrames(
    source: String,
    target: File,
    maxSide: Int,
    fps: Int,
    maxMs: Int,
): Map<String, Int>? {
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(source)
        val length = retriever
            .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?.toLongOrNull() ?: return null
        val wanted = max(1, (min(length, maxMs.toLong()) * fps / 1000).toInt())
        var width = 0
        var height = 0
        var count = 0
        var pixels: ByteBuffer? = null
        BufferedOutputStream(FileOutputStream(target), 1 shl 16).use { out ->
            for (index in 0 until wanted) {
                val time = index * 1_000_000L / fps
                val option = MediaMetadataRetriever.OPTION_CLOSEST
                val frame = if (width > 0 &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1
                ) {
                    retriever.getScaledFrameAtTime(time, option, width, height)
                } else {
                    retriever.getFrameAtTime(time, option)
                } ?: break
                if (width == 0) {
                    val scale = min(1.0, maxSide.toDouble() / max(frame.width, frame.height))
                    width = max(1, (frame.width * scale).roundToInt())
                    height = max(1, (frame.height * scale).roundToInt())
                }
                val scaled = if (frame.width == width && frame.height == height) {
                    frame
                } else {
                    Bitmap.createScaledBitmap(frame, width, height, true)
                }
                // Decoders may hand out other formats, e.g. RGB_565.
                val rgba = if (scaled.config == Bitmap.Config.ARGB_8888) {
                    scaled
                } else {
                    scaled.copy(Bitmap.Config.ARGB_8888, false)
                }
                val buffer = pixels
                    ?: ByteBuffer.allocate(width * height * 4).also { pixels = it }
                buffer.rewind()
                rgba.copyPixelsToBuffer(buffer)
                out.write(buffer.array())
                count++
                if (rgba !== scaled) rgba.recycle()
                if (scaled !== frame) scaled.recycle()
                frame.recycle()
            }
        }
        return if (count == 0) {
            null
        } else {
            mapOf("width" to width, "height" to height, "count" to count)
        }
    } finally {
        retriever.release()
    }
}
