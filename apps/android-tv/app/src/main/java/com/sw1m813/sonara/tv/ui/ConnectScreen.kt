// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.KeyEvent
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Explore
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Radar
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import kotlinx.coroutines.delay
import com.sw1m813.sonara.tv.connect.ConnectClient
import com.sw1m813.sonara.tv.connect.ConnectDiscovery
import com.sw1m813.sonara.tv.connect.ConnectInvitation
import com.sw1m813.sonara.tv.connect.ConnectUiState
import com.sw1m813.sonara.tv.connect.PluginRow
import com.sw1m813.sonara.tv.plugin.TvPlugin
import com.sw1m813.sonara.tv.plugin.TvPluginSong
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVPlayerUiState
import com.sw1m813.sonara.tv.player.TVTab
import kotlinx.coroutines.launch

private enum class ConnectPage { MAIN, DEVICES, ADD, QR, PLUGINS, SEARCH, TV_PLUGINS, TV_PLUGIN_SEARCH }

@Composable
fun ConnectScreen(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    client: ConnectClient,
    connectState: ConnectUiState,
) {
    val context = LocalContext.current
    val discovery = remember { ConnectDiscovery(context) }
    val nearby by discovery.sources.collectAsState()
    val scope = rememberCoroutineScope()

    var page by remember { mutableStateOf(ConnectPage.MAIN) }
    var activePlugin by remember { mutableStateOf<PluginRow?>(null) }
    var activeTvPlugin by remember { mutableStateOf<TvPlugin?>(null) }
    var showForget by remember { mutableStateOf(false) }

    var host by remember { mutableStateOf("") }
    var port by remember { mutableStateOf("37421") }
    var code by remember { mutableStateOf("") }
    var link by remember { mutableStateOf("") }
    var pairingByLink by remember { mutableStateOf(false) }
    var scanRequested by remember { mutableStateOf(false) }
    var scanningNearby by remember { mutableStateOf(false) }
    var scanSerial by remember { mutableStateOf(0) }

    fun triggerNearbyScan() {
        scanRequested = true
        scanningNearby = true
        scanSerial++
        discovery.start()
        discovery.sendProbe()
    }

    LaunchedEffect(scanSerial) {
        if (scanSerial > 0) {
            delay(4_000L)
            scanningNearby = false
        }
    }

    fun clearForm() {
        host = ""
        port = "37421"
        code = ""
        link = ""
        pairingByLink = false
        scanRequested = false
        scanningNearby = false
    }

    LaunchedEffect(connectState.isConnected) {
        if (!connectState.isConnected && (page == ConnectPage.PLUGINS || page == ConnectPage.SEARCH)) {
            page = ConnectPage.MAIN
            activePlugin = null
        }
    }

    LaunchedEffect(connectState.pairingRevision) {
        clearForm()
        page = ConnectPage.MAIN
    }

    val discoverActive = (page == ConnectPage.ADD || (page == ConnectPage.MAIN && connectState.devices.isEmpty())) &&
        !pairingByLink && !connectState.awaitingCode
    LaunchedEffect(discoverActive) {
        if (discoverActive) discovery.start() else discovery.stop()
    }
    DisposableEffect(Unit) {
        onDispose { discovery.stop() }
    }

    if (page != ConnectPage.MAIN) {
        BackHandler {
            when (page) {
                ConnectPage.SEARCH -> {
                    client.endSearch()
                    page = ConnectPage.PLUGINS
                }
                ConnectPage.TV_PLUGIN_SEARCH -> {
                    page = ConnectPage.TV_PLUGINS
                }
                ConnectPage.QR -> page = ConnectPage.ADD
                ConnectPage.ADD -> {
                    client.cancelPairing()
                    clearForm()
                    page = if (connectState.devices.isEmpty()) ConnectPage.MAIN else ConnectPage.DEVICES
                }
                ConnectPage.DEVICES, ConnectPage.PLUGINS, ConnectPage.TV_PLUGINS -> page = ConnectPage.MAIN
                ConnectPage.MAIN -> Unit
            }
        }
    }

    when (page) {
        ConnectPage.QR -> ScanToConnectScreen(
            client = client,
            onBack = { page = if (connectState.devices.isEmpty()) ConnectPage.MAIN else ConnectPage.ADD },
        )
        ConnectPage.DEVICES -> DeviceListPage(
            connectState = connectState,
            onBack = { page = ConnectPage.MAIN },
            onAdd = {
                clearForm()
                page = ConnectPage.ADD
            },
            onSelect = { id ->
                if (id == connectState.activeDeviceId && connectState.isConnected) {
                    page = ConnectPage.MAIN
                } else {
                    scope.launch {
                        try {
                            client.selectDevice(id)
                            page = ConnectPage.MAIN
                        } catch (_: Throwable) {
                        }
                    }
                }
            },
        )
        ConnectPage.ADD -> PairingPage(
            adding = true,
            connectState = connectState,
            nearby = nearby,
            scanningNearby = scanningNearby,
            scanRequested = scanRequested,
            onScanNearby = ::triggerNearbyScan,
            host = host,
            onHostChange = { host = it },
            port = port,
            onPortChange = { port = it },
            code = code,
            onCodeChange = { code = it },
            link = link,
            onLinkChange = { link = it },
            pairingByLink = pairingByLink,
            onModeChange = { pairingByLink = it },
            onOpenQr = { page = ConnectPage.QR },
            onRequestCode = {
                scope.launch {
                    try {
                        client.requestCode(host, port.toIntOrNull() ?: 0)
                    } catch (_: Throwable) {
                    }
                }
            },
            onPickNearby = { src ->
                scope.launch {
                    try {
                        client.requestCode(src)
                    } catch (_: Throwable) {
                    }
                }
            },
            onSubmitCode = {
                val pin = code
                code = ""
                scope.launch {
                    try {
                        client.pairWithCode(pin)
                    } catch (_: Throwable) {
                    }
                }
            },
            onSubmitLink = {
                val inv = link
                link = ""
                scope.launch {
                    try {
                        client.pairWithLink(inv)
                    } catch (_: Throwable) {
                    }
                }
            },
            onCancelPairing = {
                client.cancelPairing()
                code = ""
            },
            onCancelAdd = {
                client.cancelPairing()
                clearForm()
                page = ConnectPage.DEVICES
            },
        )
        ConnectPage.PLUGINS -> SharedPluginsPage(
            player = player,
            playerState = playerState,
            client = client,
            connectState = connectState,
            onBack = { page = ConnectPage.MAIN },
            onOpenSearch = { source ->
                activePlugin = source
                page = ConnectPage.SEARCH
            },
        )
        ConnectPage.SEARCH -> {
            val source = activePlugin
            if (source == null) {
                page = ConnectPage.PLUGINS
            } else {
                PluginSearchPage(
                    player = player,
                    playerState = playerState,
                    client = client,
                    connectState = connectState,
                    source = source,
                    onBack = {
                        client.endSearch()
                        page = ConnectPage.PLUGINS
                    },
                )
            }
        }
        ConnectPage.TV_PLUGINS -> TvPluginsPage(
            connectState = connectState,
            client = client,
            onBack = { page = ConnectPage.MAIN },
            onOpenSearch = { plugin ->
                activeTvPlugin = plugin
                page = ConnectPage.TV_PLUGIN_SEARCH
            },
        )
        ConnectPage.TV_PLUGIN_SEARCH -> {
            val plugin = activeTvPlugin
            if (plugin == null || !plugin.valid) {
                page = ConnectPage.TV_PLUGINS
            } else {
                TvPluginSearchPage(
                    player = player,
                    playerState = playerState,
                    plugin = plugin,
                    onBack = { page = ConnectPage.TV_PLUGINS },
                )
            }
        }
        ConnectPage.MAIN -> {
            if (connectState.devices.isEmpty()) {
                PairingPage(
                    adding = false,
                    connectState = connectState,
                    nearby = nearby,
                    scanningNearby = scanningNearby,
                    scanRequested = scanRequested,
                    onScanNearby = ::triggerNearbyScan,
                    host = host,
                    onHostChange = { host = it },
                    port = port,
                    onPortChange = { port = it },
                    code = code,
                    onCodeChange = { code = it },
                    link = link,
                    onLinkChange = { link = it },
                    pairingByLink = pairingByLink,
                    onModeChange = { pairingByLink = it },
                    onOpenQr = { page = ConnectPage.QR },
                    onRequestCode = {
                        scope.launch {
                            try {
                                client.requestCode(host, port.toIntOrNull() ?: 0)
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onPickNearby = { src ->
                        scope.launch {
                            try {
                                client.requestCode(src)
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onSubmitCode = {
                        val pin = code
                        code = ""
                        scope.launch {
                            try {
                                client.pairWithCode(pin)
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onSubmitLink = {
                        val inv = link
                        link = ""
                        scope.launch {
                            try {
                                client.pairWithLink(inv)
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onCancelPairing = {
                        client.cancelPairing()
                        code = ""
                    },
                    onCancelAdd = null,
                )
            } else {
                MainConnectionPage(
                    player = player,
                    playerState = playerState,
                    connectState = connectState,
                    onChooseDevice = { page = ConnectPage.DEVICES },
                    onOpenPlugins = { page = ConnectPage.PLUGINS },
                    onOpenTvPlugins = { page = ConnectPage.TV_PLUGINS },
                    onRequestSync = { client.requestPluginSync() },
                    onPull = {
                        scope.launch {
                            try {
                                client.pull()
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onDisconnect = {
                        player.cancelLoad()
                        client.disconnect()
                    },
                    onReconnect = {
                        scope.launch {
                            try {
                                client.connect()
                            } catch (_: Throwable) {
                            }
                        }
                    },
                    onForget = { showForget = true },
                )
            }
        }
    }

    if (showForget) {
        TvConfirmDialog(
            title = "忘记“${connectState.deviceName ?: "当前设备"}”？",
            message = "移除该配对并清空收到的播放队列。",
            confirmText = "忘记",
            destructive = true,
            onConfirm = {
                client.forget()
                showForget = false
            },
            onDismiss = { showForget = false },
        )
    }
}

@Composable
private fun MainConnectionPage(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    connectState: ConnectUiState,
    onChooseDevice: () -> Unit,
    onOpenPlugins: () -> Unit,
    onOpenTvPlugins: () -> Unit,
    onRequestSync: () -> Unit,
    onPull: () -> Unit,
    onDisconnect: () -> Unit,
    onReconnect: () -> Unit,
    onForget: () -> Unit,
) {
    val firstRowFocus = remember { FocusRequester() }
    RequestInitialFocus(firstRowFocus, Unit)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 56.dp, vertical = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(56.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(
            modifier = Modifier.width(340.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text("Sonara Connect", color = SonaraColors.TextPrimary, fontSize = 36.sp, fontWeight = FontWeight.Bold)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Rounded.Devices, null, tint = SonaraColors.Accent, modifier = Modifier.size(20.dp))
                Text(connectState.deviceName ?: "连接设备", color = SonaraColors.TextPrimary, fontSize = 18.sp)
            }
            Text(connectState.status, color = SonaraColors.TextSecondary, fontSize = 14.sp)
            Text(
                "手机仅发送插件和登录状态，电视本机直接获取在线音源与歌词。断开连接后将自动删除已同步插件和登录状态。",
                color = SonaraColors.TextMuted,
                fontSize = 13.sp,
            )
            if (connectState.syncProgressText != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(connectState.syncProgressText, color = SonaraColors.Accent, fontSize = 13.sp)
                }
            }
            if (playerState.loadingTitle != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(playerState.loadingStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                TvActionButton(text = "取消", onClick = { player.cancelLoad() })
            } else if (connectState.isBusy) {
                SmallSpinner()
            }
        }

        SettingsPanel(modifier = Modifier.width(480.dp)) {
            TvRow(
                title = "选择设备",
                modifier = Modifier.focusRequester(firstRowFocus),
                leadingIcon = Icons.Rounded.Devices,
                showChevron = true,
                enabled = !connectState.isBusy,
                onClick = onChooseDevice,
            )
            PanelHeader("在线音源", topPadding = 14.dp)
            if (connectState.installedPlugins.isNotEmpty()) {
                TvRow(
                    title = "前往发现",
                    leadingIcon = Icons.Rounded.Explore,
                    trailingText = "专辑与歌单",
                    showChevron = true,
                    onClick = { player.selectTab(TVTab.DISCOVER) },
                )
                TvRow(
                    title = "电视插件",
                    leadingIcon = Icons.Rounded.Extension,
                    trailingText = "${connectState.installedPlugins.size} 个 · 断开自动清除",
                    showChevron = true,
                    onClick = onOpenTvPlugins,
                )
            } else if (connectState.isConnected && connectState.syncProgressText == null) {
                TvRow(
                    title = "同步手机插件",
                    leadingIcon = Icons.Rounded.Extension,
                    trailingText = "含登录状态",
                    showChevron = true,
                    onClick = onRequestSync,
                )
            }
            if (connectState.isConnected) {
                TvRow(title = "断开连接", enabled = !connectState.isBusy, onClick = onDisconnect)
            } else {
                TvRow(title = "重新连接", enabled = !connectState.isBusy, onClick = onReconnect)
            }
            Spacer(Modifier.height(12.dp))
            TvRow(title = "忘记这台设备", destructive = true, enabled = !connectState.isBusy, onClick = onForget)
        }
    }
}

@Composable
private fun DeviceListPage(
    connectState: ConnectUiState,
    onBack: () -> Unit,
    onAdd: () -> Unit,
    onSelect: (String) -> Unit,
) {
    val addFocus = remember { FocusRequester() }
    RequestInitialFocus(addFocus, Unit)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 56.dp, vertical = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(52.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(320.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            TvActionButton(text = "返回", leadingIcon = Icons.Rounded.ArrowBack, onClick = onBack)
            Text("选择设备", color = SonaraColors.TextPrimary, fontSize = 36.sp, fontWeight = FontWeight.Bold)
            Text("选择一台已配对的手机或电脑，或添加新设备。", color = SonaraColors.TextSecondary, fontSize = 15.sp)
            Text(connectState.status, color = SonaraColors.TextMuted, fontSize = 13.sp)
            if (connectState.isBusy) SmallSpinner()
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                item {
                    TvRow(
                        title = "添加设备",
                        modifier = Modifier.focusRequester(addFocus),
                        leadingIcon = Icons.Rounded.AddCircle,
                        enabled = !connectState.isBusy,
                        onClick = onAdd,
                    )
                }
                item { PanelHeader("已配对的设备") }
                items(connectState.devices, key = { it.id }) { dev ->
                    TvRow(
                        title = dev.name,
                        subtitle = dev.address,
                        selected = dev.id == connectState.activeDeviceId,
                        enabled = !connectState.isBusy,
                        onClick = { onSelect(dev.id) },
                    )
                }
            }
        }
    }
}

@Composable
private fun PairingPage(
    adding: Boolean,
    connectState: ConnectUiState,
    nearby: List<com.sw1m813.sonara.tv.connect.NearbySource>,
    scanningNearby: Boolean,
    scanRequested: Boolean,
    onScanNearby: () -> Unit,
    host: String,
    onHostChange: (String) -> Unit,
    port: String,
    onPortChange: (String) -> Unit,
    code: String,
    onCodeChange: (String) -> Unit,
    link: String,
    onLinkChange: (String) -> Unit,
    pairingByLink: Boolean,
    onModeChange: (Boolean) -> Unit,
    onOpenQr: () -> Unit,
    onRequestCode: () -> Unit,
    onPickNearby: (com.sw1m813.sonara.tv.connect.NearbySource) -> Unit,
    onSubmitCode: () -> Unit,
    onSubmitLink: () -> Unit,
    onCancelPairing: () -> Unit,
    onCancelAdd: (() -> Unit)?,
) {
    val pairingFocus = remember { FocusRequester() }
    RequestInitialFocus(pairingFocus, connectState.awaitingCode)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(340.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(
                if (adding) "添加设备" else "Sonara Connect",
                color = SonaraColors.TextPrimary,
                fontSize = 34.sp,
                fontWeight = FontWeight.Bold,
            )
            if (connectState.awaitingCode) {
                connectState.pairingDeviceName?.let {
                    Text(it, color = SonaraColors.TextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                }
            } else {
                Text(
                    "在同一局域网内打开 Sonara Connect。扫码、选择附近设备、输入地址或粘贴配对链接。",
                    color = SonaraColors.TextSecondary,
                    fontSize = 14.sp,
                )
            }
            Text(connectState.status, color = SonaraColors.TextMuted, fontSize = 13.sp)
            if (connectState.fingerprint.isNotEmpty()) {
                Text(
                    "设备指纹  ${connectState.fingerprint}",
                    color = SonaraColors.Accent,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.sp,
                )
            }
            if (connectState.isBusy) SmallSpinner()
            if (onCancelAdd != null) {
                TvActionButton(text = "取消添加", onClick = onCancelAdd)
            }
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (connectState.awaitingCode) {
                    item { PanelHeader("来源设备上显示的 6 位配对码", topPadding = 0.dp) }
                    item {
                        TvTextField(
                            value = code,
                            onValueChange = onCodeChange,
                            label = "配对码",
                            modifier = Modifier.focusRequester(pairingFocus),
                            keyboardType = KeyboardType.Number,
                            showKeypad = true,
                            onDone = { if (ConnectInvitation.validCode(code)) onSubmitCode() },
                        )
                    }
                    item {
                        TvActionButton(
                            text = "确认配对",
                            prominent = true,
                            enabled = !connectState.isBusy && ConnectInvitation.validCode(code),
                            onClick = onSubmitCode,
                        )
                    }
                    item {
                        TvRow(title = "重新输入地址", enabled = !connectState.isBusy, onClick = onCancelPairing)
                    }
                } else {
                    item {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            TvRow(
                                title = "扫码连接",
                                modifier = Modifier
                                    .weight(1f)
                                    .focusRequester(pairingFocus),
                                leadingIcon = Icons.Rounded.QrCodeScanner,
                                showChevron = true,
                                enabled = !connectState.isBusy,
                                onClick = onOpenQr,
                            )
                            TvRow(
                                title = "搜索附近设备",
                                subtitle = when {
                                    scanningNearby -> "正在搜索…"
                                    nearby.isNotEmpty() -> "已发现 ${nearby.size} 台"
                                    else -> null
                                },
                                modifier = Modifier.weight(1f),
                                leadingIcon = Icons.Rounded.Radar,
                                enabled = !connectState.isBusy,
                                onClick = onScanNearby,
                            )
                        }
                    }
                    if (scanRequested || nearby.isNotEmpty()) {
                        item { PanelHeader("附近设备", topPadding = 4.dp) }
                        if (nearby.isNotEmpty()) {
                            items(nearby, key = { it.id }) { src ->
                                val addr = if (src.host.contains(':')) "[${src.host}]" else src.host
                                TvRow(
                                    title = src.name,
                                    subtitle = "$addr:${src.port}",
                                    enabled = !connectState.isBusy,
                                    onClick = { onPickNearby(src) },
                                )
                            }
                        } else if (scanningNearby) {
                            item {
                                Row(
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    SmallSpinner(Modifier.size(16.dp))
                                    Text(
                                        "正在搜索局域网内的 Sonara 设备…",
                                        color = SonaraColors.TextSecondary,
                                        fontSize = 13.sp,
                                    )
                                }
                            }
                        } else {
                            item {
                                Text(
                                    "暂未发现附近设备，请确认来源设备已开启 Connect 且在同一局域网。",
                                    color = SonaraColors.TextMuted,
                                    fontSize = 13.sp,
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                                )
                            }
                        }
                    }
                    item {
                        ConnectedCapsule(
                            height = 42.dp,
                            contentPadding = 3.dp,
                            modifier = Modifier.padding(vertical = 4.dp),
                        ) {
                            CapsuleSegmentButton(
                                label = "设备地址",
                                selected = !pairingByLink,
                                horizontalPadding = 20.dp,
                                onClick = { onModeChange(false) },
                            )
                            CapsuleSegmentButton(
                                label = "配对链接",
                                selected = pairingByLink,
                                horizontalPadding = 20.dp,
                                onClick = { onModeChange(true) },
                            )
                        }
                    }
                    if (pairingByLink) {
                        item { PanelHeader("粘贴完整的 ypmconnect 链接") }
                        item {
                            TvTextField(
                                value = link,
                                onValueChange = onLinkChange,
                                label = "ypmconnect://v1?...",
                                keyboardType = KeyboardType.Uri,
                                onDone = { if (link.isNotBlank()) onSubmitLink() },
                            )
                        }
                        item {
                            TvActionButton(
                                text = "连接并配对",
                                prominent = true,
                                enabled = !connectState.isBusy && link.isNotBlank(),
                                onClick = onSubmitLink,
                            )
                        }
                    } else {
                        item { PanelHeader("局域网地址和端口") }
                        item {
                            TvTextField(
                                value = host,
                                onValueChange = onHostChange,
                                label = "IP 地址或主机名.local",
                                keyboardType = KeyboardType.Uri,
                                showKeypad = true,
                            )
                        }
                        item {
                            TvTextField(
                                value = port,
                                onValueChange = onPortChange,
                                label = "端口",
                                keyboardType = KeyboardType.Number,
                                showKeypad = true,
                            )
                        }
                        item {
                            TvActionButton(
                                text = "获取配对码",
                                prominent = true,
                                enabled = !connectState.isBusy && host.isNotBlank() && port.toIntOrNull() != null,
                                onClick = onRequestCode,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SharedPluginsPage(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    client: ConnectClient,
    connectState: ConnectUiState,
    onBack: () -> Unit,
    onOpenSearch: (PluginRow) -> Unit,
) {
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) {
        if (connectState.pluginSources.isEmpty()) client.listPlugins() else client.endSearch()
    }
    val busy = connectState.catalogBusy || playerState.loadingTitle != null
    val firstSearchableId = connectState.pluginSources.firstOrNull { it.searchable }?.id
    val pluginFocus = remember { FocusRequester() }
    RequestInitialFocus(pluginFocus, firstSearchableId != null)

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(340.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            TvActionButton(text = "返回", leadingIcon = Icons.Rounded.ArrowBack, onClick = onBack)
            Text("共享插件", color = SonaraColors.TextPrimary, fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Text(connectState.deviceName ?: "来源设备", color = SonaraColors.TextPrimary, fontSize = 16.sp)
            Text(
                "插件歌曲可由电视直接加载音频地址，其余音频由来源设备解码后接力。已开启的房间校正会在电视上生效。",
                color = SonaraColors.TextSecondary,
                fontSize = 13.sp,
            )
            if (connectState.syncProgressText != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(connectState.syncProgressText, color = SonaraColors.Accent, fontSize = 13.sp)
                }
            }
            if (playerState.loadingTitle != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(playerState.loadingStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                TvActionButton(text = "取消", onClick = { player.cancelLoad() })
            } else if (connectState.catalogBusy) {
                SmallSpinner()
            } else if (connectState.catalogStatus.isNotEmpty()) {
                Text(connectState.catalogStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
            }
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                item { PanelHeader("可用插件", topPadding = 0.dp) }
                items(connectState.pluginSources, key = { it.id }) { source ->
                    if (source.searchable) {
                        TvRow(
                            title = source.title,
                            modifier = if (source.id == firstSearchableId) Modifier.focusRequester(pluginFocus) else Modifier,
                            leadingIcon = Icons.Rounded.Search,
                            showChevron = true,
                            enabled = !busy,
                            onClick = { onOpenSearch(source) },
                        )
                    } else {
                        TvRow(
                            title = source.title,
                            trailingText = "请在来源设备选歌",
                            enabled = false,
                            onClick = {},
                        )
                    }
                }
                item { Spacer(Modifier.height(10.dp)) }
                item {
                    TvRow(
                        title = "刷新插件",
                        modifier = if (firstSearchableId == null) Modifier.focusRequester(pluginFocus) else Modifier,
                        leadingIcon = Icons.Rounded.Refresh,
                        enabled = !busy,
                        onClick = { client.listPlugins() },
                    )
                }
                item {
                    TvRow(
                        title = "接力播放队列",
                        leadingIcon = Icons.Rounded.PlayCircle,
                        enabled = !busy,
                        onClick = {
                            scope.launch {
                                try {
                                    client.pull()
                                } catch (_: Throwable) {
                                }
                            }
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun PluginSearchPage(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    client: ConnectClient,
    connectState: ConnectUiState,
    source: PluginRow,
    onBack: () -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val searchFocus = remember { FocusRequester() }
    RequestInitialFocus(searchFocus, Unit)
    val busy = connectState.catalogBusy || playerState.loadingTitle != null
    fun doSearch() {
        if (!busy && query.isNotBlank()) client.search(source.id, query)
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(340.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            TvActionButton(text = "返回", leadingIcon = Icons.Rounded.ArrowBack, onClick = onBack)
            Text(source.title, color = SonaraColors.TextPrimary, fontSize = 30.sp, fontWeight = FontWeight.Bold, maxLines = 2)
            TvTextField(
                value = query,
                onValueChange = { query = it },
                label = "歌曲或歌手",
                modifier = Modifier.focusRequester(searchFocus),
                onDone = { doSearch() },
            )
            TvActionButton(
                text = "搜索",
                leadingIcon = Icons.Rounded.Search,
                prominent = true,
                enabled = !busy && query.isNotBlank(),
                onClick = { doSearch() },
            )
            if (connectState.syncProgressText != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(connectState.syncProgressText, color = SonaraColors.Accent, fontSize = 13.sp)
                }
            }
            if (playerState.loadingTitle != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(playerState.loadingStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                TvActionButton(text = "取消", onClick = { player.cancelLoad() })
            } else if (connectState.catalogBusy) {
                SmallSpinner()
            } else if (connectState.catalogStatus.isNotEmpty()) {
                Text(connectState.catalogStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
            }
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            PanelHeader("搜索结果", topPadding = 0.dp)
            if (connectState.pluginSongs.isEmpty() && !busy) {
                Text(
                    text = connectState.catalogStatus.ifEmpty { "输入歌名或歌手名开始搜索" },
                    color = SonaraColors.TextSecondary,
                    modifier = Modifier.padding(16.dp),
                )
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    items(connectState.pluginSongs, key = { it.id }) { song ->
                        TvRow(
                            title = song.title,
                            subtitle = song.artist.ifEmpty { null },
                            leadingIcon = Icons.Rounded.PlayArrow,
                            enabled = !busy,
                            onClick = { client.playSharedSong(song.id) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TvPluginsPage(
    connectState: ConnectUiState,
    client: ConnectClient,
    onBack: () -> Unit,
    onOpenSearch: (TvPlugin) -> Unit,
) {
    val firstFocus = remember { FocusRequester() }
    RequestInitialFocus(firstFocus, connectState.installedPlugins.isNotEmpty())

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(340.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            TvActionButton(text = "返回", leadingIcon = Icons.Rounded.ArrowBack, onClick = onBack)
            Text("电视插件", color = SonaraColors.TextPrimary, fontSize = 34.sp, fontWeight = FontWeight.Bold)
            Text(
                "手机同步的插件与登录状态直接在电视本机运行，可直接解析在线音源和逐字歌词，无需经手机中转。",
                color = SonaraColors.TextSecondary,
                fontSize = 13.sp,
            )
            if (connectState.status.isNotEmpty()) {
                Text(connectState.status, color = SonaraColors.TextMuted, fontSize = 12.sp)
            }
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                item { PanelHeader("已同步 / 已安装插件", topPadding = 0.dp) }
                if (connectState.installedPlugins.isEmpty()) {
                    item {
                        Text(
                            text = "尚未收到插件。请在手机 Sonara 的「连接」页面发送插件与登录状态。断开连接后会自动清除。",
                            color = SonaraColors.TextSecondary,
                            modifier = Modifier.padding(16.dp),
                        )
                    }
                } else {
                    items(connectState.installedPlugins, key = { it.id }) { plugin ->
                        val badge = if (plugin.hasLoginState) "已同步登录 · 断开自动清除" else "本次会话 · 断开自动清除"
                        TvRow(
                            title = "${plugin.name} · ${plugin.version}",
                            modifier = if (plugin === connectState.installedPlugins.first()) Modifier.focusRequester(firstFocus) else Modifier,
                            subtitle = badge,
                            leadingIcon = Icons.Rounded.Extension,
                            showChevron = true,
                            onClick = { onOpenSearch(plugin) },
                        )
                        TvRow(
                            title = "移除 ${plugin.name}",
                            destructive = true,
                            onClick = { client.removePlugin(plugin) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun TvPluginSearchPage(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    plugin: TvPlugin,
    onBack: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<TvPluginSong>>(emptyList()) }
    val searchFocus = remember { FocusRequester() }
    RequestInitialFocus(searchFocus, Unit)
    val busy = searching || playerState.loadingTitle != null

    fun doSearch() {
        if (busy || query.isBlank()) return
        searching = true
        status = "正在搜索…"
        scope.launch {
            try {
                val found = plugin.search(query.trim())
                results = found
                status = if (found.isEmpty()) "未找到相关歌曲" else "找到 ${found.size} 首歌曲"
            } catch (t: Throwable) {
                status = t.message ?: "搜索失败"
            } finally {
                searching = false
            }
        }
    }

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 28.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.width(340.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            TvActionButton(text = "返回", leadingIcon = Icons.Rounded.ArrowBack, onClick = onBack)
            Text(plugin.name, color = SonaraColors.TextPrimary, fontSize = 30.sp, fontWeight = FontWeight.Bold, maxLines = 2)
            Text(
                if (plugin.sessionOnly && plugin.hasLoginState) "已使用手机同步的登录状态直连音源" else "电视本机直连音源",
                color = SonaraColors.Accent.copy(alpha = 0.85f),
                fontSize = 12.sp,
            )
            TvTextField(
                value = query,
                onValueChange = { query = it },
                label = "歌曲或歌手",
                modifier = Modifier.focusRequester(searchFocus),
                onDone = { doSearch() },
            )
            TvActionButton(
                text = "搜索",
                leadingIcon = Icons.Rounded.Search,
                prominent = true,
                enabled = !busy && query.isNotBlank(),
                onClick = { doSearch() },
            )
            if (playerState.loadingTitle != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SmallSpinner()
                    Text(playerState.loadingStatus, color = SonaraColors.TextSecondary, fontSize = 13.sp)
                }
                TvActionButton(text = "取消", onClick = { player.cancelLoad() })
            } else if (searching) {
                SmallSpinner()
            } else if (status.isNotEmpty()) {
                Text(status, color = SonaraColors.TextSecondary, fontSize = 13.sp)
            }
        }

        SettingsPanel(modifier = Modifier.weight(1f).fillMaxHeight()) {
            PanelHeader("直连搜索结果", topPadding = 0.dp)
            if (results.isEmpty() && !busy) {
                Text(
                    text = status.ifEmpty { "输入歌名或歌手名开始搜索" },
                    color = SonaraColors.TextSecondary,
                    modifier = Modifier.padding(16.dp),
                )
            } else {
                LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    items(results, key = { it.id }) { song ->
                        TvRow(
                            title = song.title,
                            subtitle = song.artist.ifEmpty { null },
                            leadingIcon = Icons.Rounded.PlayArrow,
                            enabled = !busy,
                            onClick = { player.playPluginSong(plugin, song) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun TvTextField(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    keyboardType: KeyboardType = KeyboardType.Text,
    secret: Boolean = false,
    showKeypad: Boolean = false,
    onDone: (() -> Unit)? = null,
) {
    var focused by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 2.dp, vertical = 1.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) SonaraColors.FocusedRowFill else Color(0x14FFFFFF))
            .border(
                width = if (focused) 1.75.dp else 1.dp,
                color = if (focused) SonaraColors.FocusedSegmentBorder else Color(0x44FFFFFF),
                shape = RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable { editing = true }
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = label,
                    color = if (focused) SonaraColors.TextPrimary else SonaraColors.TextSecondary,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val shown = when {
                    value.isEmpty() -> "按确认键输入"
                    secret -> "•".repeat(value.length.coerceAtMost(24))
                    else -> value
                }
                Text(
                    text = shown,
                    color = if (value.isEmpty()) SonaraColors.TextMuted else SonaraColors.TextPrimary,
                    fontSize = 16.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Icon(
                imageVector = Icons.Rounded.Edit,
                contentDescription = "编辑",
                tint = if (focused) Color.White else SonaraColors.TextSecondary,
                modifier = Modifier.size(18.dp),
            )
        }
    }

    if (editing) {
        TvInputDialog(
            title = label,
            initialValue = value,
            keyboardType = keyboardType,
            showKeypad = showKeypad,
            onConfirm = { text ->
                onValueChange(text)
                editing = false
                if (text.isNotBlank()) onDone?.invoke()
            },
            onDismiss = { editing = false },
        )
    }
}

@Composable
private fun TvKeypadKey(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        modifier = modifier
            .height(46.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) SonaraColors.FocusedRowFill else Color(0x22FFFFFF))
            .border(
                width = if (focused) 1.75.dp else 1.dp,
                color = if (focused) SonaraColors.FocusedSegmentBorder else Color(0x2EFFFFFF),
                shape = RoundedCornerShape(10.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .tvClickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = if (focused) Color.White else SonaraColors.TextPrimary,
            fontSize = 18.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = FontFamily.Monospace,
        )
    }
}

@Composable
private fun TvInputDialog(
    title: String,
    initialValue: String,
    keyboardType: KeyboardType,
    showKeypad: Boolean,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var draft by remember { mutableStateOf(initialValue) }
    var editRef by remember { mutableStateOf<EditText?>(null) }
    val firstKeyFocus = remember { FocusRequester() }
    val context = LocalContext.current

    fun openSystemKeyboard() {
        val ed = editRef ?: return
        ed.requestFocus()
        ed.setSelection(ed.text.length)
        ed.post {
            ed.requestFocus()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showSoftInput(ed, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        val dialogWindow = (LocalView.current.parent as? DialogWindowProvider)?.window
        LaunchedEffect(dialogWindow, showKeypad) {
            dialogWindow?.setSoftInputMode(
                if (showKeypad) {
                    WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN
                } else {
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE or
                        WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN
                },
            )
            if (!showKeypad) {
                delay(150L)
                openSystemKeyboard()
            }
        }
        if (showKeypad) {
            RequestInitialFocus(firstKeyFocus, Unit)
        }

        Column(
            modifier = Modifier
                .width(640.dp)
                .clip(RoundedCornerShape(24.dp))
                .background(Color(0xF2151B26))
                .border(1.dp, Color(0x38FFFFFF), RoundedCornerShape(24.dp))
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown || editRef?.hasFocus() == true) {
                        return@onPreviewKeyEvent false
                    }
                    val native = event.nativeKeyEvent
                    val keyCode = native.keyCode
                    if (keyCode == KeyEvent.KEYCODE_DEL) {
                        if (draft.isNotEmpty()) draft = draft.dropLast(1)
                        return@onPreviewKeyEvent true
                    }
                    val ch = native.unicodeChar
                    if (ch in 32..126) {
                        val c = ch.toChar()
                        val allowed = keyboardType != KeyboardType.Number || c in '0'..'9'
                        if (allowed) {
                            draft += c
                            return@onPreviewKeyEvent true
                        }
                    }
                    false
                }
                .padding(horizontal = 28.dp, vertical = 24.dp),
        ) {
            Text(
                text = title,
                color = SonaraColors.TextPrimary,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(bottom = 14.dp),
            )
            AndroidView(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(56.dp),
                factory = { ctx ->
                    val density = ctx.resources.displayMetrics.density
                    EditText(ctx).apply {
                        setSingleLine(true)
                        imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_NO_EXTRACT_UI
                        inputType = when (keyboardType) {
                            KeyboardType.Number -> InputType.TYPE_CLASS_NUMBER
                            KeyboardType.Uri -> InputType.TYPE_CLASS_TEXT or
                                InputType.TYPE_TEXT_VARIATION_URI or
                                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                            else -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                        }
                        hint = title
                        setHintTextColor(0xFF8A96AA.toInt())
                        setTextColor(0xFFF8FAFC.toInt())
                        setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
                        background = GradientDrawable().apply {
                            setColor(0x24FFFFFF)
                            cornerRadius = 12f * density
                            setStroke((1.5f * density).toInt(), 0xBDFFFFFF.toInt())
                        }
                        val hPad = (16f * density).toInt()
                        val vPad = (12f * density).toInt()
                        setPadding(hPad, vPad, hPad, vPad)
                        setText(initialValue)
                        setSelection(initialValue.length)
                        addTextChangedListener(object : TextWatcher {
                            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                            override fun afterTextChanged(s: Editable?) {
                                val next = s?.toString().orEmpty()
                                if (next != draft) draft = next
                            }
                        })
                        setOnEditorActionListener { _, actionId, event ->
                            if (actionId == EditorInfo.IME_ACTION_DONE ||
                                (event?.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_DOWN)
                            ) {
                                onConfirm(draft)
                                true
                            } else {
                                false
                            }
                        }
                        isFocusable = true
                        isFocusableInTouchMode = true
                        editRef = this
                    }
                },
                update = { view ->
                    if (view.text.toString() != draft) {
                        view.setText(draft)
                        view.setSelection(draft.length)
                    }
                },
            )

            if (showKeypad) {
                Spacer(Modifier.height(14.dp))
                val rows = if (keyboardType == KeyboardType.Number) {
                    listOf(
                        listOf("1", "2", "3", "4", "5"),
                        listOf("6", "7", "8", "9", "0"),
                    )
                } else {
                    listOf(
                        listOf("1", "2", "3", "4", "5", "6"),
                        listOf("7", "8", "9", "0", ".", ":"),
                    )
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    rows.forEachIndexed { rIdx, rowKeys ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            rowKeys.forEachIndexed { cIdx, keyLabel ->
                                TvKeypadKey(
                                    label = keyLabel,
                                    modifier = Modifier
                                        .weight(1f)
                                        .then(
                                            if (rIdx == 0 && cIdx == 0) Modifier.focusRequester(firstKeyFocus)
                                            else Modifier,
                                        ),
                                    onClick = { draft += keyLabel },
                                )
                            }
                        }
                    }
                }
            }

            Spacer(Modifier.height(16.dp))
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TvActionButton(
                    text = "确定",
                    prominent = true,
                    onClick = { onConfirm(draft) },
                )
                TvActionButton(
                    text = "退格",
                    onClick = { if (draft.isNotEmpty()) draft = draft.dropLast(1) },
                )
                TvActionButton(
                    text = "清空",
                    onClick = { draft = "" },
                )
                if (showKeypad) {
                    TvActionButton(
                        text = "系统键盘",
                        onClick = { openSystemKeyboard() },
                    )
                }
                TvActionButton(
                    text = "取消",
                    onClick = onDismiss,
                )
            }
        }
    }
}
