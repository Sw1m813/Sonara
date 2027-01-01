// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Optimized Android AGSL port of packages/prism_ui/shaders/glass.glsl (GLASS_PREBLURRED path).

package com.sw1m813.sonara.tv.ui

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.max

data class GlassBackdropState(
    val bitmap: Bitmap,
    val shader: BitmapShader,
    val rootWidth: Float,
    val rootHeight: Float,
)

val LocalGlassBackdrop = compositionLocalOf<GlassBackdropState?> { null }

/**
 * Generates a 480×270 pre-blurred backdrop once per artwork/tone change on a background
 * thread. Both the AGSL refraction shader (API 33+) and the cropped fallback (API 24–32)
 * sample this single bitmap with zero per-frame blur cost.
 */
suspend fun buildPreblurredBackdrop(
    artwork: Bitmap?,
    deepColor: Color,
    veilColor: Color,
    coverAlpha: Float,
): Bitmap = withContext(Dispatchers.Default) {
    val w = 480
    val h = 270
    val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(out)
    canvas.drawColor(deepColor.toArgb())

    if (artwork != null && artwork.width > 0 && artwork.height > 0) {
        val srcRatio = artwork.width.toFloat() / artwork.height.toFloat()
        val dstRatio = w.toFloat() / h.toFloat()
        val srcRect = if (srcRatio > dstRatio) {
            val cropW = (artwork.height * dstRatio).toInt()
            val left = (artwork.width - cropW) / 2
            Rect(left, 0, left + cropW, artwork.height)
        } else {
            val cropH = (artwork.width / dstRatio).toInt()
            val top = (artwork.height - cropH) / 2
            Rect(0, top, artwork.width, top + cropH)
        }
        val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
            alpha = (coverAlpha * 255f).toInt().coerceIn(0, 255)
        }
        canvas.drawBitmap(artwork, srcRect, Rect(0, 0, w, h), paint)
        fastBoxBlur(out, radius = 14, passes = 2)
    }

    canvas.drawColor(veilColor.toArgb())
    out
}

/** Fast separable box blur operating on ARGB_8888 pixels. */
private fun fastBoxBlur(bitmap: Bitmap, radius: Int, passes: Int) {
    val w = bitmap.width
    val h = bitmap.height
    if (w <= 0 || h <= 0 || radius <= 0) return
    val src = IntArray(w * h)
    val tmp = IntArray(w * h)
    bitmap.getPixels(src, 0, w, 0, 0, w, h)
    val window = radius * 2 + 1

    repeat(passes) {
        // Horizontal pass
        for (y in 0 until h) {
            val row = y * w
            var rSum = 0
            var gSum = 0
            var bSum = 0
            for (k in -radius..radius) {
                val px = src[row + k.coerceIn(0, w - 1)]
                rSum += (px ushr 16) and 0xFF
                gSum += (px ushr 8) and 0xFF
                bSum += px and 0xFF
            }
            for (x in 0 until w) {
                tmp[row + x] = (0xFF shl 24) or
                    ((rSum / window) shl 16) or
                    ((gSum / window) shl 8) or
                    (bSum / window)
                val outPx = src[row + (x - radius).coerceIn(0, w - 1)]
                val inPx = src[row + (x + radius + 1).coerceIn(0, w - 1)]
                rSum += ((inPx ushr 16) and 0xFF) - ((outPx ushr 16) and 0xFF)
                gSum += ((inPx ushr 8) and 0xFF) - ((outPx ushr 8) and 0xFF)
                bSum += (inPx and 0xFF) - (outPx and 0xFF)
            }
        }
        // Vertical pass
        for (x in 0 until w) {
            var rSum = 0
            var gSum = 0
            var bSum = 0
            for (k in -radius..radius) {
                val px = tmp[k.coerceIn(0, h - 1) * w + x]
                rSum += (px ushr 16) and 0xFF
                gSum += (px ushr 8) and 0xFF
                bSum += px and 0xFF
            }
            for (y in 0 until h) {
                src[y * w + x] = (0xFF shl 24) or
                    ((rSum / window) shl 16) or
                    ((gSum / window) shl 8) or
                    (bSum / window)
                val outPx = tmp[(y - radius).coerceIn(0, h - 1) * w + x]
                val inPx = tmp[(y + radius + 1).coerceIn(0, h - 1) * w + x]
                rSum += ((inPx ushr 16) and 0xFF) - ((outPx ushr 16) and 0xFF)
                gSum += ((inPx ushr 8) and 0xFF) - ((outPx ushr 8) and 0xFF)
                bSum += (inPx and 0xFF) - (outPx and 0xFF)
            }
        }
    }
    bitmap.setPixels(src, 0, w, 0, 0, w, h)
}

/**
 * Direct AGSL port of Sonara desktop's `packages/prism_ui/shaders/glass.glsl`
 * (pre-blurred fast path) tuned with `NowPlayingGlass` optics:
 * circular bevel refraction, RGB chromatic dispersion, luminance-preserving
 * saturation, end shading, curved top/bottom rim lighting with kRimTail, and
 * hairline outer edge darkening.
 */
@RequiresApi(Build.VERSION_CODES.TIRAMISU)
object LiquidGlassAgsl {
    private const val TAG = "SonaraLiquidGlass"

    // AGSL uses float2/float3/float4/half4 and pixel-space shader.eval().
    private const val SOURCE = """
        uniform shader uBackdrop;
        uniform float2 uSize;
        uniform float2 uOffset;
        uniform float2 uRootSize;
        uniform float2 uTexSize;
        uniform float uDensity;
        uniform float uCornerRadius;
        uniform float4 uTint;
        uniform float uRefraction;
        uniform float uBevel;
        uniform float uDispersion;
        uniform float uSaturation;
        uniform float uBrightness;
        uniform float uRimLight;
        uniform float uRimWidth;
        uniform float uRimTail;
        uniform float uRimAdded;
        uniform float uEdgeDark;

        float4 sampleTex(float2 rootPx) {
            float2 safeRoot = max(uRootSize, float2(1.0));
            float2 uv = rootPx / safeRoot;
            float2 texPx = clamp(uv * uTexSize, float2(0.5), uTexSize - float2(0.5));
            return float4(uBackdrop.eval(texPx));
        }

        float roundedBoxDistance(float2 p, float2 halfSize, float radius) {
            float2 q = abs(p) - halfSize + radius;
            return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
        }

        float2 roundedBoxNormal(float2 p, float2 halfSize, float radius) {
            float2 q = abs(p) - halfSize + radius;
            float2 n = (q.x > 0.0 && q.y > 0.0)
                ? normalize(q)
                : (q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0));
            return n * float2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
        }

        half4 main(float2 fragCoord) {
            float3 lumaW = float3(0.2126, 0.7152, 0.0722);
            float kLine = 0.67 * uDensity;
            float kLineCap = 0.298;
            float kEndShade = 3.0 * uDensity;
            float kPartReach = 10.0 * uDensity;
            float kPartHold = 7.0 * uDensity;
            float kRimTailDp = 4.5 * uDensity;

            float2 halfSize = uSize * 0.5;
            float halfMinor = min(halfSize.x, halfSize.y);
            float radius = min(uCornerRadius, halfMinor);
            float2 centered = fragCoord - halfSize;

            float inset = max(-roundedBoxDistance(centered, halfSize, radius), 0.0);
            float2 normal = roundedBoxNormal(centered, halfSize, radius);
            float bevel = max(min(uBevel, halfMinor * 0.5), 1.0);
            float rise = 1.0 - clamp(inset / bevel, 0.0, 1.0);

            bool isInner = inset > max(bevel, kPartReach) + 1.0;
            float2 shift = float2(0.0);
            if (!isInner) {
                float depth = min(uRefraction, halfMinor) * (1.0 - sqrt(max(1.0 - rise * rise, 0.0)));
                shift = -normal * depth;
            }

            float2 samplePos = uOffset + fragCoord + shift;
            float4 base = sampleTex(samplePos);

            if (!isInner && uDispersion > 0.0 && inset < kPartReach) {
                float2 part = normal.yx * 0.5 * uDispersion
                    * (0.6 + 0.4 * abs(normal.y) * max(1.0 - inset / kPartHold, 0.0))
                    * (1.0 - smoothstep(kPartHold, kPartReach, inset));
                float4 red = sampleTex(samplePos + part);
                float4 blue = sampleTex(samplePos - part);
                base.rgb = float3(red.r, base.g, blue.b);
            }

            float3 color = base.rgb;
            float luma = dot(color, lumaW);
            color = mix(float3(luma), color, uSaturation) * uBrightness;

            if (!isInner) {
                color *= 1.0 - 0.14 * abs(normal.x) * exp(-inset / max(kEndShade, 1.0));
            }

            float cover = uTint.a;
            float3 glass = color * (1.0 - cover) + uTint.rgb * cover;

            if (!isInner) {
                float within = max(inset - kLine, 0.0);
                float rise2 = normal.y * normal.y;
                float rise4 = rise2 * rise2;
                float rise16 = rise4 * rise4 * rise4 * rise4;
                float facing = mix(rise2, 0.5 * rise2 * abs(normal.y) * (1.0 + rise16), 0.35);
                float band = clamp(1.0 - within / max(uRimWidth, 1.0), 0.0, 1.0);
                float tail = clamp(1.0 - within / max(kRimTailDp, 1.0), 0.0, 1.0);
                float shine = min(uRimLight * facing * mix(band, tail, uRimTail), 1.0);
                glass += (float3(1.0) - (1.0 - uRimAdded) * glass) * shine;

                float lineMask = clamp((kLine - inset) + 0.5, 0.0, 1.0);
                if (uEdgeDark > 0.0 && lineMask > 0.0) {
                    float4 under = sampleTex(uOffset + fragCoord);
                    float3 dark = max(under.rgb - kLineCap, 0.22 * under.rgb);
                    glass = mix(glass, mix(under.rgb, dark, uEdgeDark), lineMask);
                }
            }

            return half4(half3(clamp(glass, float3(0.0), float3(1.0))), half(1.0));
        }
    """

    private var compiledOnce = false
    private var available = false

    fun createShader(): RuntimeShader? {
        if (compiledOnce && !available) return null
        return try {
            val shader = RuntimeShader(SOURCE)
            compiledOnce = true
            available = true
            shader
        } catch (t: Throwable) {
            if (!compiledOnce) {
                Log.w(TAG, "AGSL RuntimeShader unavailable, falling back to cropped backdrop", t)
            }
            compiledOnce = true
            available = false
            null
        }
    }

    fun updateUniforms(
        shader: RuntimeShader,
        backdrop: GlassBackdropState,
        paneWidth: Float,
        paneHeight: Float,
        offsetX: Float,
        offsetY: Float,
        density: Float,
        cornerRadiusPx: Float,
        isPanel: Boolean,
    ) {
        shader.setInputShader("uBackdrop", backdrop.shader)
        shader.setFloatUniform("uSize", max(1f, paneWidth), max(1f, paneHeight))
        shader.setFloatUniform("uOffset", offsetX, offsetY)
        shader.setFloatUniform("uRootSize", max(1f, backdrop.rootWidth), max(1f, backdrop.rootHeight))
        shader.setFloatUniform("uTexSize", backdrop.bitmap.width.toFloat(), backdrop.bitmap.height.toFloat())
        shader.setFloatUniform("uDensity", density)
        shader.setFloatUniform("uCornerRadius", cornerRadiusPx)
        if (isPanel) {
            shader.setFloatUniform("uTint", 0.06f, 0.08f, 0.12f, 0.22f)
            shader.setFloatUniform("uRefraction", 20f * density)
            shader.setFloatUniform("uBevel", 16f * density)
            shader.setFloatUniform("uDispersion", 1.1f * density)
            shader.setFloatUniform("uSaturation", 1.20f)
            shader.setFloatUniform("uBrightness", 1.04f)
            shader.setFloatUniform("uRimLight", 0.56f)
            shader.setFloatUniform("uRimWidth", 1.4f * density)
            shader.setFloatUniform("uRimTail", 0.24f)
            shader.setFloatUniform("uRimAdded", 0.36f)
            shader.setFloatUniform("uEdgeDark", 0.28f)
        } else {
            shader.setFloatUniform("uTint", 0.05f, 0.07f, 0.11f, 0.15f)
            shader.setFloatUniform("uRefraction", 26f * density)
            shader.setFloatUniform("uBevel", 16f * density)
            shader.setFloatUniform("uDispersion", 1.4f * density)
            shader.setFloatUniform("uSaturation", 1.25f)
            shader.setFloatUniform("uBrightness", 1.06f)
            shader.setFloatUniform("uRimLight", 0.65f)
            shader.setFloatUniform("uRimWidth", 1.5f * density)
            shader.setFloatUniform("uRimTail", 0.31f)
            shader.setFloatUniform("uRimAdded", 0.28f)
            shader.setFloatUniform("uEdgeDark", 0.24f)
        }
    }
}
