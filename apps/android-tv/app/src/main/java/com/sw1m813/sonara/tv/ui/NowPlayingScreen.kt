// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import android.os.Build
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.runtime.withFrameNanos
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Forward30
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.Replay30
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.audio.ListeningRoom
import com.sw1m813.sonara.tv.audio.ListeningRoomState
import com.sw1m813.sonara.tv.player.KaraokeMath
import com.sw1m813.sonara.tv.player.LrcParser
import com.sw1m813.sonara.tv.player.LyricLine
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVPlayerUiState
import com.sw1m813.sonara.tv.player.TVTab
import kotlin.math.abs

/**
 * Desktop-faithful Now Playing stage:
 * - Right-anchored 6° tilted album cover bleeding slightly off the right edge,
 *   scaling subtly down to 0.94 when paused (matching desktop `_Art`).
 * - Left content area switches between `_BigInfo` (no lyrics) and compact
 *   `_TrackInfo` + synced `_LyricRow` list (when lyrics exist).
 * - Bottom dock keeps 3 connected-capsule regions:
 *   Progress Bar (with desktop `_SeekFillPainter` + `_clockShade`) | Transport | Utilities.
 */
@Composable
fun NowPlayingScreen(
    player: TVPlayer,
    state: TVPlayerUiState,
    room: ListeningRoom,
    roomState: ListeningRoomState,
) {
    val playFocus = remember { FocusRequester() }
    RequestInitialFocus(playFocus, Unit)

    val coverScale by animateFloatAsState(
        targetValue = if (state.playing) 1f else 0.94f,
        animationSpec = spring(dampingRatio = 0.72f, stiffness = 220f),
        label = "coverScale",
    )
    val sourceCaption = when (val c = state.current) {
        null -> "来自 Sonara"
        else -> "来自 ${c.sourceLabel}" + if (c.direct != null) " · 电视直连" else ""
    }
    val displaySubtitle = if (state.current == null) "内置试听曲" else state.subtitle

    Box(
        modifier = Modifier
            .fillMaxSize()
            .clipToBounds(),
    ) {
        // Right tilted, right-bleeding cover (desktop _Art: 6° clockwise, bleed = art * 40/580, clear of bottom dock)
        val artSize = 342.dp
        val bleed = artSize * (40f / 580f) // ~24dp off the right edge
        val artRadius = 26.dp
        val artShape = RoundedCornerShape(artRadius)

        Box(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .padding(bottom = 84.dp)
                .graphicsLayer {
                    translationX = bleed.toPx()
                    scaleX = coverScale
                    scaleY = coverScale
                    rotationZ = 6f
                    shadowElevation = 36f
                    ambientShadowColor = Color(0x99000000)
                    spotShadowColor = Color(0x99000000)
                    shape = artShape
                    clip = true
                }
                .size(artSize)
                .background(Color(0x28FFFFFF))
                .border(1.dp, Color(0x22FFFFFF), artShape),
            contentAlignment = Alignment.Center,
        ) {
            val bmp = state.artwork
            if (bmp != null) {
                val img = remember(bmp) { bmp.asImageBitmap() }
                Image(
                    bitmap = img,
                    contentDescription = state.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Icon(
                    imageVector = Icons.Rounded.MusicNote,
                    contentDescription = null,
                    tint = SonaraColors.TextSecondary,
                    modifier = Modifier.size(116.dp),
                )
            }
        }

        // Left content column (clear of top tab bar, bottom dock, and tilted cover)
        Column(
            modifier = Modifier
                .align(Alignment.TopStart)
                .fillMaxWidth(0.54f)
                .fillMaxHeight()
                .padding(start = 44.dp, top = 28.dp, bottom = 94.dp),
        ) {
            if (state.lyrics.isEmpty()) {
                // Desktop _BigInfo layout when no lyrics are present
                Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.Center,
                ) {
                    Text(
                        text = sourceCaption,
                        color = Color.White.copy(alpha = 0.60f),
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = state.title,
                        color = Color.White,
                        fontSize = 54.sp,
                        fontWeight = FontWeight.Black,
                        lineHeight = 58.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(12.dp))
                    Text(
                        text = displaySubtitle,
                        color = Color.White.copy(alpha = 0.75f),
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (roomState.active) {
                        Spacer(Modifier.height(16.dp))
                        Text(
                            text = "房间声学 · ${roomState.summary}",
                            color = SonaraColors.Accent.copy(alpha = 0.85f),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                    }
                }
            } else {
                // Desktop _TrackInfo + _LyricRow synced lyrics view
                Text(
                    text = sourceCaption,
                    color = Color.White.copy(alpha = 0.60f),
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    text = state.title,
                    color = Color.White,
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Black,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(5.dp))
                Text(
                    text = displaySubtitle,
                    color = Color.White.copy(alpha = 0.65f),
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(18.dp))
                Box(
                    modifier = Modifier
                        .width(48.dp)
                        .height(3.dp)
                        .clip(RoundedCornerShape(2.dp))
                        .background(Color.White.copy(alpha = 0.35f)),
                )
                Spacer(Modifier.height(12.dp))
                LyricsStage(
                    lyrics = state.lyrics,
                    positionSec = state.position,
                    playing = state.playing,
                    buffering = state.buffering,
                    simulateKaraoke = state.simulateKaraokeLrc,
                    glowEnabled = state.karaokeGlow,
                    wordFloatEnabled = state.karaokeWordFloat,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                )
            }
        }

        // Bottom full-width connected-capsule dock
        BottomControlDock(
            player = player,
            state = state,
            room = room,
            roomState = roomState,
            playFocus = playFocus,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 44.dp, vertical = 22.dp),
        )
    }
}

@Composable
private fun LyricsStage(
    lyrics: List<LyricLine>,
    positionSec: Double,
    playing: Boolean,
    buffering: Boolean,
    simulateKaraoke: Boolean,
    glowEnabled: Boolean,
    wordFloatEnabled: Boolean,
    modifier: Modifier = Modifier,
) {
    // High-refresh interpolated playhead matching desktop's frame-accurate karaoke sweep.
    var smoothPosMs by remember { mutableStateOf((positionSec * 1000.0).toInt()) }
    LaunchedEffect(playing, buffering, positionSec) {
        val anchorMs = (positionSec * 1000.0).toInt()
        smoothPosMs = anchorMs
        if (!playing || buffering) return@LaunchedEffect
        val startNanos = withFrameNanos { it }
        while (true) {
            val nowNanos = withFrameNanos { it }
            val elapsedMs = ((nowNanos - startNanos) / 1_000_000L).toInt().coerceIn(0, 1200)
            smoothPosMs = anchorMs + elapsedMs
        }
    }

    val activeIdx = remember(lyrics, smoothPosMs / 40) {
        LrcParser.activeIndexMs(lyrics, smoothPosMs)
    }
    val listState = rememberLazyListState()
    LaunchedEffect(activeIdx) {
        if (activeIdx >= 0) {
            listState.animateScrollToItem((activeIdx - 2).coerceAtLeast(0))
        }
    }

    val desktopEase = remember { CubicBezierEasing(0.22f, 1.0f, 0.36f, 1.0f) }

    LazyColumn(
        state = listState,
        modifier = modifier.graphicsLayer { clip = false },
        contentPadding = PaddingValues(vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        itemsIndexed(lyrics) { i, line ->
            val distance = if (activeIdx < 0) i else abs(i - activeIdx)
            val isActive = i == activeIdx || (activeIdx < 0 && i == 0)
            // Exact desktop opacity falloff: 1.0 / 0.50 / 0.30 / 0.18
            val alpha by animateFloatAsState(
                targetValue = when (distance) {
                    0 -> 1.00f
                    1 -> 0.50f
                    2 -> 0.30f
                    else -> 0.18f
                },
                animationSpec = tween(durationMillis = 260),
                label = "lyricAlpha",
            )
            val rowScale by animateFloatAsState(
                targetValue = if (isActive) 1.0f else 0.88f,
                animationSpec = tween(durationMillis = 520, easing = desktopEase),
                label = "lyricScale",
            )
            val blurRadius = distance.coerceAtMost(3).dp
            val rowMod = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isActive && blurRadius > 0.dp) {
                Modifier
                    .alpha(alpha)
                    .blur(blurRadius)
                    .graphicsLayer {
                        scaleX = rowScale
                        scaleY = rowScale
                        transformOrigin = TransformOrigin(0f, 0.5f)
                        clip = false
                    }
            } else {
                Modifier
                    .alpha(alpha)
                    .graphicsLayer {
                        scaleX = rowScale
                        scaleY = rowScale
                        transformOrigin = TransformOrigin(0f, 0.5f)
                        clip = false
                    }
            }

            val displayWords = remember(line, simulateKaraoke) {
                when {
                    line.words.isNotEmpty() -> KaraokeMath.expandWordTimingsForDisplay(line.words, line.endMs)
                    simulateKaraoke && line.startMs != null -> KaraokeMath.buildSimulatedWordTimings(
                        text = line.text,
                        lineStartMs = line.startMs,
                        lineEndMs = line.endMs,
                    )
                    else -> emptyList()
                }
            }

            Column(
                modifier = rowMod
                    .fillMaxWidth()
                    .graphicsLayer { clip = false },
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (isActive && displayWords.isNotEmpty()) {
                    KaraokeLyricText(
                        words = displayWords,
                        positionMs = smoothPosMs,
                        fontSize = 31.sp,
                        lineHeight = 40.sp,
                        activeColor = Color.White,
                        inactiveColor = Color.White.copy(alpha = 0.42f),
                        glowEnabled = glowEnabled,
                        glowRadiusDp = 16.dp,
                        glowIntensity = 0.70f,
                        wordFloatEnabled = wordFloatEnabled,
                    )
                } else {
                    Text(
                        text = line.text,
                        color = Color.White,
                        fontSize = if (isActive) 31.sp else 23.sp,
                        fontWeight = FontWeight.Black,
                        lineHeight = if (isActive) 38.sp else 30.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(vertical = if (isActive) 4.dp else 2.dp),
                    )
                }
                if (line.translation.isNotBlank()) {
                    Text(
                        text = line.translation,
                        color = Color.White.copy(alpha = if (isActive) 0.78f else 0.72f),
                        fontSize = if (isActive) 16.sp else 14.sp,
                        fontWeight = FontWeight.Bold,
                        lineHeight = if (isActive) 22.sp else 19.sp,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun BottomControlDock(
    player: TVPlayer,
    state: TVPlayerUiState,
    room: ListeningRoom,
    roomState: ListeningRoomState,
    playFocus: FocusRequester,
    modifier: Modifier = Modifier,
) {
    if (state.loadingTitle != null) {
        ConnectedCapsule(modifier = modifier, height = 50.dp, contentPadding = 4.dp) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                SmallSpinner(Modifier.size(18.dp))
                Text(
                    text = state.loadingStatus,
                    color = SonaraColors.TextPrimary,
                    fontSize = 14.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            ConnectedCapsuleDivider(height = 20.dp)
            CapsuleSegmentButton(
                label = "取消",
                horizontalPadding = 20.dp,
                onClick = { player.cancelLoad() },
            )
        }
        return
    }

    Row(
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 1. Progress Bar Capsule (desktop GlassSeekFill + _clockShade)
        ProgressBarCapsule(
            position = state.position,
            duration = state.duration,
            bufferedFraction = state.bufferedFraction,
            buffering = state.buffering,
            showBuffered = state.current != null,
            onClick = { player.toggle() },
            modifier = Modifier.weight(1f),
        )

        // 2. Transport Connected Capsule: Prev | -10s | Play/Pause | +10s | Next
        ConnectedCapsule(height = 50.dp, contentPadding = 3.dp) {
            CapsuleSegmentButton(
                icon = Icons.Rounded.SkipPrevious,
                contentDescription = "上一首",
                enabled = state.queue != null,
                horizontalPadding = 13.dp,
                iconSize = 20.dp,
                onClick = { player.previous() },
            )
            ConnectedCapsuleDivider()
            val backIcon = if (state.skipSeconds >= 30) Icons.Rounded.Replay30 else Icons.Rounded.Replay10
            CapsuleSegmentButton(
                icon = backIcon,
                contentDescription = "后退 ${state.skipSeconds} 秒",
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = { player.seek(state.position - state.skipSeconds) },
            )
            ConnectedCapsuleDivider()
            CapsuleSegmentButton(
                icon = if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                contentDescription = if (state.playing) "暂停" else "播放",
                horizontalPadding = 17.dp,
                iconSize = 24.dp,
                modifier = Modifier.focusRequester(playFocus),
                onClick = { player.toggle() },
            )
            ConnectedCapsuleDivider()
            val fwdIcon = if (state.skipSeconds >= 30) Icons.Rounded.Forward30 else Icons.Rounded.Forward10
            CapsuleSegmentButton(
                icon = fwdIcon,
                contentDescription = "前进 ${state.skipSeconds} 秒",
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = { player.seek(state.position + state.skipSeconds) },
            )
            ConnectedCapsuleDivider()
            CapsuleSegmentButton(
                icon = Icons.Rounded.SkipNext,
                contentDescription = "下一首",
                enabled = player.nextAvailable,
                horizontalPadding = 13.dp,
                iconSize = 20.dp,
                onClick = { player.next() },
            )
        }

        // 3. Utility Connected Capsule: Repeat | Room EQ | Queue | Connect
        ConnectedCapsule(height = 50.dp, contentPadding = 3.dp) {
            CapsuleSegmentButton(
                icon = if (state.repeatOne) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                contentDescription = if (state.repeatOne) "关闭单曲循环" else "单曲循环",
                activeDot = state.repeatOne,
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = { player.setRepeatOne(!state.repeatOne) },
            )
            ConnectedCapsuleDivider()
            CapsuleSegmentButton(
                icon = Icons.Rounded.GraphicEq,
                contentDescription = "房间声学",
                activeDot = roomState.active,
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = {
                    if (roomState.bypass) player.selectTab(TVTab.SETTINGS)
                    else room.toggle()
                },
            )
            ConnectedCapsuleDivider()
            CapsuleSegmentButton(
                icon = Icons.AutoMirrored.Rounded.QueueMusic,
                contentDescription = "播放队列",
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = { player.selectTab(TVTab.QUEUE) },
            )
            ConnectedCapsuleDivider()
            CapsuleSegmentButton(
                icon = Icons.Rounded.Devices,
                contentDescription = "连接设备",
                horizontalPadding = 13.dp,
                iconSize = 19.dp,
                onClick = { player.selectTab(TVTab.CONNECT) },
            )
        }
    }
}

@Composable
private fun ProgressBarCapsule(
    position: Double,
    duration: Double,
    bufferedFraction: Double,
    buffering: Boolean,
    showBuffered: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    val safeDur = duration.coerceAtLeast(1.0)
    val playFrac = (position / safeDur).coerceIn(0.0, 1.0).toFloat()
    val bufFrac = bufferedFraction.coerceIn(0.0, 1.0).toFloat()
    val clockStyle = TextStyle(
        fontSize = 14.sp,
        fontWeight = FontWeight.SemiBold,
        fontFamily = FontFamily.Monospace,
        shadow = Shadow(color = Color(0xFF0A0C10), blurRadius = 3f),
    )

    Box(
        modifier = modifier
            .height(50.dp)
            .surfaceStyle(CircleShape, isPanel = false)
            .then(
                if (focused) Modifier.border(1.75.dp, SonaraColors.FocusedSegmentBorder, CircleShape)
                else Modifier,
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable(onClick = onClick),
    ) {
        if (showBuffered && bufFrac > 0f && bufFrac < 1f) {
            Box(
                modifier = Modifier
                    .fillMaxHeight()
                    .fillMaxWidth(bufFrac)
                    .background(SonaraColors.ProgressBuffered),
            )
        }
        // Sharp vertical right edge inside the rounded capsule, matching desktop _SeekFillPainter
        Box(
            modifier = Modifier
                .fillMaxHeight()
                .fillMaxWidth(playFrac)
                .background(SonaraColors.ProgressSeekFill),
        )
        // Subtle horizontal clock shade matching desktop _clockShade
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(SonaraColors.ClockShadeBrush),
        )
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 18.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = formatTimestamp(position),
                color = Color.White,
                style = clockStyle,
            )
            if (buffering) {
                Text(
                    text = "正在缓冲",
                    color = Color.White.copy(alpha = 0.85f),
                    fontSize = 12.sp,
                )
            } else if (showBuffered && bufFrac > 0f && bufFrac < 1f) {
                Text(
                    text = "已缓冲 ${(bufFrac * 100).toInt()}%",
                    color = Color.White.copy(alpha = 0.72f),
                    fontSize = 12.sp,
                )
            }
            Text(
                text = formatTimestamp(duration),
                color = Color.White.copy(alpha = 0.80f),
                style = clockStyle,
            )
        }
    }
}
