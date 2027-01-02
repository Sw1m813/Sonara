// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.player.KaraokeMath
import com.sw1m813.sonara.tv.player.LrcParser
import com.sw1m813.sonara.tv.player.LyricWord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LrcParserKaraokeTest {

    @Test
    fun parsesTvLyricsJsonWithWordsAndTranslation() {
        val json = """
            {
              "lines": [
                {
                  "start": 1000,
                  "end": 4000,
                  "text": "海风轻拂",
                  "translation": "Sea breeze blows",
                  "words": [
                    {"text": "海风", "start": 1000, "end": 2500},
                    {"text": "轻拂", "start": 2500, "end": 4000}
                  ]
                }
              ]
            }
        """.trimIndent()
        val lines = LrcParser.parse(json)
        assertEquals(1, lines.size)
        val line = lines[0]
        assertEquals(1000, line.startMs)
        assertEquals(4000, line.endMs)
        assertEquals("海风轻拂", line.text)
        assertEquals("Sea breeze blows", line.translation)
        assertEquals(2, line.words.size)
        assertEquals("海风", line.words[0].text)
        assertEquals(2500, line.words[0].endMs)
    }

    @Test
    fun parsesYrcAndQrcWordTimings() {
        val yrc = "[1000,3000](1000,500,0)你(1500,1000,0)好(2500,1500,0)啊"
        val yrcLines = LrcParser.parse(yrc)
        assertEquals(1, yrcLines.size)
        assertEquals("你好啊", yrcLines[0].text)
        assertEquals(3, yrcLines[0].words.size)
        assertEquals(1500, yrcLines[0].words[1].startMs)
        assertEquals(2500, yrcLines[0].words[1].endMs)

        val qrc = "[2000,2000]星(2000,800)辰(2800,1200)"
        val qrcLines = LrcParser.parse(qrc)
        assertEquals(1, qrcLines.size)
        assertEquals("星辰", qrcLines[0].text)
        assertEquals(2, qrcLines[0].words.size)
        assertEquals(2800, qrcLines[0].words[1].startMs)
        assertEquals(4000, qrcLines[0].words[1].endMs)
    }

    @Test
    fun parsesEnhancedLrcAndMergesDuplicateTimestampBilingual() {
        val lrc = """
            [00:01.00]<00:01.00>Hello <00:01.80>World
            [00:01.00]你好世界
            [00:05.00]Next line
        """.trimIndent()
        val lines = LrcParser.parse(lrc)
        assertEquals(2, lines.size)
        assertEquals("Hello World", lines[0].text)
        assertEquals("你好世界", lines[0].translation)
        assertEquals(2, lines[0].words.size)
        assertEquals(5000, lines[0].endMs)
    }

    @Test
    fun simulatedWordTimingsAndExpansion() {
        val simulated = KaraokeMath.buildSimulatedWordTimings("星光 Hello", 0, 4000)
        assertTrue(simulated.size >= 4)
        assertEquals(0, simulated.first().startMs)
        assertTrue(simulated.last().endMs <= 4000)

        val expanded = KaraokeMath.expandWordTimingsForDisplay(
            listOf(LyricWord(0, 900, "大海呀")),
            900,
        )
        assertEquals(3, expanded.size)
        assertEquals("大", expanded[0].text)
        assertEquals(0, expanded[0].startMs)
        assertEquals(300, expanded[0].endMs)
        assertEquals(900, expanded[2].endMs)
    }

    @Test
    fun appleMusicLiftAndHeldNotePulseCurves() {
        assertEquals(0f, KaraokeMath.computeAppleMusicLift(0f, 0, 500, 0, true, 6f), 0.001f)
        val midLift = KaraokeMath.computeAppleMusicLift(0.5f, 250, 500, 0, true, 6f)
        assertTrue(midLift < -4f && midLift > -6f) // ease-out cubic reaches 87.5% at t=0.5
        assertEquals(-6f, KaraokeMath.computeAppleMusicLift(1f, 500, 500, 0, true, 6f), 0.001f)

        // Short syllable (< 750ms) does not pulse.
        assertEquals(0f, KaraokeMath.computeHeldNotePulse(0.5f, 500), 0.001f)
        // Held syllable (>= 750ms) peaks near center.
        val peak = KaraokeMath.computeHeldNotePulse(0.5f, 1200)
        assertTrue(peak > 0.9f)
    }
}
