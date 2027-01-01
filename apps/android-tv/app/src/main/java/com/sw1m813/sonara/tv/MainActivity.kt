// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import android.graphics.BitmapShader
import android.graphics.Shader
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVTab
import com.sw1m813.sonara.tv.ui.BlurBackground
import com.sw1m813.sonara.tv.ui.ConnectScreen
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

            Column(modifier = Modifier.fillMaxSize()) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterHorizontally)
                        .padding(top = 20.dp, bottom = 4.dp),
                ) {
                    TopTabBar(
                        selectedTab = state.tab,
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
