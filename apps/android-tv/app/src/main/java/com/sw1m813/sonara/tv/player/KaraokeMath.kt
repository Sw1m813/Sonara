// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.player

import kotlin.math.PI
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Single timed word/syllable span in absolute milliseconds.
 * Kotlin port of `packages/ypm_extensions_core/lib/lyrics/karaoke_progress.dart`.
 */
data class LyricWord(
    val startMs: Int,
    val endMs: Int,
    val text: String,
)

object KaraokeMath {
    fun computeWordFillFraction(currentMs: Int, startMs: Int, endMs: Int): Float {
        if (currentMs <= startMs) return 0f
        val effectiveEnd = if (endMs > startMs) endMs else startMs + 300
        if (currentMs >= effectiveEnd) return 1f
        return ((currentMs - startMs).toFloat() / (effectiveEnd - startMs).toFloat()).coerceIn(0f, 1f)
    }

    fun isWideScript(cp: Int): Boolean =
        (cp in 0x3000..0x9FFF) ||
            (cp in 0xAC00..0xD7AF) ||
            (cp in 0xF900..0xFAFF) ||
            (cp in 0xFF00..0xFFEF) ||
            (cp in 0x20000..0x2FA1F)

    private fun isAsciiWordChar(cp: Int): Boolean =
        (cp in '0'.code..'9'.code) ||
            (cp in 'A'.code..'Z'.code) ||
            (cp in 'a'.code..'z'.code) ||
            cp == '\''.code

    private fun isWhitespace(cp: Int): Boolean =
        cp == ' '.code || cp == '\t'.code || cp == 0x3000 || cp == '\n'.code || cp == '\r'.code

    private fun codePointsOf(text: String): IntArray {
        val count = text.codePointCount(0, text.length)
        val out = IntArray(count)
        var offset = 0
        for (i in 0 until count) {
            val cp = text.codePointAt(offset)
            out[i] = cp
            offset += Character.charCount(cp)
        }
        return out
    }

    private fun stringFromCodePoints(cps: IntArray, from: Int, to: Int): String {
        val sb = StringBuilder(to - from)
        for (i in from until to) sb.appendCodePoint(cps[i])
        return sb.toString()
    }

    /**
     * Tokenizes a line-timed lyric into weighted character/word units and
     * distributes `[lineStartMs, lineEndMs]` across them for smooth pseudo-karaoke rendering.
     */
    fun buildSimulatedWordTimings(
        text: String,
        lineStartMs: Int,
        lineEndMs: Int,
    ): List<LyricWord> {
        if (text.isEmpty() || lineStartMs < 0) return emptyList()
        data class RawUnit(val text: String, val weight: Double)
        val rawUnits = ArrayList<RawUnit>()
        val cps = codePointsOf(text)
        var i = 0
        while (i < cps.size) {
            val cp = cps[i]
            when {
                isAsciiWordChar(cp) -> {
                    val start = i
                    while (i < cps.size && isAsciiWordChar(cps[i])) i++
                    val word = stringFromCodePoints(cps, start, i)
                    rawUnits.add(RawUnit(word, word.length * 0.55))
                }
                isWhitespace(cp) -> {
                    val start = i
                    while (i < cps.size && isWhitespace(cps[i])) i++
                    rawUnits.add(RawUnit(stringFromCodePoints(cps, start, i), 0.25))
                }
                isWideScript(cp) -> {
                    rawUnits.add(RawUnit(stringFromCodePoints(cps, i, i + 1), 1.0))
                    i++
                }
                else -> {
                    rawUnits.add(RawUnit(stringFromCodePoints(cps, i, i + 1), 0.35))
                    i++
                }
            }
        }
        if (rawUnits.isEmpty() || rawUnits.size > 240) return emptyList()
        val totalWeight = rawUnits.sumOf { it.weight }
        if (totalWeight <= 0.0) return emptyList()

        val effectiveEnd = if (lineEndMs > lineStartMs) lineEndMs else lineStartMs + 4000
        val rawSpan = (effectiveEnd - lineStartMs).toDouble()
        val usableSpan = (rawSpan * 0.96).coerceIn(1.0, 60_000.0)

        val out = ArrayList<LyricWord>(rawUnits.size)
        var accWeight = 0.0
        for (u in rawUnits) {
            val s = lineStartMs + (usableSpan * (accWeight / totalWeight)).roundToInt()
            accWeight += u.weight
            val eRaw = lineStartMs + (usableSpan * (accWeight / totalWeight)).roundToInt()
            val e = when {
                eRaw > s -> eRaw
                s + 1 <= effectiveEnd -> s + 1
                else -> effectiveEnd
            }
            out.add(LyricWord(s, e, u.text))
        }
        return out
    }

    /**
     * Fills missing word `endMs` values and subdivides long multi-character CJK
     * word tokens (length >= 3) evenly into per-character spans for smoother sweep.
     */
    fun expandWordTimingsForDisplay(words: List<LyricWord>, lineEndMs: Int): List<LyricWord> {
        if (words.isEmpty()) return emptyList()
        val out = ArrayList<LyricWord>(words.size)
        for (i in words.indices) {
            val w = words[i]
            if (w.text.isEmpty()) continue
            var endMs = w.endMs
            if (endMs <= w.startMs) {
                endMs = when {
                    i + 1 < words.size && words[i + 1].startMs > w.startMs -> words[i + 1].startMs
                    lineEndMs > w.startMs -> lineEndMs
                    else -> w.startMs + 300
                }
            }
            val cps = codePointsOf(w.text)
            val hasWide = cps.any { isWideScript(it) }
            if (hasWide && cps.size >= 3 && endMs > w.startMs) {
                val span = endMs - w.startMs
                for (j in cps.indices) {
                    val s = w.startMs + (span * j) / cps.size
                    val e = w.startMs + (span * (j + 1)) / cps.size
                    out.add(
                        LyricWord(
                            startMs = s,
                            endMs = if (e > s) e else s + 1,
                            text = stringFromCodePoints(cps, j, j + 1),
                        ),
                    )
                }
            } else {
                out.add(LyricWord(w.startMs, endMs, w.text))
            }
        }
        return out
    }

    /**
     * Wave-float vertical lift offset in pixels (negative = upward).
     * Mirrors desktop `computeAppleMusicLift` using ease-out cubic rise.
     */
    fun computeAppleMusicLift(
        frac: Float,
        nowMs: Int,
        endMs: Int,
        startMs: Int? = null,
        enabled: Boolean = true,
        maxLiftPx: Float = 5.5f,
        minRiseMs: Int = 240,
    ): Float {
        if (!enabled || frac <= 0f) return 0f
        if (startMs != null) {
            val wordDur = max(1, endMs - startMs)
            val riseMs = max(minRiseMs, wordDur)
            val elapsed = (nowMs - startMs).coerceIn(0, riseMs)
            val t = (elapsed.toFloat() / riseMs.toFloat()).coerceIn(0f, 1f)
            val inv = 1f - t
            val eased = 1f - inv * inv * inv
            return -maxLiftPx * eased
        }
        if (frac >= 1f) return -maxLiftPx
        val inv = 1f - frac
        return -maxLiftPx * (1f - inv * inv * inv)
    }

    /**
     * Held-note subtle scale pulse (`0f..1f`) for syllables lasting >= 750ms.
     */
    fun computeHeldNotePulse(frac: Float, durationMs: Int): Float {
        if (durationMs < 750 || frac <= 0f || frac >= 1f) return 0f
        val weight = (durationMs.toFloat() / 650f).coerceIn(0.25f, 1.0f)
        return (sin(PI * frac).toFloat() * weight).coerceIn(0f, 1f)
    }
}
