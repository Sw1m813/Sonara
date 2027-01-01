// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.SpeakerGroup
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.audio.ListeningRoom
import com.sw1m813.sonara.tv.audio.ListeningRoomState
import com.sw1m813.sonara.tv.audio.RoomMeasurement
import com.sw1m813.sonara.tv.audio.RoomPlacement
import com.sw1m813.sonara.tv.audio.RoomPlan
import com.sw1m813.sonara.tv.audio.RoomSettings
import com.sw1m813.sonara.tv.audio.RoomTone
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min

@Composable
fun ListeningRoomScreen(
    room: ListeningRoom,
    roomState: ListeningRoomState,
    onBack: () -> Unit,
) {
    val settings = roomState.settings
    var showPlacement by remember { mutableStateOf(false) }
    var pendingPlacement by remember { mutableStateOf<RoomPlacement?>(null) }
    var showStrength by remember { mutableStateOf(false) }
    var showTone by remember { mutableStateOf(false) }
    var showBass by remember { mutableStateOf(false) }
    var showClarity by remember { mutableStateOf(false) }
    var showReset by remember { mutableStateOf(false) }
    var showCalInfo by remember { mutableStateOf(false) }

    val roomFocus = remember { FocusRequester() }
    RequestInitialFocus(roomFocus, roomState.bypass)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Left: plot & status
        Column(
            modifier = Modifier.width(380.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            TvActionButton(
                text = "返回",
                leadingIcon = Icons.Rounded.ArrowBack,
                modifier = if (roomState.bypass) Modifier.focusRequester(roomFocus) else Modifier,
                onClick = onBack,
            )
            Text("房间声学", color = SonaraColors.TextPrimary, fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(Icons.Rounded.SpeakerGroup, null, tint = SonaraColors.TextSecondary, modifier = Modifier.size(18.dp))
                Text(
                    text = roomState.output,
                    color = SonaraColors.TextPrimary,
                    fontSize = 15.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(roomState.summary, color = SonaraColors.TextSecondary, fontSize = 14.sp)
            FrequencyResponsePlot(
                plan = roomState.plan,
                active = roomState.active,
                modifier = Modifier
                    .fillMaxWidth()
                    .height(176.dp),
            )
            Text(
                text = when {
                    roomState.bypass -> "请切换到电视或外接扬声器。耳机和无法识别的输出会自动跳过校正。"
                    roomState.active -> "预衰减 %.1f dB  ·  %d 个滤波器".format(
                        roomState.plan.preampDB,
                        roomState.plan.bands.size,
                    )
                    else -> "开启后可切换摆位与音色。只处理 Sonara 播放的音乐。"
                },
                color = SonaraColors.TextSecondary,
                fontSize = 13.sp,
                fontFamily = if (roomState.active) FontFamily.Monospace else FontFamily.Default,
            )
        }

        // Right: controls
        SettingsPanel(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
        ) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                item {
                    TvToggleRow(
                        title = "房间校正",
                        checked = settings.enabled,
                        enabled = !roomState.bypass,
                        modifier = if (!roomState.bypass) Modifier.focusRequester(roomFocus) else Modifier,
                        onCheckedChange = { enabled ->
                            room.updateSettings { s ->
                                s.copy(
                                    enabled = enabled,
                                    strength = if (enabled && s.strength == 0.0) 0.85 else s.strength,
                                )
                            }
                        },
                    )
                }
                item {
                    TvRow(
                        title = "扫频校准说明",
                        trailingText = "即将支持远程扫频",
                        showChevron = true,
                        onClick = { showCalInfo = true },
                    )
                }
                item { PanelHeader("扬声器") }
                item {
                    TvRow(
                        title = "摆位",
                        trailingText = settings.placement.title,
                        showChevron = true,
                        enabled = !roomState.bypass,
                        onClick = { showPlacement = true },
                    )
                }
                item {
                    TvRow(
                        title = "校正强度",
                        trailingText = "${(settings.strength * 100).toInt()}%",
                        showChevron = true,
                        enabled = !roomState.bypass,
                        onClick = { showStrength = true },
                    )
                }
                item {
                    TvRow(
                        title = "音色",
                        trailingText = settings.tone.title,
                        showChevron = true,
                        enabled = !roomState.bypass,
                        onClick = { showTone = true },
                    )
                }
                item { PanelHeader("微调") }
                item {
                    TvToggleRow(
                        title = "减少低音",
                        checked = settings.reduceBass,
                        enabled = !roomState.bypass,
                        onCheckedChange = { checked -> room.updateSettings { it.copy(reduceBass = checked) } },
                    )
                }
                item {
                    TvToggleRow(
                        title = "增强对白",
                        checked = settings.enhanceDialogue,
                        enabled = !roomState.bypass,
                        onCheckedChange = { checked -> room.updateSettings { it.copy(enhanceDialogue = checked) } },
                    )
                }
                item {
                    TvRow(
                        title = "低音",
                        trailingText = formatDb(settings.bassTrimDB.toInt()),
                        showChevron = true,
                        enabled = !roomState.bypass,
                        onClick = { showBass = true },
                    )
                }
                item {
                    TvRow(
                        title = "清晰度",
                        trailingText = formatDb(settings.clarityDB.toInt()),
                        showChevron = true,
                        enabled = !roomState.bypass,
                        onClick = { showClarity = true },
                    )
                }
                item { Spacer(Modifier.height(8.dp)) }
                item {
                    TvRow(
                        title = "重置当前输出的设置",
                        destructive = true,
                        enabled = !roomState.bypass,
                        onClick = { showReset = true },
                    )
                }
            }
        }
    }

    if (showPlacement) {
        TvChoiceDialog(
            title = "扬声器摆位",
            options = RoomPlacement.entries.map { it to it.title },
            selected = settings.placement,
            onSelect = { chosen ->
                if (chosen != settings.placement) {
                    if (settings.measurement == null) {
                        room.updateSettings { it.withPlacement(chosen) }
                    } else {
                        pendingPlacement = chosen
                    }
                }
            },
            onDismiss = { showPlacement = false },
        )
    }

    pendingPlacement?.let { target ->
        TvConfirmDialog(
            title = "更改摆位？",
            message = "更改摆位会移除已保存的扫频结果。",
            confirmText = "更改摆位",
            destructive = true,
            onConfirm = {
                room.updateSettings { it.withPlacement(target) }
                pendingPlacement = null
            },
            onDismiss = { pendingPlacement = null },
        )
    }

    if (showStrength) {
        TvChoiceDialog(
            title = "校正强度",
            options = listOf(25, 50, 75, 85, 100).map { (it / 100.0) to "$it%" },
            selected = settings.strength,
            onSelect = { value -> room.updateSettings { it.copy(strength = value) } },
            onDismiss = { showStrength = false },
        )
    }

    if (showTone) {
        TvChoiceDialog(
            title = "音色",
            options = RoomTone.entries.map { it to it.title },
            selected = settings.tone,
            onSelect = { value -> room.updateSettings { it.copy(tone = value) } },
            onDismiss = { showTone = false },
        )
    }

    if (showBass) {
        TvChoiceDialog(
            title = "低音微调",
            options = (-6..3).map { it.toDouble() to formatDb(it) },
            selected = settings.bassTrimDB,
            onSelect = { value -> room.updateSettings { it.copy(bassTrimDB = value) } },
            onDismiss = { showBass = false },
        )
    }

    if (showClarity) {
        TvChoiceDialog(
            title = "清晰度微调",
            options = (-3..4).map { it.toDouble() to formatDb(it) },
            selected = settings.clarityDB,
            onSelect = { value -> room.updateSettings { it.copy(clarityDB = value) } },
            onDismiss = { showClarity = false },
        )
    }

    if (showReset) {
        TvConfirmDialog(
            title = "重置此输出的所有设置？",
            message = "将恢复默认预设并移除已保存的校准结果。",
            confirmText = "重置",
            destructive = true,
            onConfirm = {
                room.updateSettings { RoomSettings() }
                showReset = false
            },
            onDismiss = { showReset = false },
        )
    }

    if (showCalInfo) {
        TvConfirmDialog(
            title = "关于扫频校准",
            message = "Apple TV 版本使用苹果生态独占的互通麦克风；Android TV 当前提供扬声器预设、9 段参数 EQ 引擎和实时音色微调，并已保留扫频拟合模型，后续可接入 Sonara Connect 手机远程麦克风校准。",
            confirmText = "知道了",
            onConfirm = { showCalInfo = false },
            onDismiss = { showCalInfo = false },
        )
    }
}

private fun formatDb(n: Int): String = if (n == 0) "0 dB" else if (n > 0) "+$n dB" else "$n dB"

@Composable
private fun FrequencyResponsePlot(
    plan: RoomPlan,
    active: Boolean,
    modifier: Modifier = Modifier,
) {
    val freqs = RoomMeasurement.FREQUENCIES
    val values = remember(plan, active) {
        freqs.map { if (active) plan.responseDB(it) else 0.0 }
    }
    val minDb = min(-12.0, values.minOrNull() ?: 0.0)
    val maxDb = max(6.0, values.maxOrNull() ?: 0.0)
    val span = (maxDb - minDb).coerceAtLeast(1.0)
    val minLog = log10(20.0)
    val maxLog = log10(20_000.0)

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("校正曲线 · dB", color = SonaraColors.TextSecondary, fontSize = 12.sp)
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
        ) {
            val w = size.width
            val h = size.height

            fun xFor(hz: Double): Float =
                (((log10(hz) - minLog) / (maxLog - minLog)) * w).toFloat()

            fun yFor(db: Double): Float =
                (((maxDb - db) / span) * h).toFloat()

            // Vertical log grid lines
            val marks = doubleArrayOf(50.0, 200.0, 1_000.0, 5_000.0, 15_000.0)
            for (hz in marks) {
                val x = xFor(hz)
                drawLine(
                    color = Color.White.copy(alpha = 0.09f),
                    start = Offset(x, 0f),
                    end = Offset(x, h),
                    strokeWidth = 1f,
                )
            }

            // 0 dB reference line
            val zeroY = yFor(0.0)
            drawLine(
                color = Color.White.copy(alpha = 0.35f),
                start = Offset(0f, zeroY),
                end = Offset(w, zeroY),
                strokeWidth = 1.5f,
            )

            // Response curve
            val path = Path()
            for (i in freqs.indices) {
                val x = xFor(freqs[i])
                val y = yFor(values[i])
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(
                path = path,
                color = if (active) SonaraColors.Accent else SonaraColors.TextMuted,
                style = Stroke(width = 3.5f, cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
        }
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            listOf("50", "200", "1k", "5k", "15k Hz").forEach { label ->
                Text(label, color = SonaraColors.TextMuted, fontSize = 11.sp, fontFamily = FontFamily.Monospace)
            }
        }
    }
}
