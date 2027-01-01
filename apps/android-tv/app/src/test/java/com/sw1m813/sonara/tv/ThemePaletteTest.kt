// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.ui.coverDeepToneFromArgb
import com.sw1m813.sonara.tv.ui.rgbToHsl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemePaletteTest {
    @Test
    fun coverDeepToneMatchesDesktopLuminousBounds() {
        // Chromatic blue image -> deep tone with HSL lightness ~0.30
        val bluePixels = IntArray(64) { 0xFF2874C8.toInt() }
        val deepBlue = coverDeepToneFromArgb(bluePixels)
        val blueHsl = rgbToHsl(
            (deepBlue.red * 255f).toInt(),
            (deepBlue.green * 255f).toInt(),
            (deepBlue.blue * 255f).toInt(),
        )
        assertTrue("Expected luminous chromatic lightness >= 0.25, got ${blueHsl[2]}", blueHsl[2] >= 0.25f)
        assertTrue("Expected blue hue preserved, got ${blueHsl[0]}", blueHsl[0] in 190f..235f)

        // Neutral gray image -> neutral deep tone with HSL lightness ~0.20, sat ~0
        val grayPixels = IntArray(64) { 0xFF808080.toInt() }
        val deepGray = coverDeepToneFromArgb(grayPixels)
        val grayHsl = rgbToHsl(
            (deepGray.red * 255f).toInt(),
            (deepGray.green * 255f).toInt(),
            (deepGray.blue * 255f).toInt(),
        )
        assertEquals(0.20f, grayHsl[2], 0.04f)
        assertTrue(grayHsl[1] < 0.05f)
    }
}
