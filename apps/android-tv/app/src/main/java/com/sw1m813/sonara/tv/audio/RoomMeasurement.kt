// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's RoomMeasurement.swift.

package com.sw1m813.sonara.tv.audio

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.round

/**
 * Relative sound pressure on Sonara's 64-point logarithmic grid. The capture
 * side subtracts the mean level over 250–1500 Hz. No microphone audio is saved.
 */
data class RoomMeasurement private constructor(
    val curveDB: List<Double>,
    val snrDB: Double,
    val rolloffHz: Double,
    val bands: List<RoomBand>,
) {
    sealed class Failure(message: String) : Exception(message) {
        data object InvalidResponse : Failure("测量数据不完整，请重新测量。")
        data object WeakSignal : Failure("信噪比不足，请保持房间安静后重试。")
    }

    fun toJsonObject(): JSONObject {
        val obj = JSONObject()
        val array = JSONArray()
        for (v in curveDB) array.put(v)
        obj.put("curveDB", array)
        obj.put("snrDB", snrDB)
        return obj
    }

    companion object {
        val FREQUENCIES: List<Double> = List(64) { i -> 20.0 * 1_000.0.pow(i.toDouble() / 63.0) }

        fun create(curveDB: List<Double>, snrDB: Double): RoomMeasurement {
            val grid = FREQUENCIES
            if (curveDB.size != grid.size ||
                curveDB.any { !it.isFinite() || abs(it) > 160.0 } ||
                !snrDB.isFinite() ||
                snrDB > 120.0
            ) {
                throw Failure.InvalidResponse
            }
            if (snrDB < 25.0) {
                throw Failure.WeakSignal
            }
            val rolloffIndex = grid.indices.lastOrNull { grid[it] <= 250.0 && curveDB[it] <= -12.0 }
            val rolloffHz = if (rolloffIndex != null) {
                max(30.0, min(220.0, round(grid[rolloffIndex] * 10.0) / 10.0))
            } else {
                35.0
            }
            val bands = fit(curveDB, rolloffHz)
            return RoomMeasurement(
                curveDB = curveDB.toList(),
                snrDB = snrDB,
                rolloffHz = rolloffHz,
                bands = bands,
            )
        }

        fun fromJsonObject(obj: JSONObject): RoomMeasurement? {
            return try {
                val arr = obj.optJSONArray("curveDB") ?: return null
                val curve = List(arr.length()) { arr.getDouble(it) }
                val snr = obj.getDouble("snrDB")
                create(curve, snr)
            } catch (_: Exception) {
                null
            }
        }

        /**
         * Conservative 80–8000 Hz fitting range with a -0.7 dB/octave downward target.
         */
        private fun fit(curve: List<Double>, rolloff: Double): List<RoomBand> {
            val grid = FREQUENCIES
            val range = grid.indices.filter { grid[it] in 80.0..8_000.0 }
            val target = grid.map { max(-3.5, min(2.5, -0.7 * log2(it / 1_000.0))) }
            val desired = DoubleArray(grid.size) { i -> target[i] - curve[i] }
            val residual = desired.copyOf()
            val result = ArrayList<RoomBand>()

            repeat(9) {
                var best = 0.75
                var center: Int? = null
                for (i in range) {
                    val error = residual[i]
                    val applied = desired[i] - error
                    if (error > 0.0 && (grid[i] < rolloff || desired[i] > 6.0 || applied > 2.4)) continue
                    if (error < 0.0 && applied < -8.4) continue
                    val score = abs(error) * if (error < 0.0) 1.15 else 0.75
                    if (score > best) {
                        best = score
                        center = i
                    }
                }
                val c = center ?: return@repeat
                val error = residual[c]
                val cut = error < 0.0
                var left = c
                var right = c
                fun inBand(i: Int): Boolean =
                    if (cut) residual[i] < 0.45 * error else residual[i] > 0.45 * error

                while (left > 0 && inBand(left - 1)) left--
                while (right + 1 < grid.size && inBand(right + 1)) right++
                val width = max(0.25, min(2.2, log2(grid[right] / grid[left])))
                val maxQ = if (cut) 6.0 else 2.0
                val q = max(0.7, min(maxQ, 1.414 / width))
                val hz = round(grid[c] * 10.0) / 10.0
                val alreadyApplied = desired[c] - error
                val gain = if (cut) {
                    max(-4.0, max(error, -9.0 - alreadyApplied))
                } else {
                    min(3.0, min(error, 3.0 - alreadyApplied))
                }
                if (abs(gain) < 0.6) return@repeat

                var lowestCost = 0.0
                for (i in range) lowestCost += residual[i] * residual[i]
                var winner: RoomBand? = null
                for (qScale in doubleArrayOf(1.0, 0.7, 1.35)) {
                    val candidateQ = max(0.7, min(maxQ, q * qScale))
                    for (scale in doubleArrayOf(1.0, 0.75, 0.9)) {
                        val candidate = RoomBand(
                            hz = hz,
                            gainDB = round(gain * scale * 100.0) / 100.0,
                            q = round(candidateQ * 100.0) / 100.0,
                        )
                        var cost = 0.0
                        var valid = true
                        for (i in range) {
                            val after = residual[i] - candidate.responseDB(grid[i])
                            val total = desired[i] - after
                            if (total < -9.05 || total > 3.05) {
                                valid = false
                                break
                            }
                            cost += after * after
                        }
                        if (valid && cost < lowestCost) {
                            lowestCost = cost
                            winner = candidate
                        }
                    }
                }
                val band = winner ?: return@repeat
                result.add(band)
                for (i in grid.indices) {
                    residual[i] -= band.responseDB(grid[i])
                }
            }
            return result.sortedBy { it.hz }
        }
    }
}
