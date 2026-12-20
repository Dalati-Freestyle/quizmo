package com.quizapp.quizmo

import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLExt
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.Matrix
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

/**
 * Moving memes as MP4 files (H.264, no sound) with the codecs of the device.
 * The graphics chip draws every picture onto the input of the encoder, so
 * only one picture is held at a time.
 *
 * A writer belongs to the thread that made it (its OpenGL context does).
 */
class MemeVideoWriter(
    target: String,
    private val width: Int,
    private val height: Int,
    fps: Double,
) {
    private val encoder: MediaCodec
    private val input: Surface
    private val muxer: MediaMuxer
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    private var display = EGL14.EGL_NO_DISPLAY
    private var context = EGL14.EGL_NO_CONTEXT
    private var surface = EGL14.EGL_NO_SURFACE
    private var flat: Painter? = null
    private var picture = 0
    private var endUs = 0L

    init {
        val (codec, entry) = startEncoder(width, height, fps)
        encoder = codec
        input = entry
        muxer = MediaMuxer(target, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            connect()
        } catch (error: Exception) {
            release()
            throw error
        }
    }

    private fun connect() {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val version = IntArray(2)
        check(EGL14.eglInitialize(display, version, 0, version, 1)) { "eglInitialize" }
        val configs = arrayOfNulls<EGLConfig>(1)
        val found = IntArray(1)
        val wanted = intArrayOf(
            EGL14.EGL_RED_SIZE, 8,
            EGL14.EGL_GREEN_SIZE, 8,
            EGL14.EGL_BLUE_SIZE, 8,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGLExt.EGL_RECORDABLE_ANDROID, 1,
            EGL14.EGL_NONE,
        )
        check(
            EGL14.eglChooseConfig(display, wanted, 0, configs, 0, 1, found, 0) && found[0] > 0,
        ) { "eglChooseConfig" }
        context = EGL14.eglCreateContext(
            display,
            configs[0],
            EGL14.EGL_NO_CONTEXT,
            intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE),
            0,
        )
        surface = EGL14.eglCreateWindowSurface(
            display,
            configs[0],
            input,
            intArrayOf(EGL14.EGL_NONE),
            0,
        )
        check(EGL14.eglMakeCurrent(display, surface, surface, context)) { "eglMakeCurrent" }
        GLES20.glViewport(0, 0, width, height)
    }

    /** Adds an opaque RGBA picture of the size of the video. */
    fun add(rgba: ByteBuffer, timeUs: Long, durationUs: Long) {
        val painter = flat ?: Painter(external = false).also { flat = it }
        picture = uploadTexture(picture, rgba, width, height)
        painter.draw(picture, UPRIGHT)
        show(timeUs, durationUs)
    }

    /** Hands what was drawn to the encoder. */
    fun show(timeUs: Long, durationUs: Long) {
        checkGl()
        EGLExt.eglPresentationTimeANDROID(display, surface, timeUs * 1000)
        check(EGL14.eglSwapBuffers(display, surface)) { "eglSwapBuffers" }
        endUs = timeUs + durationUs
        drain(end = false)
    }

    /** Completes the file. */
    fun finish() {
        encoder.signalEndOfInputStream()
        drain(end = true)
        check(track >= 0) { "no pictures" }
        // An empty end mark tells how long the last picture stays.
        info.set(0, 0, endUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
        muxer.writeSampleData(track, ByteBuffer.allocate(0), info)
        muxer.stop()
    }

    fun release() {
        if (display !== EGL14.EGL_NO_DISPLAY) {
            EGL14.eglMakeCurrent(
                display,
                EGL14.EGL_NO_SURFACE,
                EGL14.EGL_NO_SURFACE,
                EGL14.EGL_NO_CONTEXT,
            )
            if (surface !== EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface)
            if (context !== EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
            // The display is shared with the app and stays initialised.
            EGL14.eglReleaseThread()
            display = EGL14.EGL_NO_DISPLAY
        }
        input.release()
        encoder.release()
        try {
            muxer.release()
        } catch (_: IllegalStateException) {
            // A video that was given up has nothing to close.
        }
    }

    private fun drain(end: Boolean) {
        val patience = System.nanoTime() + TimeUnit.SECONDS.toNanos(STALL_SECONDS)
        while (true) {
            val index = encoder.dequeueOutputBuffer(info, if (end) 10_000 else 0)
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER) {
                if (!end) return
                check(System.nanoTime() < patience) { "the encoder stalls" }
            } else if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track = muxer.addTrack(encoder.outputFormat)
                muxer.start()
            } else if (index >= 0) {
                val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                // The codec configuration is part of the format already.
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && !config) {
                    info.flags = info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME
                    muxer.writeSampleData(track, encoder.getOutputBuffer(index)!!, info)
                }
                encoder.releaseOutputBuffer(index, false)
                if (last) return
            }
        }
    }
}

private const val MIME = MediaFormat.MIMETYPE_VIDEO_AVC
private const val STALL_SECONDS = 10L

private val UPRIGHT = FloatArray(16).also { Matrix.setIdentityM(it, 0) }

/** The first encoder of the device that takes this size. */
private fun startEncoder(width: Int, height: Int, fps: Double): Pair<MediaCodec, Surface> {
    val rate = fps.coerceIn(1.0, 120.0)
    val format = MediaFormat.createVideoFormat(MIME, width, height).apply {
        setInteger(
            MediaFormat.KEY_COLOR_FORMAT,
            MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
        )
        setInteger(
            MediaFormat.KEY_BIT_RATE,
            (0.15 * width * height * rate).coerceIn(400_000.0, 8_000_000.0).toInt(),
        )
        setInteger(MediaFormat.KEY_FRAME_RATE, rate.roundToInt().coerceAtLeast(1))
        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 5)
        setInteger(MediaFormat.KEY_COLOR_STANDARD, MediaFormat.COLOR_STANDARD_BT709)
        setInteger(MediaFormat.KEY_COLOR_RANGE, MediaFormat.COLOR_RANGE_LIMITED)
        setInteger(MediaFormat.KEY_COLOR_TRANSFER, MediaFormat.COLOR_TRANSFER_SDR_VIDEO)
    }
    var problem: Exception? = null
    for (codec in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
        if (!codec.isEncoder || MIME !in codec.supportedTypes) continue
        var encoder: MediaCodec? = null
        var input: Surface? = null
        try {
            encoder = MediaCodec.createByCodecName(codec.name)
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            input = encoder.createInputSurface()
            encoder.start()
            return encoder to input
        } catch (error: Exception) {
            problem = error
            input?.release()
            encoder?.release()
        }
    }
    throw IllegalStateException("no H.264 encoder for ${width}x$height", problem)
}

private fun checkGl() {
    val error = GLES20.glGetError()
    check(error == GLES20.GL_NO_ERROR) { "OpenGL error $error" }
}

private fun uploadTexture(known: Int, rgba: ByteBuffer, width: Int, height: Int): Int {
    val texture = if (known != 0) known else newTexture(GLES20.GL_TEXTURE_2D)
    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture)
    GLES20.glTexImage2D(
        GLES20.GL_TEXTURE_2D,
        0,
        GLES20.GL_RGBA,
        width,
        height,
        0,
        GLES20.GL_RGBA,
        GLES20.GL_UNSIGNED_BYTE,
        rgba,
    )
    return texture
}

private fun newTexture(kind: Int): Int {
    val names = IntArray(1)
    GLES20.glGenTextures(1, names, 0)
    GLES20.glBindTexture(kind, names[0])
    for ((key, value) in listOf(
        GLES20.GL_TEXTURE_MIN_FILTER to GLES20.GL_LINEAR,
        GLES20.GL_TEXTURE_MAG_FILTER to GLES20.GL_LINEAR,
        GLES20.GL_TEXTURE_WRAP_S to GLES20.GL_CLAMP_TO_EDGE,
        GLES20.GL_TEXTURE_WRAP_T to GLES20.GL_CLAMP_TO_EDGE,
    )) {
        GLES20.glTexParameteri(kind, key, value)
    }
    return names[0]
}

/**
 * Draws a texture over the whole picture: one of rows from top to bottom, or
 * (`external`) what a decoder put out. The part [left]..[bottom] of the
 * upright picture fills the target. Four points [stepX] and [stepY] apart are
 * averaged, so a picture scaled down does not flicker.
 */
private class Painter(
    private val external: Boolean,
    left: Float = 0f,
    top: Float = 0f,
    right: Float = 1f,
    bottom: Float = 1f,
    private val stepX: Float = 0f,
    private val stepY: Float = 0f,
) {
    private val program: Int
    private val corners = floats(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f)

    // Textures of a decoder start at the bottom, uploaded ones at the top.
    private val places = if (external) {
        floats(left, 1 - bottom, right, 1 - bottom, left, 1 - top, right, 1 - top)
    } else {
        floats(left, bottom, right, bottom, left, top, right, top)
    }

    init {
        val kind = if (external) "samplerExternalOES" else "sampler2D"
        val extension =
            if (external) "#extension GL_OES_EGL_image_external : require\n" else ""
        program = GLES20.glCreateProgram()
        for ((type, source) in listOf(
            GLES20.GL_VERTEX_SHADER to """
                uniform mat4 turn;
                attribute vec4 corner;
                attribute vec2 place;
                varying vec2 at;
                varying vec2 stepX;
                varying vec2 stepY;
                uniform vec2 size;
                void main() {
                  gl_Position = corner;
                  at = (turn * vec4(place, 0.0, 1.0)).xy;
                  stepX = (turn * vec4(size.x, 0.0, 0.0, 0.0)).xy;
                  stepY = (turn * vec4(0.0, size.y, 0.0, 0.0)).xy;
                }
            """.trimIndent(),
            GLES20.GL_FRAGMENT_SHADER to extension + """
                precision highp float;
                varying vec2 at;
                varying vec2 stepX;
                varying vec2 stepY;
                uniform $kind picture;
                void main() {
                  gl_FragColor = (
                    texture2D(picture, at - 0.25 * stepX - 0.25 * stepY) +
                    texture2D(picture, at + 0.25 * stepX - 0.25 * stepY) +
                    texture2D(picture, at - 0.25 * stepX + 0.25 * stepY) +
                    texture2D(picture, at + 0.25 * stepX + 0.25 * stepY)) * 0.25;
                }
            """.trimIndent(),
        )) {
            val shader = GLES20.glCreateShader(type)
            GLES20.glShaderSource(shader, source)
            GLES20.glCompileShader(shader)
            GLES20.glAttachShader(program, shader)
            GLES20.glDeleteShader(shader)
        }
        GLES20.glLinkProgram(program)
        val linked = IntArray(1)
        GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, linked, 0)
        check(linked[0] == GLES20.GL_TRUE) { GLES20.glGetProgramInfoLog(program) }
    }

    fun draw(texture: Int, turn: FloatArray) {
        GLES20.glUseProgram(program)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(
            if (external) GLES11Ext.GL_TEXTURE_EXTERNAL_OES else GLES20.GL_TEXTURE_2D,
            texture,
        )
        GLES20.glUniformMatrix4fv(
            GLES20.glGetUniformLocation(program, "turn"),
            1,
            false,
            turn,
            0,
        )
        GLES20.glUniform2f(GLES20.glGetUniformLocation(program, "size"), stepX, stepY)
        for ((name, values) in listOf("corner" to corners, "place" to places)) {
            val attribute = GLES20.glGetAttribLocation(program, name)
            GLES20.glEnableVertexAttribArray(attribute)
            GLES20.glVertexAttribPointer(attribute, 2, GLES20.GL_FLOAT, false, 0, values)
        }
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
    }

    private fun floats(vararg values: Float): FloatBuffer =
        ByteBuffer.allocateDirect(values.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .apply {
                put(values)
                rewind()
            }
}

/**
 * How far apart the averaged points lie when [share] of [source] pixels
 * becomes [target] pixels; 0 (the pixel itself) when nothing is scaled down.
 */
private fun spread(share: Float, source: Int, target: Int): Float {
    val ratio = share * source / target
    return if (ratio <= 1) 0f else share / target * (1 - 1 / ratio)
}

/** What to make of a video template. */
class MemeVideoJob(
    val source: String,
    val target: String,
    /** The texts: premultiplied RGBA of the size of the video. */
    val overlay: ByteArray,
    val width: Int,
    val height: Int,
    /** The shown part of the upright picture, as shares of it. */
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
    val fps: Double,
    val maxMs: Int,
)

/**
 * Writes the video of [job] with the texts and returns its number of frames.
 * Throws when the device cannot read or write it.
 */
fun writeMemeVideo(job: MemeVideoJob): Int {
    val writer = MemeVideoWriter(job.target, job.width, job.height, job.fps)
    val extractor = MediaExtractor()
    val arrivals = HandlerThread("meme-video").apply { start() }
    var decoder: MediaCodec? = null
    var texture: SurfaceTexture? = null
    var output: Surface? = null
    try {
        extractor.setDataSource(job.source)
        val track = (0 until extractor.trackCount).first {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)
                ?.startsWith("video/") == true
        }
        extractor.selectTrack(track)
        val format = extractor.getTrackFormat(track)

        val turned = format.containsKey(MediaFormat.KEY_ROTATION) &&
            format.getInteger(MediaFormat.KEY_ROTATION) % 180 != 0
        val stored = format.getInteger(MediaFormat.KEY_WIDTH) to
            format.getInteger(MediaFormat.KEY_HEIGHT)
        val (sourceWidth, sourceHeight) =
            if (turned) stored.second to stored.first else stored
        val video = Painter(
            external = true,
            job.left,
            job.top,
            job.right,
            job.bottom,
            stepX = spread(job.right - job.left, sourceWidth, job.width),
            stepY = spread(job.bottom - job.top, sourceHeight, job.height),
        )
        val texts = Painter(external = false)
        val overlay = uploadTexture(
            0,
            ByteBuffer.allocateDirect(job.overlay.size).apply {
                put(job.overlay)
                rewind()
            },
            job.width,
            job.height,
        )
        val pictures = newTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
        val arrived = Semaphore(0)
        texture = SurfaceTexture(pictures).apply {
            setOnFrameAvailableListener({ arrived.release() }, Handler(arrivals.looper))
        }
        output = Surface(texture)
        decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        decoder.configure(format, output, null, 0)
        decoder.start()

        val info = MediaCodec.BufferInfo()
        val turn = FloatArray(16)
        val usual = (1_000_000 / job.fps).toLong()
        val limit = job.maxMs * 1000L
        var fed = false
        var first = 0L
        // A picture is written once the next one tells how long it stays.
        var waiting = -1L
        var count = 0
        var patience = System.nanoTime() + TimeUnit.SECONDS.toNanos(STALL_SECONDS)
        while (true) {
            if (!fed) {
                val index = decoder.dequeueInputBuffer(0)
                if (index >= 0) {
                    val size = extractor.readSampleData(decoder.getInputBuffer(index)!!, 0)
                    if (size < 0) {
                        decoder.queueInputBuffer(
                            index,
                            0,
                            0,
                            0,
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                        )
                        fed = true
                    } else {
                        decoder.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val index = decoder.dequeueOutputBuffer(info, 5_000)
            if (index < 0) {
                check(System.nanoTime() < patience) { "the decoder stalls" }
                continue
            }
            patience = System.nanoTime() + TimeUnit.SECONDS.toNanos(STALL_SECONDS)
            val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
            var over = last
            if (info.size > 0) {
                if (count == 0) first = info.presentationTimeUs
                val time = info.presentationTimeUs - first
                if (time < limit) {
                    decoder.releaseOutputBuffer(index, true)
                    check(arrived.tryAcquire(STALL_SECONDS, TimeUnit.SECONDS)) {
                        "the decoder shows nothing"
                    }
                    texture.updateTexImage()
                    texture.getTransformMatrix(turn)
                    GLES20.glDisable(GLES20.GL_BLEND)
                    video.draw(pictures, turn)
                    GLES20.glEnable(GLES20.GL_BLEND)
                    GLES20.glBlendFunc(GLES20.GL_ONE, GLES20.GL_ONE_MINUS_SRC_ALPHA)
                    texts.draw(overlay, UPRIGHT)
                    writer.show(time, if (waiting < 0) usual else maxOf(1, time - waiting))
                    waiting = time
                    count++
                } else {
                    decoder.releaseOutputBuffer(index, false)
                    over = true
                }
            } else {
                decoder.releaseOutputBuffer(index, false)
            }
            if (over) break
        }
        check(count > 0) { "no pictures" }
        writer.finish()
        return count
    } finally {
        decoder?.release()
        output?.release()
        texture?.release()
        arrivals.quitSafely()
        extractor.release()
        writer.release()
    }
}

/**
 * The calls of the app (channel `quizmo/system`): `memeVideo` writes a video
 * template in one go; the frames of GIF and WebP templates come finished, one
 * by one, through `memeVideoOpen`, `memeVideoAdd` and `memeVideoClose`. All of
 * it runs one after the other on a thread of its own.
 */
class MemeVideoCalls {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var open: MemeVideoWriter? = null

    /** Whether [call] was one of them. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        val work: () -> Any? = when (call.method) {
            "memeVideo" -> {
                {
                    writeMemeVideo(
                        MemeVideoJob(
                            source = call.argument<String>("source")!!,
                            target = call.argument<String>("target")!!,
                            overlay = call.argument<ByteArray>("overlay")!!,
                            width = call.argument<Int>("width")!!,
                            height = call.argument<Int>("height")!!,
                            left = call.argument<Double>("left")!!.toFloat(),
                            top = call.argument<Double>("top")!!.toFloat(),
                            right = call.argument<Double>("right")!!.toFloat(),
                            bottom = call.argument<Double>("bottom")!!.toFloat(),
                            fps = call.argument<Double>("fps")!!,
                            maxMs = call.argument<Int>("maxMs")!!,
                        ),
                    )
                }
            }
            "memeVideoOpen" -> {
                {
                    close(keep = false)
                    open = MemeVideoWriter(
                        call.argument<String>("target")!!,
                        call.argument<Int>("width")!!,
                        call.argument<Int>("height")!!,
                        call.argument<Double>("fps")!!,
                    )
                    true
                }
            }
            "memeVideoAdd" -> {
                {
                    val rgba = call.argument<ByteArray>("rgba")!!
                    open!!.add(
                        ByteBuffer.allocateDirect(rgba.size).apply {
                            put(rgba)
                            rewind()
                        },
                        call.argument<Number>("time")!!.toLong(),
                        call.argument<Number>("duration")!!.toLong(),
                    )
                    true
                }
            }
            "memeVideoClose" -> {
                {
                    close(keep = call.argument<Boolean>("keep") == true)
                    true
                }
            }
            else -> return false
        }
        worker.execute {
            val answer = runCatching(work)
            main.post {
                answer.fold(
                    { result.success(it) },
                    { result.error("video", it.toString(), null) },
                )
            }
        }
        return true
    }

    private fun close(keep: Boolean) {
        val writer = open ?: return
        open = null
        try {
            if (keep) writer.finish()
        } finally {
            writer.release()
        }
    }
}
