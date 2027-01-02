// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Album
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sw1m813.sonara.tv.connect.ConnectUiState
import com.sw1m813.sonara.tv.player.TVPlayer
import com.sw1m813.sonara.tv.player.TVPlayerUiState
import com.sw1m813.sonara.tv.plugin.TvDiscoverData
import com.sw1m813.sonara.tv.plugin.TvPlugin
import com.sw1m813.sonara.tv.plugin.TvPluginAlbum
import com.sw1m813.sonara.tv.plugin.TvPluginPlaylist
import com.sw1m813.sonara.tv.plugin.TvPluginSong
import kotlinx.coroutines.launch

private enum class DiscoverCategory(val label: String) {
    PLAYLISTS("歌单"),
    ALBUMS("专辑"),
    SEARCH("搜索"),
}

private sealed class DiscoverDetail {
    data class Album(val item: TvPluginAlbum) : DiscoverDetail()
    data class Playlist(val item: TvPluginPlaylist) : DiscoverDetail()
}

@Composable
fun DiscoverScreen(
    player: TVPlayer,
    playerState: TVPlayerUiState,
    connectState: ConnectUiState,
) {
    val activePlugins = remember(connectState.installedPlugins) {
        connectState.installedPlugins.filter { it.valid }
    }
    var selectedPluginId by remember { mutableStateOf(activePlugins.firstOrNull()?.id) }
    val plugin = activePlugins.firstOrNull { it.id == selectedPluginId } ?: activePlugins.firstOrNull()

    if (plugin == null) {
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Text("尚未同步在线音源插件", color = SonaraColors.TextSecondary, fontSize = 18.sp)
        }
        return
    }

    var category by remember(plugin.id) { mutableStateOf(DiscoverCategory.PLAYLISTS) }
    var detail by remember(plugin.id) { mutableStateOf<DiscoverDetail?>(null) }

    var loading by remember(plugin.id) { mutableStateOf(true) }
    var error by remember(plugin.id) { mutableStateOf<String?>(null) }
    var data by remember(plugin.id) { mutableStateOf(TvDiscoverData()) }
    var reloadNonce by remember(plugin.id) { mutableStateOf(0) }

    LaunchedEffect(plugin.id, reloadNonce) {
        loading = true
        error = null
        try {
            val loaded = plugin.loadDiscover()
            data = loaded
            if (loaded.playlists.isEmpty() && loaded.albums.isNotEmpty()) {
                category = DiscoverCategory.ALBUMS
            }
        } catch (t: Throwable) {
            error = t.message ?: "无法加载发现内容"
        } finally {
            loading = false
        }
    }

    val currentDetail = detail
    if (currentDetail != null) {
        BackHandler { detail = null }
        DiscoverDetailPage(
            plugin = plugin,
            detail = currentDetail,
            player = player,
            playerState = playerState,
            onBack = { detail = null },
        )
        return
    }

    val firstFocus = remember { FocusRequester() }
    RequestInitialFocus(firstFocus, Triple(plugin.id, category, loading))

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        // Header: Plugin identity/switcher on left + connected capsule category switcher on right
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(
                        text = "发现",
                        color = SonaraColors.TextPrimary,
                        fontSize = 32.sp,
                        fontWeight = FontWeight.Bold,
                    )
                    if (activePlugins.size > 1) {
                        ConnectedCapsule(height = 34.dp, contentPadding = 3.dp) {
                            activePlugins.forEachIndexed { idx, p ->
                                if (idx > 0) ConnectedCapsuleDivider(height = 14.dp)
                                CapsuleSegmentButton(
                                    label = p.name,
                                    selected = p.id == plugin.id,
                                    horizontalPadding = 12.dp,
                                    onClick = { selectedPluginId = p.id },
                                )
                            }
                        }
                    }
                }
                Text(
                    text = "${plugin.name} · ${if (plugin.hasLoginState) "已同步登录 · 直连音源" else "电视本机直连"}",
                    color = SonaraColors.TextSecondary,
                    fontSize = 13.sp,
                )
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ConnectedCapsule(height = 40.dp, contentPadding = 3.dp) {
                    DiscoverCategory.entries.forEachIndexed { idx, cat ->
                        if (idx > 0) ConnectedCapsuleDivider(height = 16.dp)
                        val icon = when (cat) {
                            DiscoverCategory.PLAYLISTS -> Icons.AutoMirrored.Rounded.QueueMusic
                            DiscoverCategory.ALBUMS -> Icons.Rounded.Album
                            DiscoverCategory.SEARCH -> Icons.Rounded.Search
                        }
                        CapsuleSegmentButton(
                            label = cat.label,
                            icon = icon,
                            selected = category == cat,
                            horizontalPadding = 16.dp,
                            iconSize = 15.dp,
                            onClick = { category = cat },
                        )
                    }
                }
                TvActionButton(
                    text = "刷新",
                    leadingIcon = Icons.Rounded.Refresh,
                    enabled = !loading,
                    onClick = { reloadNonce++ },
                )
            }
        }

        when (category) {
            DiscoverCategory.PLAYLISTS -> {
                when {
                    loading -> DiscoverLoadingView("正在从在线音源读取歌单…")
                    error != null -> DiscoverEmptyView(error!!, onRetry = { reloadNonce++ })
                    data.playlists.isEmpty() -> DiscoverEmptyView(
                        message = "当前音源未返回推荐或收藏歌单，可以切换到「搜索」查找歌单。",
                        actionText = "去搜索",
                        onRetry = { category = DiscoverCategory.SEARCH },
                    )
                    else -> {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(4),
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(bottom = 24.dp),
                            horizontalArrangement = Arrangement.spacedBy(18.dp),
                            verticalArrangement = Arrangement.spacedBy(18.dp),
                        ) {
                            itemsIndexed(data.playlists, key = { _, p -> p.id }) { idx, pl ->
                                val subtitle = pl.subtitle.ifEmpty {
                                    buildList {
                                        if (pl.owner.isNotEmpty()) add(pl.owner)
                                        if (pl.trackCount > 0) add("${pl.trackCount} 首")
                                    }.joinToString(" · ")
                                }
                                DiscoverCard(
                                    title = pl.name,
                                    subtitle = subtitle.ifEmpty { "在线歌单" },
                                    coverUrl = pl.coverUrl,
                                    fallbackIcon = Icons.AutoMirrored.Rounded.QueueMusic,
                                    modifier = if (idx == 0) Modifier.focusRequester(firstFocus) else Modifier,
                                    onClick = { detail = DiscoverDetail.Playlist(pl) },
                                )
                            }
                        }
                    }
                }
            }
            DiscoverCategory.ALBUMS -> {
                when {
                    loading -> DiscoverLoadingView("正在从在线音源读取专辑…")
                    error != null -> DiscoverEmptyView(error!!, onRetry = { reloadNonce++ })
                    data.albums.isEmpty() -> DiscoverEmptyView(
                        message = "当前音源未返回推荐或收藏专辑，可以切换到「搜索」查找专辑。",
                        actionText = "去搜索",
                        onRetry = { category = DiscoverCategory.SEARCH },
                    )
                    else -> {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(4),
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(bottom = 24.dp),
                            horizontalArrangement = Arrangement.spacedBy(18.dp),
                            verticalArrangement = Arrangement.spacedBy(18.dp),
                        ) {
                            itemsIndexed(data.albums, key = { _, a -> a.id }) { idx, al ->
                                val subtitle = buildList {
                                    if (al.artist.isNotEmpty()) add(al.artist)
                                    if (al.released.isNotEmpty()) add(al.released.take(4))
                                    else if (al.trackCount > 0) add("${al.trackCount} 首")
                                }.joinToString(" · ")
                                DiscoverCard(
                                    title = al.name,
                                    subtitle = subtitle.ifEmpty { "在线专辑" },
                                    coverUrl = al.coverUrl,
                                    fallbackIcon = Icons.Rounded.Album,
                                    modifier = if (idx == 0) Modifier.focusRequester(firstFocus) else Modifier,
                                    onClick = { detail = DiscoverDetail.Album(al) },
                                )
                            }
                        }
                    }
                }
            }
            DiscoverCategory.SEARCH -> {
                DiscoverSearchView(
                    plugin = plugin,
                    player = player,
                    playerState = playerState,
                    initialFocus = firstFocus,
                    onOpenAlbum = { detail = DiscoverDetail.Album(it) },
                    onOpenPlaylist = { detail = DiscoverDetail.Playlist(it) },
                )
            }
        }
    }
}

@Composable
private fun DiscoverCard(
    title: String,
    subtitle: String,
    coverUrl: String?,
    fallbackIcon: ImageVector,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val bitmap = rememberRemoteBitmap(coverUrl, maxPx = 360)
    val shape = RoundedCornerShape(16.dp)
    val borderColor = if (focused) SonaraColors.FocusedSegmentBorder else Color.White.copy(alpha = 0.08f)
    val borderWidth = if (focused) 2.dp else 1.dp
    val bgColor = if (focused) SonaraColors.FocusedSegmentFill else SonaraColors.PanelFlatFill

    Column(
        modifier = modifier
            .clip(shape)
            .background(bgColor)
            .border(borderWidth, borderColor, shape)
            .onFocusChanged { focused = it.isFocused }
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClick,
            )
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .clip(RoundedCornerShape(12.dp))
                .background(Color.White.copy(alpha = 0.07f)),
            contentAlignment = Alignment.Center,
        ) {
            if (bitmap != null) {
                Image(
                    bitmap = bitmap.asImageBitmap(),
                    contentDescription = title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Icon(
                    imageVector = fallbackIcon,
                    contentDescription = null,
                    tint = Color.White.copy(alpha = 0.45f),
                    modifier = Modifier.size(48.dp),
                )
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                color = SonaraColors.TextPrimary,
                fontSize = 15.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                color = SonaraColors.TextSecondary,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun DiscoverDetailPage(
    plugin: TvPlugin,
    detail: DiscoverDetail,
    player: TVPlayer,
    playerState: TVPlayerUiState,
    onBack: () -> Unit,
) {
    var loading by remember(detail) { mutableStateOf(true) }
    var error by remember(detail) { mutableStateOf<String?>(null) }
    var tracks by remember(detail) { mutableStateOf<List<TvPluginSong>>(emptyList()) }
    var loadedTitle by remember(detail) {
        mutableStateOf(
            when (detail) {
                is DiscoverDetail.Album -> detail.item.name
                is DiscoverDetail.Playlist -> detail.item.name
            },
        )
    }
    var loadedSubtitle by remember(detail) {
        mutableStateOf(
            when (detail) {
                is DiscoverDetail.Album -> listOf(detail.item.artist, detail.item.released.take(4))
                    .filter { it.isNotEmpty() }.joinToString(" · ")
                is DiscoverDetail.Playlist -> detail.item.subtitle.ifEmpty { detail.item.owner }
            },
        )
    }
    var loadedCover by remember(detail) {
        mutableStateOf(
            when (detail) {
                is DiscoverDetail.Album -> detail.item.coverUrl
                is DiscoverDetail.Playlist -> detail.item.coverUrl
            },
        )
    }
    val playFocus = remember { FocusRequester() }
    RequestInitialFocus(playFocus, loading)

    LaunchedEffect(plugin.id, detail) {
        loading = true
        error = null
        try {
            when (detail) {
                is DiscoverDetail.Album -> {
                    val (album, list) = plugin.loadAlbumDetail(detail.item.id)
                    if (album != null) {
                        loadedTitle = album.name.ifEmpty { loadedTitle }
                        loadedSubtitle = listOf(album.artist, album.released.take(4))
                            .filter { it.isNotEmpty() }.joinToString(" · ").ifEmpty { loadedSubtitle }
                        loadedCover = album.coverUrl ?: loadedCover
                    }
                    tracks = list
                }
                is DiscoverDetail.Playlist -> {
                    val (pl, list) = plugin.loadPlaylistDetail(detail.item.id)
                    if (pl != null) {
                        loadedTitle = pl.name.ifEmpty { loadedTitle }
                        loadedSubtitle = pl.subtitle.ifEmpty { pl.owner }.ifEmpty { loadedSubtitle }
                        loadedCover = pl.coverUrl ?: loadedCover
                    }
                    tracks = list
                }
            }
        } catch (t: Throwable) {
            error = t.message ?: "无法加载曲目列表"
        } finally {
            loading = false
        }
    }

    val coverBmp = rememberRemoteBitmap(loadedCover, maxPx = 480)
    val isAlbum = detail is DiscoverDetail.Album

    Row(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 52.dp, vertical = 24.dp),
        horizontalArrangement = Arrangement.spacedBy(44.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(
            modifier = Modifier.width(320.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            TvActionButton(
                text = "返回",
                leadingIcon = Icons.AutoMirrored.Rounded.ArrowBack,
                onClick = onBack,
            )
            Box(
                modifier = Modifier
                    .size(168.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color.White.copy(alpha = 0.08f)),
                contentAlignment = Alignment.Center,
            ) {
                if (coverBmp != null) {
                    Image(
                        bitmap = coverBmp.asImageBitmap(),
                        contentDescription = loadedTitle,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(
                        imageVector = if (isAlbum) Icons.Rounded.Album else Icons.AutoMirrored.Rounded.QueueMusic,
                        contentDescription = null,
                        tint = Color.White.copy(alpha = 0.45f),
                        modifier = Modifier.size(56.dp),
                    )
                }
            }
            Text(
                text = loadedTitle,
                color = SonaraColors.TextPrimary,
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (loadedSubtitle.isNotEmpty()) {
                Text(
                    text = loadedSubtitle,
                    color = SonaraColors.TextSecondary,
                    fontSize = 13.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = "${if (isAlbum) "专辑" else "歌单"} · ${tracks.size} 首歌曲",
                color = SonaraColors.TextMuted,
                fontSize = 12.sp,
            )
            Spacer(Modifier.height(2.dp))
            TvActionButton(
                text = "播放全部",
                leadingIcon = Icons.Rounded.PlayArrow,
                prominent = true,
                enabled = tracks.isNotEmpty() && playerState.loadingTitle == null,
                modifier = Modifier.focusRequester(playFocus),
                onClick = { player.playPluginQueue(plugin, tracks, startIndex = 0) },
            )
        }

        SettingsPanel(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
        ) {
            PanelHeader(if (isAlbum) "专辑曲目" else "歌单曲目", topPadding = 0.dp)
            when {
                loading -> DiscoverLoadingView("正在加载曲目…")
                error != null -> DiscoverEmptyView(error!!, onRetry = onBack, actionText = "返回")
                tracks.isEmpty() -> DiscoverEmptyView("暂无可播放曲目", onRetry = onBack, actionText = "返回")
                else -> {
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        itemsIndexed(tracks, key = { idx, t -> "${t.id}_$idx" }) { idx, song ->
                            TvRow(
                                title = song.title,
                                subtitle = song.artist.ifEmpty { null },
                                trailingText = if (song.durationSec > 0.0) {
                                    val total = song.durationSec.toInt()
                                    "%d:%02d".format(total / 60, total % 60)
                                } else {
                                    null
                                },
                                leadingIcon = Icons.Rounded.PlayArrow,
                                enabled = playerState.loadingTitle == null,
                                onClick = { player.playPluginQueue(plugin, tracks, startIndex = idx) },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DiscoverSearchView(
    plugin: TvPlugin,
    player: TVPlayer,
    playerState: TVPlayerUiState,
    initialFocus: FocusRequester,
    onOpenAlbum: (TvPluginAlbum) -> Unit,
    onOpenPlaylist: (TvPluginPlaylist) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf("") }
    var searchKind by remember { mutableStateOf("playlists") }
    var searching by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("输入关键词搜索歌单、专辑或歌曲") }
    var results by remember { mutableStateOf(TvDiscoverData()) }

    fun runSearch() {
        if (searching || query.isBlank()) return
        searching = true
        status = "正在搜索…"
        scope.launch {
            try {
                val res = plugin.searchCatalog(query.trim(), kind = searchKind)
                results = res
                val count = when (searchKind) {
                    "playlists" -> res.playlists.size
                    "albums" -> res.albums.size
                    else -> res.tracks.size
                }
                status = if (count == 0) "未找到相关结果" else "找到 $count 条结果"
            } catch (t: Throwable) {
                status = t.message ?: "搜索失败"
            } finally {
                searching = false
            }
        }
    }

    Row(
        modifier = Modifier.fillMaxSize(),
        horizontalArrangement = Arrangement.spacedBy(32.dp),
    ) {
        Column(
            modifier = Modifier.width(320.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ConnectedCapsule(height = 38.dp, contentPadding = 3.dp) {
                listOf("playlists" to "歌单", "albums" to "专辑", "tracks" to "歌曲").forEachIndexed { idx, (k, label) ->
                    if (idx > 0) ConnectedCapsuleDivider(height = 14.dp)
                    CapsuleSegmentButton(
                        label = label,
                        selected = searchKind == k,
                        horizontalPadding = 14.dp,
                        onClick = { searchKind = k },
                    )
                }
            }
            TvTextField(
                value = query,
                onValueChange = { query = it },
                label = "关键词",
                modifier = Modifier.focusRequester(initialFocus),
                onDone = { runSearch() },
            )
            TvActionButton(
                text = "搜索",
                leadingIcon = Icons.Rounded.Search,
                prominent = true,
                enabled = !searching && query.isNotBlank(),
                onClick = { runSearch() },
            )
            if (searching) {
                SmallSpinner()
            } else {
                Text(status, color = SonaraColors.TextSecondary, fontSize = 13.sp)
            }
        }

        SettingsPanel(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight(),
        ) {
            PanelHeader("搜索结果", topPadding = 0.dp)
            when (searchKind) {
                "playlists" -> LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    itemsIndexed(results.playlists, key = { _, p -> p.id }) { _, pl ->
                        TvRow(
                            title = pl.name,
                            subtitle = pl.subtitle.ifEmpty { pl.owner }.ifEmpty { "在线歌单" },
                            leadingIcon = Icons.AutoMirrored.Rounded.QueueMusic,
                            showChevron = true,
                            onClick = { onOpenPlaylist(pl) },
                        )
                    }
                }
                "albums" -> LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    itemsIndexed(results.albums, key = { _, a -> a.id }) { _, al ->
                        TvRow(
                            title = al.name,
                            subtitle = al.artist.ifEmpty { "在线专辑" },
                            leadingIcon = Icons.Rounded.Album,
                            showChevron = true,
                            onClick = { onOpenAlbum(al) },
                        )
                    }
                }
                else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    itemsIndexed(results.tracks, key = { idx, t -> "${t.id}_$idx" }) { idx, song ->
                        TvRow(
                            title = song.title,
                            subtitle = song.artist.ifEmpty { null },
                            leadingIcon = Icons.Rounded.PlayArrow,
                            enabled = playerState.loadingTitle == null,
                            onClick = { player.playPluginQueue(plugin, results.tracks, startIndex = idx) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun DiscoverLoadingView(message: String) {
    Column(
        modifier = Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
    ) {
        SmallSpinner()
        Text(message, color = SonaraColors.TextSecondary, fontSize = 15.sp)
    }
}

@Composable
private fun DiscoverEmptyView(
    message: String,
    actionText: String = "重试",
    onRetry: () -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
    ) {
        Text(message, color = SonaraColors.TextSecondary, fontSize = 15.sp)
        TvActionButton(text = actionText, onClick = onRetry)
    }
}
