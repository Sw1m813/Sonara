// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.R
import com.sw1m813.sonara.tv.connect.ConnectUiState
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVPlayerUiState
import com.sw1m813.sonara.tv.player.TVTab

@Composable
fun PlayQueueScreen(
    player: TVPlayer,
    state: TVPlayerUiState,
    connectState: ConnectUiState,
) {
    val contentFocus = remember { FocusRequester() }
    val hasQueueTracks = state.queue?.tracks?.isNotEmpty() == true
    RequestInitialFocus(contentFocus, hasQueueTracks)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 56.dp, vertical = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Left summary
        Column(
            modifier = Modifier.width(300.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("播放队列", color = SonaraColors.TextPrimary, fontSize = 36.sp, fontWeight = FontWeight.Bold)
            val queue = state.queue
            if (queue != null) {
                Text(
                    text = "第 ${state.index + 1} 首，共 ${queue.tracks.size} 首",
                    color = SonaraColors.TextPrimary,
                    fontSize = 16.sp,
                )
                if (queue.pluginCount > 0) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Icon(Icons.Rounded.Extension, null, tint = SonaraColors.Accent, modifier = Modifier.size(16.dp))
                        Text("${queue.pluginCount} 首来自插件", color = SonaraColors.TextSecondary, fontSize = 14.sp)
                    }
                }
                Text(
                    text = connectState.deviceName ?: "Sonara Connect",
                    color = SonaraColors.TextSecondary,
                    fontSize = 14.sp,
                )
                if (!player.queueAvailable) {
                    Text(
                        text = if (state.bufferedFraction == 1.0) {
                            "当前歌曲仍可播放。请重新接力队列以切换歌曲。"
                        } else {
                            "请重新连接来源设备并接力队列。"
                        },
                        color = SonaraColors.TextMuted,
                        fontSize = 13.sp,
                    )
                }
            } else {
                Text(
                    text = "连接手机或电脑上的 Sonara，接力播放队列或从共享插件点歌。",
                    color = SonaraColors.TextSecondary,
                    fontSize = 15.sp,
                )
            }
            Spacer(Modifier.height(4.dp))
            TvActionButton(
                text = if (connectState.isConnected) "管理连接" else "连接设备",
                leadingIcon = Icons.Rounded.Devices,
                onClick = { player.selectTab(TVTab.CONNECT) },
            )
            if (state.loadingTitle != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    SmallSpinner()
                    Text(state.loadingStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                TvActionButton(text = "取消接收", onClick = { player.cancelLoad() })
            }
        }

        // Right panel
        SettingsPanel(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
        ) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val queue = state.queue
                if (queue != null) {
                    item { PanelHeader("来自 Sonara Connect", topPadding = 0.dp) }
                    itemsIndexed(queue.tracks, key = { _, t -> t.id }) { i, track ->
                        val isCurrent = i == state.index
                        val targetIdx = if (state.index in queue.tracks.indices) state.index else 0
                        TvRow(
                            title = track.title,
                            modifier = if (i == targetIdx) Modifier.focusRequester(contentFocus) else Modifier,
                            subtitle = track.artist.ifEmpty { null },
                            leadingIcon = if (isCurrent) {
                                if (state.playing) Icons.Rounded.GraphicEq else Icons.Rounded.Pause
                            } else {
                                null
                            },
                            enabled = player.queueAvailable || isCurrent,
                            trailingContent = { fg ->
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    if (state.preloadingIndex == i) {
                                        SmallSpinner(Modifier.size(16.dp))
                                    } else if (state.preloadedIndex == i) {
                                        Icon(
                                            Icons.Rounded.CheckCircle,
                                            contentDescription = "已预载",
                                            tint = fg.copy(alpha = 0.72f),
                                            modifier = Modifier.size(16.dp),
                                        )
                                        Text("已预载", color = fg.copy(alpha = 0.72f), fontSize = 12.sp)
                                    }
                                    if (!track.isLocal) {
                                        Icon(
                                            imageVector = if (track.direct != null) Icons.Rounded.Bolt else Icons.Rounded.Extension,
                                            contentDescription = track.sourceLabel,
                                            tint = if (track.direct != null) SonaraColors.Accent else fg.copy(alpha = 0.7f),
                                            modifier = Modifier.size(16.dp),
                                        )
                                    }
                                    if (track.duration > 0.0) {
                                        Text(
                                            text = formatTimestamp(track.duration),
                                            color = fg.copy(alpha = 0.7f),
                                            fontSize = 13.sp,
                                            fontFamily = FontFamily.Monospace,
                                        )
                                    }
                                }
                            },
                            onClick = { player.select(i) },
                        )
                    }
                    item { Spacer(Modifier.height(12.dp)) }
                }
                item { PanelHeader("内置试听", topPadding = 0.dp) }
                item {
                    TvRow(
                        title = "潮汐之后",
                        modifier = if (!hasQueueTracks) Modifier.focusRequester(contentFocus) else Modifier,
                        trailingContent = { fg ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Image(
                                    painter = painterResource(R.drawable.after_the_tide),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .size(36.dp)
                                        .clip(RoundedCornerShape(6.dp)),
                                )
                                Text(
                                    text = "0:48",
                                    color = fg.copy(alpha = 0.75f),
                                    fontSize = 14.sp,
                                    fontFamily = FontFamily.Monospace,
                                )
                            }
                        },
                        onClick = {
                            if (state.queue == null) {
                                player.play()
                                player.selectTab(TVTab.PLAYER)
                            } else {
                                player.useDemo(autoplay = true)
                            }
                        },
                    )
                }
            }
        }
    }
}
