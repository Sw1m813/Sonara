// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.darkColorScheme
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Provides whether the optional Liquid Glass visual style is enabled (Flat by default). */
val LocalLiquidGlass = compositionLocalOf { false }

object SonaraColors {
    val Background = Color(0xFF1C222D)

    // Airier translucent Flat design tokens (default)
    val CapsuleFlatFill = Color(0x47121722) // ~28% translucent dark slate
    val CapsuleFlatBorder = Color(0x28FFFFFF) // crisp 16% white hairline
    val PanelFlatFill = Color(0x66121722) // ~40% translucent panel
    val PanelFlatBorder = Color(0x24FFFFFF)
    val ActivePillFlat = Color(0x3DFFFFFF) // translucent bright pill
    val ActivePillContent = Color(0xFFF8FAFC)

    // Translucent selected & border-led D-pad focus tokens
    val SelectedPillFlat = Color(0x2EFFFFFF) // ~18% white
    val SelectedPillGlass = Color(0x36FFFFFF) // ~21% white
    val SelectedPillBorder = Color(0x28FFFFFF) // ~16% white
    val FocusedSegmentFill = Color(0x12FFFFFF) // ~7% subtle tint
    val FocusedSegmentBorder = Color(0xBDFFFFFF) // ~74% white luminous focus border
    val FocusedRowFill = Color(0x17FFFFFF) // ~9% subtle tint for rows/action buttons
    val SelectedRowFill = Color(0x14FFFFFF) // ~8% subtle tint for selected unfocused rows

    // Liquid Glass tokens (AGSL RuntimeShader on API 33+, translucent fallback on API 24–32)
    val CapsuleGlassFill = Color(0x24000000) // light 14% tint for fallback
    val PanelGlassFill = Color(0x380E131D)
    val GlassOuterBevelStops = arrayOf(
        0.00f to Color(0x52FFFFFF),
        0.23f to Color(0x14000000),
        0.50f to Color(0x00000000),
        0.77f to Color(0x16000000),
        1.00f to Color(0x40FFFFFF),
    )
    val GlassInnerRimStops = arrayOf(
        0.05f to Color(0xD9FFFFFF),
        0.29f to Color(0x14FFFFFF),
        0.71f to Color(0x0CFFFFFF),
        0.95f to Color(0xBFFFFFFF),
    )

    // Progress bar / seek fill matching desktop GlassSeekFill
    val ProgressSeekFill = Color(0x33FFFFFF) // white 20%
    val ProgressBuffered = Color(0x14FFFFFF) // white 8%
    val ClockShadeBrush = Brush.horizontalGradient(
        0.00f to Color(0x16060811),
        0.15f to Color(0x00060811),
        0.85f to Color(0x00060811),
        1.00f to Color(0x16060811),
    )

    // Immersive backdrop veils matching desktop _ImmersiveBackdrop (~50–58% dark ground)
    val BackdropVeilFlat = Color(0x940D1016) // ~58%
    val BackdropVeilGlass = Color(0x800D1016) // ~50%

    // Shared tokens
    val FocusedBg = Color(0xFFFFFFFF)
    val FocusedContent = Color(0xFF101319)
    val Divider = Color(0x22FFFFFF)
    val TextPrimary = Color(0xFFF8FAFC)
    val TextSecondary = Color(0xFFB4C0D2)
    val TextMuted = Color(0xFF8A96AA)
    val Accent = Color(0xFF38BDF8)
    val Destructive = Color(0xFFFF6B6B)
    val DestructiveBg = Color(0x33FF6B6B)
}

/**
 * Exact Kotlin port of desktop `CoverPalette.fromPixels` (`packages/sonara_flutter/lib/cover_palette.dart`).
 * Uses 4096 4-bit buckets weighted by `count * (0.01 + chroma^2)`, refines within ±18° hue,
 * and outputs a luminous deep tone (HSL lightness 0.30 chromatic / 0.20 neutral).
 */
fun extractDeepCoverTone(bitmap: Bitmap?): Color {
    if (bitmap == null || bitmap.width <= 0 || bitmap.height <= 0) return SonaraColors.Background
    return try {
        val sample = Bitmap.createScaledBitmap(bitmap, 32, 32, true)
        val pixels = IntArray(32 * 32)
        sample.getPixels(pixels, 0, 32, 0, 0, 32, 32)
        if (sample !== bitmap) sample.recycle()
        coverDeepToneFromArgb(pixels)
    } catch (_: Exception) {
        SonaraColors.Background
    }
}

internal fun coverDeepToneFromArgb(pixels: IntArray): Color {
    val count = IntArray(4096)
    val sumR = IntArray(4096)
    val sumG = IntArray(4096)
    val sumB = IntArray(4096)
    var total = 0
    var ar = 0
    var ag = 0
    var ab = 0

    for (px in pixels) {
        val a = (px ushr 24) and 0xFF
        if (a < 128) continue
        val r = (px ushr 16) and 0xFF
        val g = (px ushr 8) and 0xFF
        val b = px and 0xFF
        val k = ((r ushr 4) shl 8) or ((g ushr 4) shl 4) or (b ushr 4)
        count[k]++
        sumR[k] += r
        sumG[k] += g
        sumB[k] += b
        total++
        ar += r
        ag += g
        ab += b
    }
    if (total == 0) return SonaraColors.Background

    val avgR = ar / total
    val avgG = ag / total
    val avgB = ab / total

    var best = -1
    var bestScore = 0.0
    var chromaticPixels = 0
    for (k in 0 until 4096) {
        val n = count[k]
        if (n == 0) continue
        val r = sumR[k] / n.toDouble() / 255.0
        val g = sumG[k] / n.toDouble() / 255.0
        val b = sumB[k] / n.toDouble() / 255.0
        val mx = max(r, max(g, b))
        val mn = min(r, min(g, b))
        val chroma = mx - mn
        val l = (mx + mn) / 2.0
        if (chroma > 0.16) chromaticPixels += n
        var w = 0.01 + chroma * chroma
        if (l < 0.12 || l > 0.92) w *= 0.15
        val score = n * w
        if (score > bestScore) {
            bestScore = score
            best = k
        }
    }

    val domR: Int
    val domG: Int
    val domB: Int
    if (best < 0 || chromaticPixels < total * 0.04) {
        domR = avgR
        domG = avgG
        domB = avgB
    } else {
        val seedHue = rgbToHsl(sumR[best] / count[best], sumG[best] / count[best], sumB[best] / count[best])[0]
        var rn = 0
        var rr = 0
        var rg = 0
        var rb = 0
        for (k in 0 until 4096) {
            val c = count[k]
            if (c == 0) continue
            val hsl = rgbToHsl(sumR[k] / c, sumG[k] / c, sumB[k] / c)
            if (hsl[1] < 0.2f || hsl[2] < 0.12f || hsl[2] > 0.92f) continue
            val dh = abs(hsl[0] - seedHue)
            if (min(dh, 360f - dh) > 18f) continue
            rn += c
            rr += sumR[k]
            rg += sumG[k]
            rb += sumB[k]
        }
        if (rn == 0) {
            domR = sumR[best] / count[best]
            domG = sumG[best] / count[best]
            domB = sumB[best] / count[best]
        } else {
            domR = rr / rn
            domG = rg / rn
            domB = rb / rn
        }
    }

    val domHsl = rgbToHsl(domR, domG, domB)
    val chromatic = domHsl[1] > 0.12f
    val outSat = if (chromatic) min(domHsl[1], 0.72f) else 0f
    val outLight = if (chromatic) 0.30f else 0.20f
    return hslToColor(domHsl[0], outSat, outLight)
}

internal fun rgbToHsl(rInt: Int, gInt: Int, bInt: Int): FloatArray {
    val r = rInt / 255f
    val g = gInt / 255f
    val b = bInt / 255f
    val mx = max(r, max(g, b))
    val mn = min(r, min(g, b))
    val d = mx - mn
    val l = (mx + mn) / 2f
    val s: Float
    val h: Float
    if (d == 0f) {
        h = 0f
        s = 0f
    } else {
        s = if (l > 0.5f) d / (2f - mx - mn) else d / (mx + mn)
        h = when (mx) {
            r -> ((g - b) / d + if (g < b) 6f else 0f) * 60f
            g -> ((b - r) / d + 2f) * 60f
            else -> ((r - g) / d + 4f) * 60f
        }
    }
    return floatArrayOf(h, s, l)
}

internal fun hslToColor(h: Float, s: Float, l: Float): Color {
    val c = (1f - abs(2f * l - 1f)) * s
    val hPrime = ((h % 360f) + 360f) % 360f / 60f
    val x = c * (1f - abs(hPrime % 2f - 1f))
    val (r1, g1, b1) = when {
        hPrime < 1f -> Triple(c, x, 0f)
        hPrime < 2f -> Triple(x, c, 0f)
        hPrime < 3f -> Triple(0f, c, x)
        hPrime < 4f -> Triple(0f, x, c)
        hPrime < 5f -> Triple(x, 0f, c)
        else -> Triple(c, 0f, x)
    }
    val m = l - c / 2f
    return Color(
        red = (r1 + m).coerceIn(0f, 1f),
        green = (g1 + m).coerceIn(0f, 1f),
        blue = (b1 + m).coerceIn(0f, 1f),
        alpha = 1f,
    )
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun SonaraTVTheme(
    liquidGlass: Boolean = false,
    content: @Composable () -> Unit,
) {
    val scheme = darkColorScheme(
        primary = SonaraColors.TextPrimary,
        onPrimary = SonaraColors.FocusedContent,
        secondary = SonaraColors.Accent,
        onSecondary = SonaraColors.FocusedContent,
        background = SonaraColors.Background,
        onBackground = SonaraColors.TextPrimary,
        surface = Color(0xFF1A202B),
        onSurface = SonaraColors.TextPrimary,
        error = SonaraColors.Destructive,
        onError = SonaraColors.FocusedContent,
    )
    CompositionLocalProvider(LocalLiquidGlass provides liquidGlass) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}

fun formatTimestamp(seconds: Double): String {
    val n = seconds.coerceAtLeast(0.0).toInt()
    val h = n / 3600
    val m = (n / 60) % 60
    val s = n % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
}
