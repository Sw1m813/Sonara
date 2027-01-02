// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.player

import org.json.JSONObject
import kotlin.math.abs

data class LyricLine(
    val startMs: Int?,
    val endMs: Int,
    val text: String,
    val translation: String = "",
    val words: List<LyricWord> = emptyList(),
) {
    /** Backward-compatible timestamp in seconds (null for untimed lines). */
    val timeSec: Double? get() = startMs?.let { it / 1000.0 }
}

/**
 * Parses Sonara rich JSON `tvLyrics`, YRC, QRC, Enhanced LRC (`<mm:ss.xx>word`),
 * and standard LRC (merging duplicate-timestamp bilingual translations).
 */
object LrcParser {
    private val TIMESTAMP_REGEX = Regex("""\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?]""")
    private val ENHANCED_WORD_REGEX = Regex("""<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>([^<]+)""")
    private val META_TAG_REGEX = Regex("""^\[[a-zA-Z]{1,10}:.*]$""")
    private val LINE_HEAD_REGEX = Regex("""^\[(\d+),(\d+)](.*)$""")
    private val YRC_STAMP_REGEX = Regex("""\((\d+),(\d+),-?\d+\)""")
    private val QRC_STAMP_REGEX = Regex("""\((\d+),(\d+)\)""")

    fun parse(raw: String?, translationRaw: String? = null): List<LyricLine> {
        if (raw.isNullOrBlank()) return emptyList()
        val trimmed = raw.trim()

        // 1. JSON envelope (`{"lines":[...]}` or `{"lrc":"...","translation":"..."}`)
        if (trimmed.startsWith("{")) {
            parseJson(trimmed)?.let { if (it.isNotEmpty()) return finalizeEndTimes(it) }
        }

        // 2. YRC / QRC `[start,dur]...`
        if (trimmed.lineSequence().any { LINE_HEAD_REGEX.matches(it.trim()) }) {
            val isYrc = trimmed.lineSequence().any { YRC_STAMP_REGEX.containsMatchIn(it) }
            val parsed = if (isYrc) parseYrc(trimmed) else parseQrc(trimmed)
            if (parsed.isNotEmpty()) {
                val merged = mergeTranslation(parsed, translationRaw)
                return finalizeEndTimes(merged)
            }
        }

        // 3. Enhanced LRC / standard LRC (with duplicate-timestamp bilingual merging)
        val parsed = parseLrc(trimmed)
        val merged = mergeTranslation(parsed, translationRaw)
        return finalizeEndTimes(merged)
    }

    private fun parseJson(src: String): List<LyricLine>? {
        val obj = runCatching { JSONObject(src) }.getOrNull() ?: return null
        val linesArr = obj.optJSONArray("lines")
        if (linesArr != null) {
            val out = ArrayList<LyricLine>(linesArr.length())
            for (i in 0 until linesArr.length()) {
                val item = linesArr.optJSONObject(i) ?: continue
                val text = item.optString("text", "").trim()
                if (text.isEmpty()) continue
                val start = if (item.has("start") && !item.isNull("start")) item.optInt("start", -1) else -1
                val startMs = if (start >= 0 && start < (1 shl 29)) start else null
                val endMs = item.optInt("end", 0).coerceAtLeast(0)
                val tr = item.optString("translation", "").ifEmpty { item.optString("trans", "") }.trim()
                val wordsArr = item.optJSONArray("words")
                val words = ArrayList<LyricWord>()
                if (wordsArr != null) {
                    for (j in 0 until wordsArr.length()) {
                        val w = wordsArr.optJSONObject(j) ?: continue
                        val wt = w.optString("text", "")
                        if (wt.isEmpty()) continue
                        val ws = w.optInt("start", -1)
                        val we = w.optInt("end", -1)
                        if (ws >= 0) words.add(LyricWord(ws, if (we > ws) we else ws, wt))
                    }
                }
                out.add(LyricLine(startMs, endMs, text, tr, words))
            }
            return out.sortedWith(compareBy({ it.startMs == null }, { it.startMs ?: 0 }))
        }
        val lrc = obj.optString("lrc", "")
        if (lrc.isNotBlank()) {
            val tr = obj.optString("translation", "").takeIf { it.isNotBlank() }
            return parse(lrc, tr)
        }
        return null
    }

    fun parseYrc(src: String): List<LyricLine> {
        val out = ArrayList<LyricLine>()
        for (rawLine in src.lineSequence()) {
            val h = LINE_HEAD_REGEX.matchEntire(rawLine.trim()) ?: continue
            val start = h.groupValues[1].toIntOrNull() ?: continue
            val dur = h.groupValues[2].toIntOrNull() ?: continue
            val body = h.groupValues[3]
            val stamps = YRC_STAMP_REGEX.findAll(body).toList()
            val words = ArrayList<LyricWord>(stamps.size)
            for (i in stamps.indices) {
                val endIdx = if (i + 1 < stamps.size) stamps[i + 1].range.first else body.length
                val text = body.substring(stamps[i].range.last + 1, endIdx)
                val ws = stamps[i].groupValues[1].toIntOrNull() ?: continue
                val wd = stamps[i].groupValues[2].toIntOrNull() ?: continue
                if (text.isEmpty()) continue
                words.add(LyricWord(ws, ws + wd, text))
            }
            val text = if (stamps.isEmpty()) body.trim() else words.joinToString("") { it.text }.trim()
            if (text.isEmpty()) continue
            out.add(LyricLine(start, start + dur, text, "", words))
        }
        return out.sortedBy { it.startMs ?: 0 }
    }

    fun parseQrc(src: String): List<LyricLine> {
        val out = ArrayList<LyricLine>()
        for (rawLine in src.lineSequence()) {
            val h = LINE_HEAD_REGEX.matchEntire(rawLine.trim()) ?: continue
            val start = h.groupValues[1].toIntOrNull() ?: continue
            val dur = h.groupValues[2].toIntOrNull() ?: continue
            val body = h.groupValues[3]
            val words = ArrayList<LyricWord>()
            var pos = 0
            for (m in QRC_STAMP_REGEX.findAll(body)) {
                val text = body.substring(pos, m.range.first)
                pos = m.range.last + 1
                val ws = m.groupValues[1].toIntOrNull() ?: continue
                val wd = m.groupValues[2].toIntOrNull() ?: continue
                if (text.isEmpty()) continue
                words.add(LyricWord(ws, ws + wd, text))
            }
            val tail = if (pos < body.length) body.substring(pos) else ""
            val text = if (words.isEmpty()) body.trim() else (words.joinToString("") { it.text } + tail).trim()
            if (text.isEmpty()) continue
            out.add(LyricLine(start, start + dur, text, "", words))
        }
        return out.sortedBy { it.startMs ?: 0 }
    }

    private fun parseLrc(src: String): List<LyricLine> {
        val timed = ArrayList<LyricLine>()
        val plain = ArrayList<LyricLine>()

        for (rawLine in src.lineSequence()) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            val matches = TIMESTAMP_REGEX.findAll(line).toList()
            if (matches.isNotEmpty()) {
                val body = TIMESTAMP_REGEX.replace(line, "").trim()
                if (body.isEmpty()) continue
                val wordMatches = ENHANCED_WORD_REGEX.findAll(body).toList()
                val words = if (wordMatches.isNotEmpty()) {
                    wordMatches.mapNotNull { wm ->
                        val ws = timestampToMs(wm.groupValues[1], wm.groupValues[2], wm.groupValues[3]) ?: return@mapNotNull null
                        val wt = wm.groupValues[4]
                        if (wt.isEmpty()) null else LyricWord(ws, ws, wt)
                    }
                } else {
                    emptyList()
                }
                val cleanText = if (words.isNotEmpty()) {
                    words.joinToString("") { it.text }.trim()
                } else {
                    body
                }
                if (cleanText.isEmpty()) continue
                for (m in matches) {
                    val ms = timestampToMs(m.groupValues[1], m.groupValues[2], m.groupValues[3]) ?: continue
                    timed.add(LyricLine(ms, 0, cleanText, "", words))
                }
            } else if (!META_TAG_REGEX.matches(line)) {
                plain.add(LyricLine(null, 0, line))
            }
        }

        if (timed.isEmpty()) return plain
        val sorted = timed.sortedBy { it.startMs ?: 0 }
        // Merge duplicate-timestamp rows (e.g. bilingual original + translation lines).
        val merged = ArrayList<LyricLine>(sorted.size)
        for (line in sorted) {
            val prev = merged.lastOrNull()
            if (prev != null && prev.startMs != null && line.startMs != null &&
                abs(prev.startMs - line.startMs) <= 20 && prev.translation.isEmpty() && prev.text != line.text
            ) {
                merged[merged.lastIndex] = prev.copy(translation = line.text)
            } else {
                merged.add(line)
            }
        }
        return merged
    }

    private fun mergeTranslation(lines: List<LyricLine>, translationRaw: String?): List<LyricLine> {
        if (translationRaw.isNullOrBlank() || lines.isEmpty()) return lines
        val trLines = parseLrc(translationRaw).filter { it.startMs != null }
        if (trLines.isEmpty()) return lines
        return lines.map { line ->
            val st = line.startMs
            if (st == null || line.translation.isNotEmpty()) line
            else {
                val match = trLines.minByOrNull { abs((it.startMs ?: 0) - st) }
                if (match != null && abs((match.startMs ?: 0) - st) <= 500) {
                    line.copy(translation = match.text)
                } else {
                    line
                }
            }
        }
    }

    private fun finalizeEndTimes(lines: List<LyricLine>): List<LyricLine> {
        if (lines.isEmpty()) return lines
        return lines.mapIndexed { i, line ->
            val st = line.startMs ?: return@mapIndexed line
            val wordEnd = line.words.maxOfOrNull { it.endMs } ?: 0
            val nextStart = lines.getOrNull(i + 1)?.startMs ?: (st + 5000)
            val allPointWords = line.words.isNotEmpty() && line.words.all { it.endMs <= it.startMs }
            val end = when {
                line.endMs > st -> line.endMs
                allPointWords && nextStart > st -> nextStart
                wordEnd > st -> maxOf(wordEnd, if (nextStart > st) nextStart else wordEnd)
                nextStart > st -> nextStart
                else -> st + 5000
            }
            val finalizedWords = if (allPointWords) {
                line.words.mapIndexed { j, w ->
                    val we = line.words.getOrNull(j + 1)?.startMs?.takeIf { it > w.startMs }
                        ?: end.takeIf { it > w.startMs }
                        ?: (w.startMs + 300)
                    w.copy(endMs = we)
                }
            } else {
                line.words
            }
            line.copy(endMs = end, words = finalizedWords)
        }
    }

    private fun timestampToMs(minRaw: String, secRaw: String, fracRaw: String): Int? {
        val minutes = minRaw.toIntOrNull() ?: return null
        val seconds = secRaw.toIntOrNull() ?: return null
        if (seconds >= 60) return null
        val fracMs = when (fracRaw.length) {
            0 -> 0
            1 -> (fracRaw.toIntOrNull() ?: 0) * 100
            2 -> (fracRaw.toIntOrNull() ?: 0) * 10
            else -> fracRaw.take(3).toIntOrNull() ?: 0
        }
        return minutes * 60_000 + seconds * 1_000 + fracMs
    }

    /** Millisecond-accurate active index with 50ms lead tolerance. */
    fun activeIndexMs(lines: List<LyricLine>, positionMs: Int): Int {
        if (lines.isEmpty()) return -1
        if (lines.first().startMs == null) return 0
        var active = -1
        for (i in lines.indices) {
            val t = lines[i].startMs ?: continue
            if (t <= positionMs + 50) active = i else break
        }
        return active
    }

    fun activeIndex(lines: List<LyricLine>, positionSec: Double): Int =
        activeIndexMs(lines, (positionSec * 1000.0).toInt())
}
