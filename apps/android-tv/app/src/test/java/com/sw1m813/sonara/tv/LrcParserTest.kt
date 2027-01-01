// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.player.LrcParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LrcParserTest {
    @Test
    fun parsesTimedAndMultiTimestampLinesSorted() {
        val raw = """
            [ti:Test Song]
            [ar:Artist]
            [00:12.50][01:02.00]Chorus line
            [00:05.20]First verse
            [00:08]Second verse
        """.trimIndent()

        val lines = LrcParser.parse(raw)
        assertEquals(4, lines.size)
        assertEquals("First verse", lines[0].text)
        assertEquals(5.20, lines[0].timeSec!!, 1e-3)
        assertEquals("Second verse", lines[1].text)
        assertEquals(8.0, lines[1].timeSec!!, 1e-3)
        assertEquals("Chorus line", lines[2].text)
        assertEquals(12.5, lines[2].timeSec!!, 1e-3)
        assertEquals("Chorus line", lines[3].text)
        assertEquals(62.0, lines[3].timeSec!!, 1e-3)

        assertEquals(-1, LrcParser.activeIndex(lines, 1.0))
        assertEquals(0, LrcParser.activeIndex(lines, 5.5))
        assertEquals(1, LrcParser.activeIndex(lines, 10.0))
        assertEquals(2, LrcParser.activeIndex(lines, 30.0))
        assertEquals(3, LrcParser.activeIndex(lines, 90.0))
    }

    @Test
    fun fallsBackToPlainTextAndHandlesBlank() {
        val plain = LrcParser.parse("Line one\n\nLine two")
        assertEquals(2, plain.size)
        assertNull(plain[0].timeSec)
        assertEquals(0, LrcParser.activeIndex(plain, 10.0))
        assertTrue(LrcParser.parse("   ").isEmpty())
    }
}
