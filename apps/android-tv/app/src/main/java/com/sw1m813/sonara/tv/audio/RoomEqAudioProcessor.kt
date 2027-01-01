// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.audio

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import java.nio.ByteBuffer

/**
 * Media3 AudioProcessor applying Sonara's room-EQ biquad cascade in real time.
 * Supports PCM 16-bit and PCM Float32 across 1–8 channels at 8–384 kHz.
 */
@UnstableApi
class RoomEqAudioProcessor(
    initialPlan: RoomPlan = RoomPlan.EMPTY,
    initialBypass: Boolean = true,
) : BaseAudioProcessor() {

    private val filter = RoomFilter(initialPlan, initialBypass)

    fun update(plan: RoomPlan, bypass: Boolean) {
        filter.update(plan, bypass)
    }

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        val supportedEncoding = inputAudioFormat.encoding == C.ENCODING_PCM_16BIT ||
            inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val supportedChannels = inputAudioFormat.channelCount in 1..RoomFilter.MAX_CHANNELS
        val supportedRate = inputAudioFormat.sampleRate in 8_000..384_000
        if (!supportedEncoding || !supportedChannels || !supportedRate) {
            throw UnhandledAudioFormatException(inputAudioFormat)
        }
        filter.prepare(inputAudioFormat.sampleRate, inputAudioFormat.channelCount)
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val remaining = inputBuffer.remaining()
        if (remaining == 0) return
        val out = replaceOutputBuffer(remaining)
        when (inputAudioFormat.encoding) {
            C.ENCODING_PCM_16BIT -> filter.processPcm16Interleaved(inputBuffer, out, inputAudioFormat.channelCount)
            C.ENCODING_PCM_FLOAT -> filter.processFloatInterleaved(inputBuffer, out, inputAudioFormat.channelCount)
            else -> out.put(inputBuffer)
        }
        out.flip()
    }

    override fun onFlush() {
        filter.resetState()
    }

    override fun onReset() {
        filter.resetState()
    }
}
