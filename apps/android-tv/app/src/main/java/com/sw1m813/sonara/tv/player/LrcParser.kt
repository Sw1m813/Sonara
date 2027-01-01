// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.player

data class LyricLine(
    val timeSec: Double?,
    val text: String,
)

/**
 * Parses standard LRC lyrics (supporting `[mm:ss]`, `[mm:ss.xx]`, `[mm:ss.xxx]`,
 * and multiple timestamps per line). Falls back to plain untimed lines when no
 * timestamps are present.
 */
object LrcParser {
    private val TIMESTAMP_REGEX = Regex("""\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?]""")
    private val META_TAG_REGEX = Regex("""^\[[a-zA-Z]{1,10}:.*]$""")

    fun parse(raw: String?): List<LyricLine> {
        if (raw.isNullOrBlank()) return emptyList()
        val timed = ArrayList<LyricLine>()
        val plain = ArrayList<LyricLine>()

        for (rawLine in raw.lineSequence()) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            val matches = TIMESTAMP_REGEX.findAll(line).toList()
            if (matches.isNotEmpty()) {
                val text = TIMESTAMP_REGEX.replace(line, "").trim()
                if (text.isEmpty()) continue
                for (m in matches) {
                    val minutes = m.groupValues[1].toIntOrNull() ?: continue
                    val seconds = m.groupValues[2].toIntOrNull() ?: continue
                    if (seconds >= 60) continue
                    val fracRaw = m.groupValues[3]
                    val frac = when (fracRaw.length) {
                        0 -> 0.0
                        1 -> (fracRaw.toIntOrNull() ?: 0) / 10.0
                        2 -> (fracRaw.toIntOrNull() ?: 0) / 100.0
                        else -> (fracRaw.toIntOrNull() ?: 0) / 1000.0
                    }
                    timed.add(LyricLine(minutes * 60.0 + seconds + frac, text))
                }
            } else if (!META_TAG_REGEX.matches(line)) {
                plain.add(LyricLine(null, line))
            }
        }

        return if (timed.isNotEmpty()) {
            timed.sortedBy { it.timeSec ?: 0.0 }
        } else {
            plain
        }
    }

    /** Returns the active lyric index for [positionSec], or -1 if before the first cue / untimed. */
    fun activeIndex(lines: List<LyricLine>, positionSec: Double): Int {
        if (lines.isEmpty()) return -1
        if (lines.first().timeSec == null) return 0
        var active = -1
        for (i in lines.indices) {
            val t = lines[i].timeSec ?: continue
            if (t <= positionSec + 0.05) {
                active = i
            } else {
                break
            }
        }
        return active
    }
}
