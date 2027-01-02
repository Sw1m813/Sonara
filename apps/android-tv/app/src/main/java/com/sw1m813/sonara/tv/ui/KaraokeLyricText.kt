// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import android.graphics.BlurMaskFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.text.TextPaint
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.ColorUtils
import com.sw1m813.sonara.tv.player.KaraokeMath
import com.sw1m813.sonara.tv.player.LyricWord
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.sin

private data class PositionedWord(
    val word: LyricWord,
    val x: Float,
    val baselineY: Float,
    val lineTop: Float,
    val lineBottom: Float,
    val width: Float,
    val height: Float,
)

private data class KaraokeLayout(
    val words: List<PositionedWord>,
    val totalHeightPx: Float,
    val lineHeightPx: Float,
    val baselineOffsetPx: Float,
)

/**
 * Android TV port of desktop Sonara's `KaraokeLyricText` / `_RenderSweep`:
 * - Feathered horizontal per-word sweep (`feather = min(w * 0.42, h * 0.32)`)
 * - Apple Music-style ease-out cubic vertical lift (`maxLift = lineHeight * 0.065`)
 * - Held-note (>= 750ms) subtle scale pulse (`1 + 0.036 * pulse`)
 * - Dual-pass Gaussian soft diffuse glow halo (`outerSigma = clamp(r * 0.45, 2, 16)` @ `0.78`,
 *   `innerSigma = clamp(r * 0.18, 1.2, 6.5)` @ `0.68`, completed factor `0.45`,
 *   active factor `0.55 + 0.45 * pulse`).
 */
@Composable
fun KaraokeLyricText(
    words: List<LyricWord>,
    positionMs: Int,
    modifier: Modifier = Modifier,
    fontSize: TextUnit = 30.sp,
    lineHeight: TextUnit = 38.sp,
    activeColor: Color = Color.White,
    inactiveColor: Color = Color.White.copy(alpha = 0.42f),
    glowEnabled: Boolean = true,
    glowRadiusDp: Dp = 16.dp,
    glowIntensity: Float = 0.70f,
    wordFloatEnabled: Boolean = true,
) {
    val density = LocalDensity.current
    val fontSizePx = with(density) { fontSize.toPx() }
    val lineHeightPx = with(density) { lineHeight.toPx() }
    val glowRadiusPx = with(density) { glowRadiusDp.toPx() }.coerceIn(4f, 48f)
    val verticalPadPx = with(density) { 10.dp.toPx() }

    val basePaint = remember(fontSizePx) {
        TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
            textSize = fontSizePx
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            isFakeBoldText = true
            letterSpacing = 0.01f
        }
    }
    val glowPaint = remember(fontSizePx) {
        TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
            textSize = fontSizePx
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            isFakeBoldText = true
            letterSpacing = 0.01f
        }
    }
    val fontMetrics = remember(basePaint) { basePaint.fontMetrics }
    val activeArgb = activeColor.toArgb()
    val inactiveArgb = inactiveColor.toArgb()
    val outerSigma = (glowRadiusPx * 0.45f).coerceIn(2f, 20f)
    val innerSigma = (glowRadiusPx * 0.18f).coerceIn(1.2f, 8.5f)
    val outerBlur = remember(outerSigma) { BlurMaskFilter(outerSigma, BlurMaskFilter.Blur.NORMAL) }
    val innerBlur = remember(innerSigma) { BlurMaskFilter(innerSigma, BlurMaskFilter.Blur.NORMAL) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .graphicsLayer { clip = false },
    ) {
        val maxWidthPx = with(density) { maxWidth.toPx() }.coerceAtLeast(100f)
        val layout = remember(words, maxWidthPx, fontSizePx, lineHeightPx) {
            layoutWords(words, basePaint, maxWidthPx, lineHeightPx, fontMetrics)
        }
        val heightDp = with(density) {
            ceil(layout.totalHeightPx + verticalPadPx * 2f).toDp()
        }

        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(heightDp)
                .graphicsLayer { clip = false }
                .padding(vertical = 0.dp),
        ) {
            drawIntoCanvas { composeCanvas ->
                val canvas = composeCanvas.nativeCanvas
                val maxLiftPx = layout.lineHeightPx * 0.065f
                val outerPad = outerSigma * 2.2f
                val whiteArgb = android.graphics.Color.WHITE

                for (pw in layout.words) {
                    val w = pw.word
                    val frac = KaraokeMath.computeWordFillFraction(positionMs, w.startMs, w.endMs)
                    val liftY = KaraokeMath.computeAppleMusicLift(
                        frac = frac,
                        nowMs = positionMs,
                        endMs = w.endMs,
                        startMs = w.startMs,
                        enabled = wordFloatEnabled,
                        maxLiftPx = maxLiftPx,
                    )
                    val baseY = pw.baselineY + verticalPadPx

                    if (frac <= 0f) {
                        basePaint.shader = null
                        basePaint.color = inactiveArgb
                        canvas.drawText(w.text, pw.x, baseY, basePaint)
                        continue
                    }

                    if (frac >= 1f) {
                        if (glowEnabled) {
                            drawDualBloom(
                                canvas = canvas,
                                text = w.text,
                                x = pw.x,
                                y = baseY + liftY,
                                paint = glowPaint,
                                baseColorArgb = activeArgb,
                                intensity = glowIntensity,
                                factor = 0.45f,
                                outerBlur = outerBlur,
                                innerBlur = innerBlur,
                            )
                        }
                        basePaint.shader = null
                        basePaint.color = activeArgb
                        canvas.drawText(w.text, pw.x, baseY + liftY, basePaint)
                        continue
                    }

                    val wordDur = (w.endMs - w.startMs).coerceAtLeast(1)
                    val pulse = sin(PI * frac).toFloat()
                    val heldPulse = KaraokeMath.computeHeldNotePulse(frac, wordDur)
                    val scale = 1f + 0.036f * heldPulse
                    val feather = min(pw.width * 0.42f, pw.height * 0.32f).coerceAtLeast(2f)
                    val delta = (pw.width + 2f * feather) * frac - feather
                    val sweepStart = pw.x + delta
                    val sweepEnd = sweepStart + feather
                    val brightActive = ColorUtils.blendARGB(activeArgb, whiteArgb, 0.16f * pulse)

                    canvas.save()
                    if (scale > 1.0005f) {
                        val cx = pw.x + pw.width * 0.5f
                        val cy = (pw.lineTop + pw.lineBottom) * 0.5f + verticalPadPx + liftY
                        canvas.scale(scale, scale, cx, cy)
                    }

                    if (glowEnabled) {
                        val factor = 0.55f + 0.45f * pulse
                        val glowSweepStart = (sweepStart - feather * 0.25f).coerceAtLeast(pw.x - outerPad)
                        val glowSweepEnd = (sweepEnd + feather * 0.55f).coerceAtLeast(glowSweepStart + 2f)
                        drawDualBloom(
                            canvas = canvas,
                            text = w.text,
                            x = pw.x,
                            y = baseY + liftY,
                            paint = glowPaint,
                            baseColorArgb = brightActive,
                            intensity = glowIntensity,
                            factor = factor,
                            outerBlur = outerBlur,
                            innerBlur = innerBlur,
                            fadeStartX = glowSweepStart,
                            fadeEndX = glowSweepEnd,
                        )
                    }

                    basePaint.shader = LinearGradient(
                        sweepStart,
                        0f,
                        sweepEnd,
                        0f,
                        intArrayOf(brightActive, inactiveArgb),
                        null,
                        Shader.TileMode.CLAMP,
                    )
                    basePaint.color = android.graphics.Color.WHITE
                    canvas.drawText(w.text, pw.x, baseY + liftY, basePaint)
                    basePaint.shader = null
                    canvas.restore()
                }
            }
        }
    }
}

private fun drawDualBloom(
    canvas: android.graphics.Canvas,
    text: String,
    x: Float,
    y: Float,
    paint: TextPaint,
    baseColorArgb: Int,
    intensity: Float,
    factor: Float,
    outerBlur: BlurMaskFilter,
    innerBlur: BlurMaskFilter,
    fadeStartX: Float? = null,
    fadeEndX: Float? = null,
) {
    val outerAlpha = (0.78f * intensity * factor).coerceIn(0f, 1f)
    if (outerAlpha > 0.01f) {
        val outerColor = ColorUtils.setAlphaComponent(baseColorArgb, (outerAlpha * 255f).toInt())
        paint.maskFilter = outerBlur
        paint.shader = if (fadeStartX != null && fadeEndX != null) {
            LinearGradient(
                fadeStartX,
                0f,
                fadeEndX,
                0f,
                intArrayOf(outerColor, android.graphics.Color.TRANSPARENT),
                null,
                Shader.TileMode.CLAMP,
            )
        } else {
            null
        }
        paint.color = outerColor
        canvas.drawText(text, x, y, paint)
    }
    val innerAlpha = (0.68f * intensity * factor).coerceIn(0f, 1f)
    if (innerAlpha > 0.01f) {
        val innerColor = ColorUtils.setAlphaComponent(baseColorArgb, (innerAlpha * 255f).toInt())
        paint.maskFilter = innerBlur
        paint.shader = if (fadeStartX != null && fadeEndX != null) {
            LinearGradient(
                fadeStartX,
                0f,
                fadeEndX,
                0f,
                intArrayOf(innerColor, android.graphics.Color.TRANSPARENT),
                null,
                Shader.TileMode.CLAMP,
            )
        } else {
            null
        }
        paint.color = innerColor
        canvas.drawText(text, x, y, paint)
    }
    paint.shader = null
    paint.maskFilter = null
}

private fun layoutWords(
    words: List<LyricWord>,
    paint: TextPaint,
    maxWidthPx: Float,
    lineHeightPx: Float,
    fm: Paint.FontMetrics,
): KaraokeLayout {
    if (words.isEmpty()) {
        return KaraokeLayout(emptyList(), lineHeightPx, lineHeightPx, -fm.ascent)
    }
    val textHeight = (fm.descent - fm.ascent).coerceAtLeast(1f)
    val leading = (lineHeightPx - textHeight) * 0.5f
    val baselineOffset = leading - fm.ascent

    val result = ArrayList<PositionedWord>(words.size)
    var x = 0f
    var lineIndex = 0

    // Group English words with trailing space only loosely via simple token wrap.
    for (w in words) {
        val ww = paint.measureText(w.text)
        val isSpace = w.text.isBlank()
        if (!isSpace && x > 0f && x + ww > maxWidthPx) {
            lineIndex++
            x = 0f
        }
        val lineTop = lineIndex * lineHeightPx
        val lineBottom = lineTop + lineHeightPx
        val baseline = lineTop + baselineOffset
        result.add(
            PositionedWord(
                word = w,
                x = x,
                baselineY = baseline,
                lineTop = lineTop,
                lineBottom = lineBottom,
                width = ww.coerceAtLeast(1f),
                height = textHeight,
            ),
        )
        x += ww
    }
    return KaraokeLayout(
        words = result,
        totalHeightPx = (lineIndex + 1) * lineHeightPx,
        lineHeightPx = lineHeightPx,
        baselineOffsetPx = baselineOffset,
    )
}
