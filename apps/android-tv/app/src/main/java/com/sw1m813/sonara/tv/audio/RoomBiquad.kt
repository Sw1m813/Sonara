// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's RoomBiquad.swift.

package com.sw1m813.sonara.tv.audio

import java.nio.ByteBuffer
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * One Audio EQ Cookbook biquad section. Coefficients match `RoomBand.responseDB`
 * exactly so Media3 applies the same room correction as AVAudioUnitEQ / MTAudioProcessingTap.
 */
class RoomBiquad(band: RoomBand, sampleRate: Double) {
    val b0: Double
    val b1: Double
    val b2: Double
    val a1: Double
    val a2: Double

    init {
        val a = 10.0.pow(band.gainDB / 40.0)
        val w0 = 2.0 * Math.PI * band.hz / sampleRate
        val cw = cos(w0)
        val sw = sin(w0)
        val alpha = sw / (2.0 * band.q)

        val rb0: Double
        val rb1: Double
        val rb2: Double
        val ra0: Double
        val ra1: Double
        val ra2: Double
        when (band.kind) {
            RoomBand.Kind.PEAK -> {
                rb0 = 1.0 + alpha * a
                rb1 = -2.0 * cw
                rb2 = 1.0 - alpha * a
                ra0 = 1.0 + alpha / a
                ra1 = -2.0 * cw
                ra2 = 1.0 - alpha / a
            }
            RoomBand.Kind.HIGH_PASS -> {
                rb0 = (1.0 + cw) / 2.0
                rb1 = -(1.0 + cw)
                rb2 = (1.0 + cw) / 2.0
                ra0 = 1.0 + alpha
                ra1 = -2.0 * cw
                ra2 = 1.0 - alpha
            }
            RoomBand.Kind.LOW_SHELF -> {
                val sA = sqrt(a)
                rb0 = a * ((a + 1.0) - (a - 1.0) * cw + 2.0 * sA * alpha)
                rb1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cw)
                rb2 = a * ((a + 1.0) - (a - 1.0) * cw - 2.0 * sA * alpha)
                ra0 = (a + 1.0) + (a - 1.0) * cw + 2.0 * sA * alpha
                ra1 = -2.0 * ((a - 1.0) + (a + 1.0) * cw)
                ra2 = (a + 1.0) + (a - 1.0) * cw - 2.0 * sA * alpha
            }
            RoomBand.Kind.HIGH_SHELF -> {
                val sA = sqrt(a)
                rb0 = a * ((a + 1.0) + (a - 1.0) * cw + 2.0 * sA * alpha)
                rb1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cw)
                rb2 = a * ((a + 1.0) + (a - 1.0) * cw - 2.0 * sA * alpha)
                ra0 = (a + 1.0) - (a - 1.0) * cw + 2.0 * sA * alpha
                ra1 = 2.0 * ((a - 1.0) - (a + 1.0) * cw)
                ra2 = (a + 1.0) - (a - 1.0) * cw - 2.0 * sA * alpha
            }
        }
        b0 = rb0 / ra0
        b1 = rb1 / ra0
        b2 = rb2 / ra0
        a1 = ra1 / ra0
        a2 = ra2 / ra0
    }

    /** Magnitude response in dB at `frequency` for a given sample rate. */
    fun magnitudeDB(atFrequency: Double, sampleRate: Double): Double {
        val w = 2.0 * Math.PI * atFrequency / sampleRate
        val c1 = cos(w)
        val s1 = -sin(w)
        val c2 = cos(2.0 * w)
        val s2 = -sin(2.0 * w)
        val nr = b0 + b1 * c1 + b2 * c2
        val ni = b1 * s1 + b2 * s2
        val dr = 1.0 + a1 * c1 + a2 * c2
        val di = a1 * s1 + a2 * s2
        return 10.0 * log10(max(1e-12, (nr * nr + ni * ni) / (dr * dr + di * di)))
    }
}

/**
 * Room-EQ cascade shared between the main thread and Media3's audio render thread.
 * Coefficients are rebuilt off the render path; the render thread copies the
 * prepared section array and resets delay state when the version advances.
 */
class RoomFilter(initialPlan: RoomPlan, initialBypass: Boolean) {
    private val lock = Any()
    private var pendingPlan: RoomPlan = initialPlan
    private var pendingBypass: Boolean = initialBypass
    private var sampleRate: Double = 48_000.0
    private var pendingSections: Array<RoomBiquad> = emptyArray()
    private var pendingGain: Double = 1.0
    private var version: Int = 0

    // Render-thread state only.
    private var appliedVersion: Int = -1
    private var sections: Array<RoomBiquad> = emptyArray()
    private var gain: Double = 1.0
    private val delay = DoubleArray(MAX_CHANNELS * RoomPlan.CAPACITY * 2)

    init {
        synchronized(lock) { rebuildLocked() }
    }

    fun update(plan: RoomPlan, bypass: Boolean) {
        synchronized(lock) {
            pendingPlan = plan
            pendingBypass = bypass
            rebuildLocked()
        }
    }

    fun prepare(sampleRateHz: Int, channels: Int) {
        synchronized(lock) {
            sampleRate = max(8_000.0, min(384_000.0, sampleRateHz.toDouble()))
            rebuildLocked()
        }
        resetState()
    }

    fun resetState() {
        delay.fill(0.0)
        appliedVersion = -1
    }

    private fun rebuildLocked() {
        val active = pendingPlan.isActive && !pendingBypass
        pendingSections = if (active) {
            val usable = pendingPlan.bands.take(RoomPlan.CAPACITY)
            Array(usable.size) { i -> RoomBiquad(usable[i], sampleRate) }
        } else {
            emptyArray()
        }
        pendingGain = if (active) 10.0.pow(pendingPlan.preampDB / 20.0) else 1.0
        version++
    }

    private fun sync() {
        synchronized(lock) {
            if (appliedVersion != version) {
                appliedVersion = version
                sections = pendingSections
                gain = pendingGain
                delay.fill(0.0)
            }
        }
    }

    fun processFloatInterleaved(samples: FloatArray, frameCount: Int, channels: Int) {
        if (frameCount <= 0 || channels <= 0) return
        sync()
        val count = sections.size
        val outputGain = gain
        if (count == 0) {
            if (outputGain != 1.0) {
                val g = outputGain.toFloat()
                val total = frameCount * channels
                for (i in 0 until total) samples[i] *= g
            }
            return
        }
        val activeCh = min(channels, MAX_CHANNELS)
        for (frame in 0 until frameCount) {
            val frameBase = frame * channels
            for (ch in 0 until activeCh) {
                val idx = frameBase + ch
                val dBase = ch * RoomPlan.CAPACITY * 2
                var s = samples[idx].toDouble() * outputGain
                for (b in 0 until count) {
                    val sec = sections[b]
                    val off = dBase + b * 2
                    val y = sec.b0 * s + delay[off]
                    delay[off] = sec.b1 * s - sec.a1 * y + delay[off + 1]
                    delay[off + 1] = sec.b2 * s - sec.a2 * y
                    s = y
                }
                samples[idx] = s.toFloat()
            }
        }
    }

    fun processFloatInterleaved(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val bytes = input.remaining()
        if (bytes <= 0 || channels <= 0) return
        sync()
        val totalSamples = bytes / 4
        val frameCount = totalSamples / channels
        val count = sections.size
        val outputGain = gain
        val activeCh = min(channels, MAX_CHANNELS)
        if (count == 0 && outputGain == 1.0) {
            output.put(input)
            return
        }
        val startPos = input.position()
        for (frame in 0 until frameCount) {
            for (ch in 0 until channels) {
                val pos = startPos + (frame * channels + ch) * 4
                val raw = input.getFloat(pos).toDouble()
                var s = raw * outputGain
                if (count > 0 && ch < activeCh) {
                    val dBase = ch * RoomPlan.CAPACITY * 2
                    for (b in 0 until count) {
                        val sec = sections[b]
                        val off = dBase + b * 2
                        val y = sec.b0 * s + delay[off]
                        delay[off] = sec.b1 * s - sec.a1 * y + delay[off + 1]
                        delay[off + 1] = sec.b2 * s - sec.a2 * y
                        s = y
                    }
                }
                output.putFloat(s.toFloat())
            }
        }
        val consumed = frameCount * channels * 4
        input.position(startPos + consumed)
    }

    fun processPcm16Interleaved(input: ByteBuffer, output: ByteBuffer, channels: Int) {
        val bytes = input.remaining()
        if (bytes <= 0 || channels <= 0) return
        sync()
        val totalSamples = bytes / 2
        val frameCount = totalSamples / channels
        val count = sections.size
        val outputGain = gain
        val activeCh = min(channels, MAX_CHANNELS)
        if (count == 0 && outputGain == 1.0) {
            output.put(input)
            return
        }
        val startPos = input.position()
        for (frame in 0 until frameCount) {
            for (ch in 0 until channels) {
                val pos = startPos + (frame * channels + ch) * 2
                val raw = input.getShort(pos).toDouble() / 32768.0
                var s = raw * outputGain
                if (count > 0 && ch < activeCh) {
                    val dBase = ch * RoomPlan.CAPACITY * 2
                    for (b in 0 until count) {
                        val sec = sections[b]
                        val off = dBase + b * 2
                        val y = sec.b0 * s + delay[off]
                        delay[off] = sec.b1 * s - sec.a1 * y + delay[off + 1]
                        delay[off + 1] = sec.b2 * s - sec.a2 * y
                        s = y
                    }
                }
                val pcm = (s * 32768.0).roundToInt().coerceIn(-32768, 32767)
                output.putShort(pcm.toShort())
            }
        }
        val consumed = frameCount * channels * 2
        input.position(startPos + consumed)
    }

    companion object {
        const val MAX_CHANNELS = 8
    }
}
