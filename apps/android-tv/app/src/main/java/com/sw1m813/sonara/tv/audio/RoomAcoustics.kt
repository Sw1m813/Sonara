// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's RoomAcoustics.swift.

package com.sw1m813.sonara.tv.audio

import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

enum class RoomPlacement(val wireValue: String, val title: String, val rolloffHz: Double) {
    TV_BUILT_IN("tvBuiltIn", "电视内置扬声器", 95.0),
    FREE_STANDING("freeStanding", "独立音箱", 55.0),
    NEAR_WALL("nearWall", "靠墙摆放", 52.0),
    CORNER("corner", "墙角摆放", 48.0);

    val preset: List<RoomBand>
        get() = when (this) {
            TV_BUILT_IN -> listOf(
                RoomBand(70.0, 0.0, 0.707, RoomBand.Kind.HIGH_PASS),
                RoomBand(125.0, 1.6, 1.1),
                RoomBand(290.0, -2.4, 1.3),
                RoomBand(2_400.0, 2.2, 1.1),
                RoomBand(8_500.0, -1.2, 0.7, RoomBand.Kind.HIGH_SHELF),
            )
            FREE_STANDING -> listOf(
                RoomBand(80.0, 0.6, 1.0),
                RoomBand(9_000.0, -0.5, 0.7, RoomBand.Kind.HIGH_SHELF),
            )
            NEAR_WALL -> listOf(
                RoomBand(110.0, -2.8, 1.0),
                RoomBand(220.0, -1.2, 1.2),
                RoomBand(2_800.0, 0.8, 1.1),
            )
            CORNER -> listOf(
                RoomBand(85.0, -5.2, 1.1),
                RoomBand(175.0, -2.6, 1.2),
                RoomBand(340.0, -1.0, 1.3),
                RoomBand(2_600.0, 1.0, 1.1),
            )
        }

    companion object {
        fun fromWire(value: String?): RoomPlacement =
            entries.firstOrNull { it.wireValue == value } ?: TV_BUILT_IN
    }
}

enum class RoomTone(val wireValue: String, val title: String) {
    NATURAL("natural", "自然"),
    VOCAL("vocal", "人声"),
    CINEMA("cinema", "影院"),
    NIGHT("night", "夜间");

    companion object {
        fun fromWire(value: String?): RoomTone =
            entries.firstOrNull { it.wireValue == value } ?: NATURAL
    }
}

data class RoomBand(
    val hz: Double,
    val gainDB: Double,
    val q: Double,
    val kind: Kind = Kind.PEAK,
) {
    enum class Kind { PEAK, HIGH_PASS, LOW_SHELF, HIGH_SHELF }

    /**
     * Audio EQ Cookbook biquad magnitude at Sonara's reference rate (48 kHz).
     * Factor out the common unit delay before squaring the two magnitudes.
     */
    fun responseDB(atFrequency: Double): Double {
        val w0 = Math.PI * hz / 24_000.0
        val w = Math.PI * max(10.0, min(23_520.0, atFrequency)) / 24_000.0
        val c0 = cos(w0)
        val c = cos(w)
        val real = c - c0
        val imag = sin(w0) * sin(w) / (2.0 * q)
        val a = 10.0.pow(gainDB / 40.0)
        val ratio = when (kind) {
            Kind.PEAK ->
                (sq(real) + sq(imag * a)) / (sq(real) + sq(imag / a))
            Kind.HIGH_PASS ->
                sq((1.0 + c0) * (c - 1.0) / 2.0) / (sq(real) + sq(imag))
            Kind.HIGH_SHELF, Kind.LOW_SHELF -> {
                val p = (a + 1.0) * real
                val sign = if (kind == Kind.LOW_SHELF) 1.0 else -1.0
                val r = sign * (a - 1.0) * (1.0 - c * c0)
                val d = 4.0 * a * sq(imag)
                sq(a) * (sq(p + r) + d) / (sq(p - r) + d)
            }
        }
        return 10.0 * log10(max(1e-12, ratio))
    }

    private fun sq(x: Double): Double = x * x
}

data class RoomPlan(val bands: List<RoomBand>) {
    val preampDB: Double
    val isActive: Boolean get() = bands.isNotEmpty()

    init {
        preampDB = if (bands.isEmpty()) {
            0.0
        } else {
            // Sample the combined response, including exact filter centers, to
            // account for overlapping boosts. Leave 0.5 dB additional headroom.
            val grid = ArrayList<Double>(96 + bands.size)
            for (i in 0 until 96) {
                grid.add(20.0 * 1_000.0.pow(i.toDouble() / 95.0))
            }
            for (band in bands) grid.add(band.hz)
            var peak = 0.0
            for (hz in grid) {
                var sum = 0.0
                for (band in bands) sum += band.responseDB(hz)
                if (sum > peak) peak = sum
            }
            if (peak > 0.05) -(peak + 0.5) else 0.0
        }
    }

    fun responseDB(atHz: Double): Double {
        var sum = 0.0
        for (band in bands) sum += band.responseDB(atHz)
        return sum
    }

    fun outputDB(atHz: Double): Double = responseDB(atHz) + preampDB

    companion object {
        // Up to 9 fitted bands, 2 tone bands, 3 quick controls and 2 trims.
        const val CAPACITY = 16
        val EMPTY = RoomPlan(emptyList())
    }
}

data class RoomSettings(
    val enabled: Boolean = false,
    val placement: RoomPlacement = RoomPlacement.TV_BUILT_IN,
    val tone: RoomTone = RoomTone.NATURAL,
    val strength: Double = 0.85,
    val reduceBass: Boolean = false,
    val enhanceDialogue: Boolean = false,
    val bassTrimDB: Double = 0.0,
    val clarityDB: Double = 0.0,
    val measurement: RoomMeasurement? = null,
) {
    /** Matches Swift's didSet: changing placement clears any saved sweep result. */
    fun withPlacement(next: RoomPlacement): RoomSettings =
        if (next != placement) copy(placement = next, measurement = null) else this

    val plan: RoomPlan
        get() {
            if (!enabled || !strength.isFinite() || strength <= 0.0) return RoomPlan.EMPTY
            val rolloff = measurement?.rolloffHz ?: placement.rolloffHz
            val base = measurement?.bands ?: placement.preset
            val bands = ArrayList<RoomBand>(RoomPlan.CAPACITY)
            val scale = min(strength, 1.0)
            for (band in base) {
                if (band.kind == RoomBand.Kind.HIGH_PASS) {
                    if (strength >= 0.25) bands.add(band)
                    continue
                }
                val gain = band.gainDB * scale
                if (abs(gain) < 0.08) continue
                if (gain >= 0.0 && band.hz < rolloff) continue
                bands.add(RoomBand(band.hz, max(-10.0, min(4.5, gain)), band.q, band.kind))
            }

            when (tone) {
                RoomTone.NATURAL -> Unit
                RoomTone.VOCAL -> {
                    bands.add(RoomBand(210.0, -1.6, 1.1))
                    bands.add(RoomBand(2_200.0, 2.0, 1.1))
                }
                RoomTone.CINEMA -> {
                    bands.add(RoomBand(max(65.0, rolloff * 1.1), 2.0, 0.9))
                    bands.add(RoomBand(9_500.0, 1.2, 0.7, RoomBand.Kind.HIGH_SHELF))
                }
                RoomTone.NIGHT -> {
                    bands.add(RoomBand(52.0, -4.5, 0.85))
                    bands.add(RoomBand(2_500.0, 1.6, 1.1))
                }
            }
            if (reduceBass) bands.add(RoomBand(85.0, -5.5, 0.72, RoomBand.Kind.LOW_SHELF))
            if (enhanceDialogue) {
                bands.add(RoomBand(240.0, -1.4, 1.2))
                bands.add(RoomBand(2_250.0, 2.2, 1.05))
            }
            if (bassTrimDB.isFinite() && abs(bassTrimDB) >= 0.08) {
                bands.add(RoomBand(max(95.0, rolloff * 1.25), max(-6.0, min(3.0, bassTrimDB)), 0.95))
            }
            if (clarityDB.isFinite() && abs(clarityDB) >= 0.08) {
                bands.add(RoomBand(2_400.0, max(-3.0, min(4.0, clarityDB)), 1.1))
            }
            return RoomPlan(bands)
        }

    fun toJson(): String {
        val obj = JSONObject()
        obj.put("enabled", enabled)
        obj.put("placement", placement.wireValue)
        obj.put("tone", tone.wireValue)
        obj.put("strength", strength)
        obj.put("reduceBass", reduceBass)
        obj.put("enhanceDialogue", enhanceDialogue)
        obj.put("bassTrimDB", bassTrimDB)
        obj.put("clarityDB", clarityDB)
        measurement?.let { obj.put("measurement", it.toJsonObject()) }
        return obj.toString()
    }

    companion object {
        fun fromJson(raw: String?): RoomSettings? {
            if (raw.isNullOrBlank()) return null
            return try {
                val obj = JSONObject(raw)
                val measurement = obj.optJSONObject("measurement")?.let { RoomMeasurement.fromJsonObject(it) }
                val strength = obj.optDouble("strength", 0.85).takeIf { it.isFinite() } ?: 0.85
                val bassTrim = obj.optDouble("bassTrimDB", 0.0).takeIf { it.isFinite() } ?: 0.0
                val clarity = obj.optDouble("clarityDB", 0.0).takeIf { it.isFinite() } ?: 0.0
                RoomSettings(
                    enabled = obj.optBoolean("enabled", false),
                    placement = RoomPlacement.fromWire(obj.optString("placement", null)),
                    tone = RoomTone.fromWire(obj.optString("tone", null)),
                    strength = strength.coerceIn(0.0, 1.0),
                    reduceBass = obj.optBoolean("reduceBass", false),
                    enhanceDialogue = obj.optBoolean("enhanceDialogue", false),
                    bassTrimDB = bassTrim.coerceIn(-6.0, 3.0),
                    clarityDB = clarity.coerceIn(-3.0, 4.0),
                    measurement = measurement,
                )
            } catch (_: Exception) {
                null
            }
        }
    }
}
