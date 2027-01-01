// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.PhoneIphone
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Tv
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.connect.ConnectClient
import com.sw1m813.sonara.tv.connect.ConnectQR
import com.sw1m813.sonara.tv.connect.QRSource
import kotlinx.coroutines.launch

@Composable
fun ScanToConnectScreen(
    client: ConnectClient,
    onBack: () -> Unit,
) {
    val qr = remember { ConnectQR() }
    val qrState by qr.state.collectAsState()
    val clientState by client.state.collectAsState()
    val scope = rememberCoroutineScope()
    var pairing by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var showHostPicker by remember { mutableStateOf(false) }

    val primaryFocus = remember { FocusRequester() }
    val hasSource = qrState.source != null
    RequestInitialFocus(primaryFocus, hasSource, pairing)

    LaunchedEffect(Unit) {
        qr.start()
    }
    DisposableEffect(Unit) {
        onDispose { qr.stop() }
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 64.dp, vertical = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(60.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // Left QR / Device card
        Column(
            modifier = Modifier.width(320.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            val bitmap = qrState.bitmap
            val source = qrState.source
            when {
                bitmap != null -> {
                    val img = remember(bitmap) { bitmap.asImageBitmap() }
                    Box(
                        modifier = Modifier
                            .size(268.dp)
                            .clip(RoundedCornerShape(22.dp))
                            .background(Color.White)
                            .padding(20.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Image(
                            bitmap = img,
                            contentDescription = "Sonara 电视配对二维码",
                            filterQuality = FilterQuality.None,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    Text("每 2 分钟自动更新", color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                source != null -> {
                    Icon(Icons.Rounded.PhoneIphone, null, tint = SonaraColors.TextPrimary, modifier = Modifier.size(84.dp))
                    Text(source.name, color = SonaraColors.TextPrimary, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Text(source.address.host, color = SonaraColors.TextSecondary, fontFamily = FontFamily.Monospace)
                }
                qrState.error != null || failure != null -> {
                    Icon(Icons.Rounded.QrCodeScanner, null, tint = SonaraColors.TextMuted, modifier = Modifier.size(96.dp))
                }
                else -> {
                    SmallSpinner(Modifier.size(32.dp))
                    Text(if (pairing) "正在连接手机" else "正在生成二维码", color = SonaraColors.TextSecondary)
                }
            }
        }

        // Right instructions / confirmation
        Column(
            modifier = Modifier.width(460.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            val source = qrState.source
            Text(
                text = if (source == null) "用手机扫码连接" else "确认连接此设备？",
                color = SonaraColors.TextPrimary,
                fontSize = 34.sp,
                fontWeight = FontWeight.Bold,
            )
            val err = failure ?: qrState.error
            when {
                err != null -> {
                    Text(err, color = SonaraColors.TextSecondary, fontSize = 15.sp)
                }
                source != null -> {
                    Text("确认后，这台手机将作为音乐来源。请让手机上的 Sonara 保持在前台。", color = SonaraColors.TextPrimary, fontSize = 15.sp)
                    val formattedPin = (0 until 16 step 4)
                        .joinToString(":") { source.invitation.pin.substring(it, it + 4).uppercase() }
                    Text("设备指纹  $formattedPin", color = SonaraColors.TextSecondary, fontFamily = FontFamily.Monospace, fontSize = 13.sp)
                    TvActionButton(
                        text = if (pairing) "正在连接…" else "确认连接",
                        modifier = Modifier.focusRequester(primaryFocus),
                        prominent = true,
                        enabled = !pairing,
                        onClick = {
                            if (pairing) return@TvActionButton
                            pairing = true
                            failure = null
                            val revBefore = clientState.pairingRevision
                            val offer: QRSource = source
                            qr.stop()
                            scope.launch {
                                try {
                                    client.pair(offer)
                                } catch (t: Throwable) {
                                    if (client.state.value.pairingRevision == revBefore) {
                                        failure = t.message ?: "配对失败"
                                        pairing = false
                                    }
                                }
                            }
                        },
                    )
                }
                !pairing -> {
                    Text("将手机和 Android TV 接入同一局域网。", color = SonaraColors.TextPrimary, fontSize = 15.sp)
                    Text("在手机的 Sonara 中打开「设置 → Connect」，选择「配对设备 → 扫描配对码」。", color = SonaraColors.TextPrimary, fontSize = 15.sp)
                    Text("扫描左侧二维码，在手机上点「确认配对」，然后在这里确认。支持 Android 与 iOS 端 Sonara 扫码连接。", color = SonaraColors.TextSecondary, fontSize = 13.sp)
                    if (qrState.addresses.size > 1) {
                        TvActionButton(
                            text = "电视地址：${qrState.host}",
                            leadingIcon = Icons.Rounded.Tv,
                            onClick = { showHostPicker = true },
                        )
                    } else if (qrState.bitmap != null) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Rounded.Tv, null, tint = SonaraColors.TextSecondary, modifier = Modifier.size(16.dp))
                            Text(qrState.host, color = SonaraColors.TextSecondary, fontFamily = FontFamily.Monospace, fontSize = 13.sp)
                        }
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (!pairing) {
                    TvActionButton(
                        text = if (qrState.source == null) "刷新二维码" else "重新扫码",
                        modifier = if (!hasSource) Modifier.focusRequester(primaryFocus) else Modifier,
                        leadingIcon = Icons.Rounded.Refresh,
                        onClick = {
                            failure = null
                            qr.start(qrState.host)
                        },
                    )
                }
                TvActionButton(
                    text = "返回",
                    modifier = if (pairing && !hasSource) Modifier.focusRequester(primaryFocus) else Modifier,
                    onClick = onBack,
                )
            }
        }
    }

    if (showHostPicker) {
        TvChoiceDialog(
            title = "选择电视局域网地址",
            options = qrState.addresses.map { it to it },
            selected = qrState.host,
            onSelect = { host ->
                failure = null
                qr.start(host)
            },
            onDismiss = { showHostPicker = false },
        )
    }
}
