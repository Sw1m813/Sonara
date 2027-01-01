// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.audio.RoomBand
import com.sw1m813.sonara.tv.audio.RoomBiquad
import com.sw1m813.sonara.tv.audio.RoomFilter
import com.sw1m813.sonara.tv.audio.RoomMeasurement
import com.sw1m813.sonara.tv.audio.RoomPlacement
import com.sw1m813.sonara.tv.audio.RoomPlan
import com.sw1m813.sonara.tv.audio.RoomSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

class RoomAcousticsTest {
    @Test
    fun biquadMagnitudeMatchesCookbookResponseDB() {
        val bands = listOf(
            RoomBand(125.0, 2.5, 1.1, RoomBand.Kind.PEAK),
            RoomBand(70.0, 0.0, 0.707, RoomBand.Kind.HIGH_PASS),
            RoomBand(85.0, -5.5, 0.72, RoomBand.Kind.LOW_SHELF),
            RoomBand(8_500.0, -2.0, 0.7, RoomBand.Kind.HIGH_SHELF),
        )
        val freqs = doubleArrayOf(30.0, 70.0, 125.0, 500.0, 1_000.0, 4_000.0, 8_500.0, 16_000.0)
        for (band in bands) {
            val biquad = RoomBiquad(band, 48_000.0)
            for (hz in freqs) {
                val expected = band.responseDB(hz)
                val actual = biquad.magnitudeDB(hz, 48_000.0)
                assertEquals("Mismatch for ${band.kind} at $hz Hz", expected, actual, 0.05)
            }
        }
    }

    @Test
    fun preampPreventsClippingAndBypassIsUnity() {
        val settings = RoomSettings(enabled = true, placement = RoomPlacement.TV_BUILT_IN, strength = 1.0)
        val plan = settings.plan
        assertTrue(plan.isActive)
        assertTrue(plan.preampDB < 0.0)

        val filter = RoomFilter(plan, initialBypass = true)
        val samples = FloatArray(16) { 0.5f }
        val original = samples.copyOf()
        filter.processFloatInterleaved(samples, frameCount = 8, channels = 2)
        for (i in samples.indices) {
            assertEquals(original[i], samples[i], 1e-6f)
        }

        // PCM 16-bit processing changes signal when active
        val activeFilter = RoomFilter(plan, initialBypass = false)
        val input = ByteBuffer.allocate(256).order(ByteOrder.LITTLE_ENDIAN)
        repeat(128) { input.putShort(10_000) }
        input.flip()
        val output = ByteBuffer.allocate(256).order(ByteOrder.LITTLE_ENDIAN)
        activeFilter.processPcm16Interleaved(input, output, channels = 2)
        output.flip()
        assertTrue(output.remaining() == 256)
        assertTrue(abs(output.getShort(0).toInt() - 10_000) > 100)
    }

    @Test
    fun measurementFittingAndPlacementReset() {
        // Construct a synthetic room curve with a +6 dB resonance at ~120 Hz
        val curve = RoomMeasurement.FREQUENCIES.map { hz ->
            if (hz in 100.0..150.0) 6.0 else 0.0
        }
        val measurement = RoomMeasurement.create(curve, snrDB = 40.0)
        assertTrue(measurement.bands.isNotEmpty())
        assertTrue(measurement.bands.any { it.gainDB < -0.5 })

        val withMeas = RoomSettings(enabled = true, placement = RoomPlacement.TV_BUILT_IN, measurement = measurement)
        val changed = withMeas.withPlacement(RoomPlacement.CORNER)
        assertNull(changed.measurement)

        var weakFailed = false
        try {
            RoomMeasurement.create(curve, snrDB = 10.0)
        } catch (_: RoomMeasurement.Failure.WeakSignal) {
            weakFailed = true
        }
        assertTrue(weakFailed)
    }

    @Test
    fun disabledPlanIsEmpty() {
        assertEquals(RoomPlan.EMPTY, RoomSettings(enabled = false).plan)
    }
}
