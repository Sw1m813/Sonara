// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Speaker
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.BuildConfig
import com.sw1m813.sonara.tv.audio.ListeningRoom
import com.sw1m813.sonara.tv.audio.ListeningRoomState
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVPlayerUiState

@Composable
fun SettingsScreen(
    player: TVPlayer,
    state: TVPlayerUiState,
    room: ListeningRoom,
    roomState: ListeningRoomState,
) {
    var showRoom by remember { mutableStateOf(false) }
    var showSkipPicker by remember { mutableStateOf(false) }

    if (showRoom) {
        BackHandler { showRoom = false }
        ListeningRoomScreen(room = room, roomState = roomState, onBack = { showRoom = false })
        return
    }

    val firstRowFocus = remember { FocusRequester() }
    RequestInitialFocus(firstRowFocus, Unit)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 56.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(56.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(
            modifier = Modifier.width(300.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("设置", color = SonaraColors.TextPrimary, fontSize = 36.sp, fontWeight = FontWeight.Bold)
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(Icons.Rounded.Speaker, null, tint = SonaraColors.TextSecondary, modifier = Modifier.size(18.dp))
                Text(
                    text = roomState.output,
                    color = SonaraColors.TextSecondary,
                    fontSize = 15.sp,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        SettingsPanel(
            modifier = Modifier
                .width(520.dp)
                .heightIn(max = 460.dp),
        ) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                item { PanelHeader("外观", topPadding = 0.dp) }
                item {
                    TvToggleRow(
                        title = "液态玻璃",
                        modifier = Modifier.focusRequester(firstRowFocus),
                        subtitle = "关闭时使用默认扁平化设计",
                        leadingIcon = Icons.Rounded.AutoAwesome,
                        checked = state.liquidGlass,
                        onCheckedChange = { player.setLiquidGlass(it) },
                    )
                }

                item { PanelHeader("歌词", topPadding = 12.dp) }
                item {
                    TvToggleRow(
                        title = "模拟逐字歌词",
                        subtitle = "为普通 LRC 歌词生成平滑逐字扫光",
                        checked = state.simulateKaraokeLrc,
                        onCheckedChange = { player.setSimulateKaraokeLrc(it) },
                    )
                }
                item {
                    TvToggleRow(
                        title = "歌词柔光",
                        subtitle = "当前逐字歌词双层柔光晕染效果",
                        checked = state.karaokeGlow,
                        onCheckedChange = { player.setKaraokeGlow(it) },
                    )
                }
                item {
                    TvToggleRow(
                        title = "逐字上浮",
                        subtitle = "唱到每个字时轻盈上浮",
                        checked = state.karaokeWordFloat,
                        onCheckedChange = { player.setKaraokeWordFloat(it) },
                    )
                }

                item { PanelHeader("音频", topPadding = 12.dp) }
                item {
                    TvRow(
                        title = "房间声学",
                        leadingIcon = Icons.Rounded.SpeakerGroup,
                        trailingText = roomState.summary,
                        showChevron = true,
                        onClick = { showRoom = true },
                    )
                }

                item { PanelHeader("播放", topPadding = 12.dp) }
                item {
                    TvToggleRow(
                        title = "自动播放下一首",
                        checked = state.playNext,
                        onCheckedChange = { player.setPlayNext(it) },
                    )
                }
                item {
                    TvRow(
                        title = "前进和后退时长",
                        trailingText = "${state.skipSeconds} 秒",
                        showChevron = true,
                        onClick = { showSkipPicker = true },
                    )
                }
                item {
                    TvToggleRow(
                        title = "预加载下一首",
                        checked = state.preloadNext,
                        onCheckedChange = { player.setPreloadNext(it) },
                    )
                }

                item { PanelHeader("关于", topPadding = 12.dp) }
                item {
                    TvRow(
                        title = "Sonara 实验版",
                        trailingText = BuildConfig.VERSION_NAME,
                        onClick = {},
                    )
                }
            }
        }
    }

    if (showSkipPicker) {
        TvChoiceDialog(
            title = "前进和后退时长",
            options = listOf(10 to "10 秒", 15 to "15 秒", 30 to "30 秒"),
            selected = state.skipSeconds,
            onSelect = { player.setSkipSeconds(it) },
            onDismiss = { showSkipPicker = false },
        )
    }
}
