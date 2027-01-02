// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import android.graphics.BitmapShader
import android.graphics.Shader
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.sw1m813.sonara.tv.plugin.TvPluginOffer
import com.sw1m813.sonara.tv.plugin.TvPluginSyncOffer
import com.sw1m813.sonara.tv.ui.TvActionButton
import com.sw1m813.sonara.tv.ui.RequestInitialFocus
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVTab
import com.sw1m813.sonara.tv.ui.BlurBackground
import com.sw1m813.sonara.tv.ui.ConnectScreen
import com.sw1m813.sonara.tv.ui.DiscoverScreen
import com.sw1m813.sonara.tv.ui.GlassBackdropState
import com.sw1m813.sonara.tv.ui.LocalGlassBackdrop
import com.sw1m813.sonara.tv.ui.NowPlayingScreen
import com.sw1m813.sonara.tv.ui.PlayQueueScreen
import com.sw1m813.sonara.tv.ui.SettingsScreen
import com.sw1m813.sonara.tv.ui.SonaraColors
import com.sw1m813.sonara.tv.ui.SonaraTVTheme
import com.sw1m813.sonara.tv.ui.TopTabBar
import com.sw1m813.sonara.tv.ui.TvConfirmDialog
import com.sw1m813.sonara.tv.ui.buildPreblurredBackdrop
import com.sw1m813.sonara.tv.ui.extractDeepCoverTone

class MainActivity : ComponentActivity() {
    private lateinit var player: TVPlayer

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        player = TVPlayer(this)
        setContent {
            val state by player.state.collectAsState()
            SonaraTVTheme(liquidGlass = state.liquidGlass) {
                SonaraTVRoot(player)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        player.setForeground(true)
    }

    override fun onStop() {
        player.setForeground(false)
        super.onStop()
    }

    override fun onDestroy() {
        player.release()
        super.onDestroy()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            val st = player.state.value
            when (event.keyCode) {
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                    player.toggle()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_PLAY -> {
                    player.play()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                    player.pause()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_NEXT -> {
                    player.next()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                    player.previous()
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                    player.seek(st.position + st.skipSeconds)
                    return true
                }
                KeyEvent.KEYCODE_MEDIA_REWIND -> {
                    player.seek(st.position - st.skipSeconds)
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }
}

@Composable
private fun SonaraTVRoot(player: TVPlayer) {
    val state by player.state.collectAsState()
    val connectState by player.connect.state.collectAsState()
    val roomState by player.room.state.collectAsState()

    var rootSize by remember { mutableStateOf(IntSize.Zero) }
    val backdropArt = state.artwork
    val deepColor = remember(backdropArt) { extractDeepCoverTone(backdropArt) }
    var backdropState by remember { mutableStateOf<GlassBackdropState?>(null) }

    LaunchedEffect(backdropArt, deepColor, state.liquidGlass, rootSize) {
        if (rootSize.width <= 0 || rootSize.height <= 0) return@LaunchedEffect
        val veil = if (state.liquidGlass) SonaraColors.BackdropVeilGlass else SonaraColors.BackdropVeilFlat
        val coverAlpha = if (state.liquidGlass) 0.50f else 0.44f
        val bmp = buildPreblurredBackdrop(backdropArt, deepColor, veil, coverAlpha)
        val shader = BitmapShader(bmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        backdropState = GlassBackdropState(
            bitmap = bmp,
            shader = shader,
            rootWidth = rootSize.width.toFloat(),
            rootHeight = rootSize.height.toFloat(),
        )
    }

    CompositionLocalProvider(LocalGlassBackdrop provides backdropState) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .onSizeChanged { rootSize = it },
        ) {
            BlurBackground(artwork = backdropArt)

            val hasOnlinePlugin = connectState.isConnected && connectState.installedPlugins.any { it.valid }

            Column(modifier = Modifier.fillMaxSize()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterHorizontally)
                        .padding(top = 20.dp, bottom = 4.dp),
                ) {
                    TopTabBar(
                        selectedTab = state.tab,
                        showDiscover = hasOnlinePlugin,
                        onSelectTab = { player.selectTab(it) },
                    )
                }
                Box(modifier = Modifier.weight(1f)) {
                    when (state.tab) {
                        TVTab.PLAYER -> NowPlayingScreen(
                            player = player,
                            state = state,
                            room = player.room,
                            roomState = roomState,
                        )
                        TVTab.DISCOVER -> DiscoverScreen(
                            player = player,
                            playerState = state,
                            connectState = connectState,
                        )
                        TVTab.QUEUE -> PlayQueueScreen(player = player, state = state, connectState = connectState)
                        TVTab.CONNECT -> ConnectScreen(
                            player = player,
                            playerState = state,
                            client = player.connect,
                            connectState = connectState,
                        )
                        TVTab.SETTINGS -> SettingsScreen(
                            player = player,
                            state = state,
                            room = player.room,
                            roomState = roomState,
                        )
                    }
                }
            }

            connectState.pendingSyncOffer?.let { syncOffer ->
                TvPluginSyncOfferDialog(
                    offer = syncOffer,
                    onAccept = { player.connect.reviewSyncOffer(syncOffer, accept = true) },
                    onDecline = { player.connect.reviewSyncOffer(syncOffer, accept = false) },
                )
            }

            if (connectState.pendingSyncOffer == null) {
                connectState.pendingPluginOffer?.let { offer ->
                    TvPluginOfferDialog(
                        offer = offer,
                        onAccept = { player.connect.reviewPluginOffer(offer, accept = true) },
                        onDecline = { player.connect.reviewPluginOffer(offer, accept = false) },
                    )
                }
            }

            state.alert?.let { message ->
                TvConfirmDialog(
                    title = "Sonara",
                    message = message,
                    confirmText = "好",
                    cancelText = "关闭",
                    onConfirm = { player.dismissAlert() },
                    onDismiss = { player.dismissAlert() },
                )
            }
        }
    }
}

@Composable
private fun TvPluginSyncOfferDialog(
    offer: TvPluginSyncOffer,
    onAccept: () -> Unit,
    onDecline: () -> Unit,
) {
    val acceptFocus = remember { FocusRequester() }
    RequestInitialFocus(acceptFocus, offer.id)
    val previewNames = offer.plugins.take(4).joinToString("、") { it.name } +
        if (offer.plugins.size > 4) " 等" else ""
    Dialog(
        onDismissRequest = onDecline,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Column(
            modifier = Modifier
                .width(560.dp)
                .clip(RoundedCornerShape(24.dp))
                .background(Color(0xFF171A22))
                .border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(24.dp))
                .padding(horizontal = 32.dp, vertical = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = "同步在线音源插件",
                color = SonaraColors.TextPrimary,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = "是否允许将「${offer.sender}」上的在线音源插件（共 ${offer.plugins.size} 个）及登录状态同步到电视？",
                color = SonaraColors.TextPrimary.copy(alpha = 0.94f),
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                lineHeight = 23.sp,
            )
            Text(
                text = "包含：$previewNames",
                color = SonaraColors.Accent.copy(alpha = 0.92f),
                fontSize = 14.sp,
                lineHeight = 20.sp,
            )
            Text(
                text = "电视端将直接获取在线音源和歌词；断开连接后会自动删除所有插件和登录状态。",
                color = SonaraColors.TextSecondary,
                fontSize = 13.sp,
                lineHeight = 19.sp,
            )
            Spacer(Modifier.height(6.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(14.dp, Alignment.End),
            ) {
                TvActionButton(text = "拒绝", onClick = onDecline)
                TvActionButton(
                    text = "允许并同步",
                    prominent = true,
                    modifier = Modifier.focusRequester(acceptFocus),
                    onClick = onAccept,
                )
            }
        }
    }
}

@Composable
private fun TvPluginOfferDialog(
    offer: TvPluginOffer,
    onAccept: () -> Unit,
    onDecline: () -> Unit,
) {
    val acceptFocus = remember { FocusRequester() }
    RequestInitialFocus(acceptFocus, offer.id)
    val loginNote = if (offer.plugin.hasLoginState) {
        "包含来源设备的登录状态与插件设置，电视本机将直接获取在线音源和歌词。断开连接后将自动删除插件和登录状态。"
    } else {
        "将在电视本机运行该插件以直接获取在线音源和歌词。断开连接后将自动删除该插件。"
    }
    Dialog(
        onDismissRequest = onDecline,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Column(
            modifier = Modifier
                .width(520.dp)
                .clip(RoundedCornerShape(24.dp))
                .background(Color(0xFF171A22))
                .border(1.dp, Color.White.copy(alpha = 0.16f), RoundedCornerShape(24.dp))
                .padding(horizontal = 32.dp, vertical = 28.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = "同步电视插件",
                color = SonaraColors.TextPrimary,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = "${offer.sender} 想要发送插件「${offer.plugin.name}」(${offer.plugin.version})",
                color = SonaraColors.TextPrimary.copy(alpha = 0.92f),
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
            )
            Text(
                text = loginNote,
                color = SonaraColors.TextSecondary,
                fontSize = 14.sp,
                lineHeight = 20.sp,
            )
            Spacer(Modifier.height(6.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(14.dp, Alignment.End),
            ) {
                TvActionButton(text = "拒绝", onClick = onDecline)
                TvActionButton(
                    text = "安装并同步",
                    prominent = true,
                    modifier = Modifier.focusRequester(acceptFocus),
                    onClick = onAccept,
                )
            }
        }
    }
}
