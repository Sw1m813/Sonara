package com.sw1m813.sonara

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.min

/**
 * Lossless linear PCM microphone capture for Room Acoustics calibration.
 * Uses MediaRecorder.AudioSource.UNPROCESSED when supported (API 24+) to bypass
 * OS noise suppression, echo cancellation, and AGC, with zero voice effects.
 */
object RawAudioCapture {
    private const val SAMPLE_RATE = 48000
    private val running = AtomicBoolean(false)
    private val cancelled = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())

    fun supportsUnprocessed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        val am = context.getSystemService(AudioManager::class.java) ?: return false
        return am.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
    }

    fun probe(context: Context): Map<String, Any> {
        val raw = supportsUnprocessed(context)
        val encoding = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            AudioFormat.ENCODING_PCM_FLOAT
        } else {
            AudioFormat.ENCODING_PCM_16BIT
        }
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            encoding,
        )
        val bitDepth = if (encoding == AudioFormat.ENCODING_PCM_FLOAT && minBuf > 0) 32 else 16
        return mapOf(
            "available" to (minBuf > 0),
            "isLosslessRaw" to raw,
            "sampleRateHz" to SAMPLE_RATE,
            "bitDepth" to bitDepth,
            "deviceName" to if (raw) "Android UNPROCESSED Mic" else "Android Mic (VOICE_RECOGNITION)",
            "headphoneConnected" to isHeadphoneConnected(context),
        )
    }

    fun isHeadphoneConnected(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val am = context.getSystemService(AudioManager::class.java) ?: return false
        val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        for (dev in outputs) {
            when (dev.type) {
                AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                AudioDeviceInfo.TYPE_USB_HEADSET,
                AudioDeviceInfo.TYPE_HEARING_AID -> return true
                AudioDeviceInfo.TYPE_BLE_HEADSET -> return true
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> {
                    val name = (dev.productName ?: "").toString().lowercase()
                    if (name.contains("buds") ||
                        name.contains("pods") ||
                        name.contains("headphone") ||
                        name.contains("headset") ||
                        name.contains("wh-") ||
                        name.contains("wf-") ||
                        name.contains("ear") ||
                        name.contains("耳机")
                    ) {
                        return true
                    }
                }
            }
        }
        return false
    }

    fun cancel() {
        cancelled.set(true)
    }

    @SuppressLint("MissingPermission")
    fun recordRawPcm(
        context: Context,
        durationMs: Int,
        callback: (Map<String, Any>) -> Unit,
    ) {
        if (!running.compareAndSet(false, true)) {
            callback(mapOf("ok" to false, "error" to "capture_in_progress"))
            return
        }
        cancelled.set(false)
        val clampedMs = durationMs.coerceIn(1000, 15000)

        Thread({
            var recorder: AudioRecord? = null
            try {
                val raw = supportsUnprocessed(context)
                val source = if (raw && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    MediaRecorder.AudioSource.UNPROCESSED
                } else {
                    MediaRecorder.AudioSource.VOICE_RECOGNITION
                }

                var useFloat = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                var encoding = if (useFloat) {
                    AudioFormat.ENCODING_PCM_FLOAT
                } else {
                    AudioFormat.ENCODING_PCM_16BIT
                }
                var minBuf = AudioRecord.getMinBufferSize(
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    encoding,
                )
                if (minBuf <= 0 && useFloat) {
                    useFloat = false
                    encoding = AudioFormat.ENCODING_PCM_16BIT
                    minBuf = AudioRecord.getMinBufferSize(
                        SAMPLE_RATE,
                        AudioFormat.CHANNEL_IN_MONO,
                        encoding,
                    )
                }
                if (minBuf <= 0) {
                    postResult(callback, mapOf("ok" to false, "error" to "audiorecord_unsupported"))
                    return@Thread
                }

                val format = AudioFormat.Builder()
                    .setEncoding(encoding)
                    .setSampleRate(SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build()
                recorder = AudioRecord.Builder()
                    .setAudioSource(source)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(maxOf(minBuf * 4, SAMPLE_RATE / 2 * (if (useFloat) 4 else 2)))
                    .build()

                if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                    postResult(callback, mapOf("ok" to false, "error" to "audiorecord_init_failed"))
                    return@Thread
                }

                val totalSamples = (SAMPLE_RATE.toLong() * clampedMs / 1000L).toInt()
                val out = FloatArray(totalSamples)
                var written = 0

                recorder.startRecording()
                if (useFloat && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    val chunk = FloatArray(2048)
                    while (written < totalSamples && !cancelled.get()) {
                        val toRead = min(chunk.size, totalSamples - written)
                        val n = recorder.read(chunk, 0, toRead, AudioRecord.READ_BLOCKING)
                        if (n <= 0) break
                        System.arraycopy(chunk, 0, out, written, n)
                        written += n
                    }
                } else {
                    val chunk = ShortArray(2048)
                    while (written < totalSamples && !cancelled.get()) {
                        val toRead = min(chunk.size, totalSamples - written)
                        val n = recorder.read(chunk, 0, toRead)
                        if (n <= 0) break
                        for (i in 0 until n) {
                            out[written + i] = chunk[i].toFloat() / 32768f
                        }
                        written += n
                    }
                }

                try {
                    recorder.stop()
                } catch (_: Exception) {
                }

                if (cancelled.get()) {
                    postResult(callback, mapOf("ok" to false, "error" to "cancelled"))
                    return@Thread
                }
                if (written <= 0) {
                    postResult(callback, mapOf("ok" to false, "error" to "empty_capture"))
                    return@Thread
                }

                val bytes = ByteArray(written * 4)
                ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().put(out, 0, written)
                postResult(
                    callback,
                    mapOf(
                        "ok" to true,
                        "isLosslessRaw" to raw,
                        "sampleRateHz" to SAMPLE_RATE,
                        "bitDepth" to if (useFloat) 32 else 16,
                        "deviceName" to if (raw) "Android UNPROCESSED Mic" else "Android Mic (VOICE_RECOGNITION)",
                        "samples" to bytes,
                    ),
                )
            } catch (e: Exception) {
                postResult(callback, mapOf("ok" to false, "error" to (e.message ?: "capture_failed")))
            } finally {
                try {
                    recorder?.release()
                } catch (_: Exception) {
                }
                running.set(false)
            }
        }, "sonara-raw-capture").start()
    }

    private fun postResult(callback: (Map<String, Any>) -> Unit, payload: Map<String, Any>) {
        mainHandler.post { callback(payload) }
    }
}
