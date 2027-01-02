// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's TVPlayer.swift.

package com.sw1m813.sonara.tv.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.sw1m813.sonara.tv.R
import com.sw1m813.sonara.tv.audio.ListeningRoom
import com.sw1m813.sonara.tv.connect.ConnectClient
import com.sw1m813.sonara.tv.connect.ConnectCommand
import com.sw1m813.sonara.tv.connect.ConnectFailure
import com.sw1m813.sonara.tv.connect.ConnectQueue
import com.sw1m813.sonara.tv.connect.ConnectTrack
import com.sw1m813.sonara.tv.connect.ConnectTransport
import com.sw1m813.sonara.tv.connect.DirectRoute
import com.sw1m813.sonara.tv.connect.RelayAsset
import com.sw1m813.sonara.tv.plugin.TvPlugin
import com.sw1m813.sonara.tv.plugin.TvPluginSong
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.util.UUID
import kotlin.math.max
import kotlin.math.min

enum class TVTab(val title: String) {
    PLAYER("正在播放"),
    DISCOVER("发现"),
    QUEUE("播放队列"),
    CONNECT("连接"),
    SETTINGS("设置"),
}

data class TVPlayerUiState(
    val tab: TVTab = TVTab.PLAYER,
    val alert: String? = null,
    val queue: ConnectQueue? = null,
    val index: Int = 0,
    val position: Double = 0.0,
    val duration: Double = 48.0,
    val playing: Boolean = false,
    val loadingTitle: String? = null,
    val loadingIsDirect: Boolean = false,
    val buffering: Boolean = false,
    val bufferedFraction: Double = 0.0,
    val preloadingIndex: Int? = null,
    val preloadedIndex: Int? = null,
    val artwork: Bitmap? = null,
    val lyrics: List<LyricLine> = emptyList(),
    val repeatOne: Boolean = false,
    val preloadNext: Boolean = true,
    val playNext: Boolean = true,
    val skipSeconds: Int = 10,
    val liquidGlass: Boolean = false,
    val simulateKaraokeLrc: Boolean = true,
    val karaokeGlow: Boolean = true,
    val karaokeWordFloat: Boolean = true,
) {
    val current: ConnectTrack?
        get() = queue?.tracks?.getOrNull(index)

    val title: String
        get() = current?.title ?: "潮汐之后"

    val subtitle: String
        get() {
            val c = current ?: return "Sonara · 试听曲"
            val parts = listOf(c.artist, c.album).filter { it.isNotEmpty() }
            return if (parts.isEmpty()) "Sonara Connect" else parts.joinToString(" · ")
        }

    val loadingStatus: String
        get() = (if (loadingIsDirect) "正在连接" else "正在接收") + "《${loadingTitle.orEmpty()}》"
}

class TVPlayer(context: Context) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("sonara_tv_prefs", Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val room = ListeningRoom(appContext)
    val connect = ConnectClient(appContext)

    private val demoArtwork: Bitmap? = BitmapFactory.decodeResource(appContext.resources, R.drawable.after_the_tide)
    private val demoLyrics: List<LyricLine> = LrcParser.parse(DEMO_LYRICS_YRC, DEMO_LYRICS_TRANSLATION)
    private val coverHttp = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .build()

    private val _state = MutableStateFlow(
        TVPlayerUiState(
            artwork = demoArtwork,
            lyrics = demoLyrics,
            preloadNext = prefs.getBoolean("preloadNext", true),
            playNext = prefs.getBoolean("autoNext", true),
            skipSeconds = prefs.getInt("skipSeconds", 10).takeIf { it in listOf(10, 15, 30) } ?: 10,
            liquidGlass = prefs.getBoolean("liquidGlass", false),
            simulateKaraokeLrc = prefs.getBoolean("simulateKaraokeLrc", true),
            karaokeGlow = prefs.getBoolean("karaokeGlow", true),
            karaokeWordFloat = prefs.getBoolean("karaokeWordFloat", true),
        ),
    )
    val state: StateFlow<TVPlayerUiState> = _state.asStateFlow()

    private var engine: Media3PlayerEngine? = null
    private var activeAsset: RelayAsset? = null
    private var pendingAsset: RelayAsset? = null
    private var pendingDirect: Media3PlayerEngine? = null
    private var pendingTrackId: String? = null
    private var offer: ConnectQueue? = null

    private var standbyAsset: Pair<String, RelayAsset>? = null
    private var standbyDirect: Pair<String, Media3PlayerEngine>? = null
    private var preloadJob: Job? = null
    private var attemptedPreloadId: String? = null
    private var nextCoverJob: Deferred<Bitmap?>? = null

    private var transferJob: Job? = null
    private var clockJob: Job? = null
    private var monitorJob: Job? = null
    private var coverJob: Job? = null
    private var lyricsJob: Job? = null
    private var generation = UUID.randomUUID()
    private var foreground = true
    private var stallSinceMs: Long? = null

    val queueAvailable: Boolean
        get() = _state.value.queue?.tracks?.any { connect.findActivePlugin(it.sourceId) != null } == true

    val nextAvailable: Boolean
        get() {
            val q = _state.value.queue ?: return false
            return queueAvailable && _state.value.index + 1 < q.tracks.size
        }

    init {
        ConnectTransport.cleanupRelayCache(appContext.cacheDir)

        room.onApply = { plan, bypass -> engine?.apply(plan, bypass) }
        room.onRouteChanged = {
            cancelLoad()
            pause()
            releaseEngine()
        }

        connect.onHandoff = { incoming ->
            load(incoming, incoming.index, handoff = true)
        }
        connect.onSourceChange = {
            if (_state.value.queue != null) clearQueue() else cancelLoad()
        }
        connect.onPluginEnd = {
            if (_state.value.queue != null) clearQueue()
            if (_state.value.tab == TVTab.DISCOVER && connect.state.value.installedPlugins.none { it.valid }) {
                selectTab(TVTab.PLAYER)
            }
        }
        connect.onCommand = { command ->
            val st = _state.value
            if (st.queue != null && st.loadingTitle == null) {
                when (command) {
                    ConnectCommand.Pause -> pause()
                    ConnectCommand.Play -> play()
                    ConnectCommand.Toggle -> toggle()
                    ConnectCommand.Next -> next()
                    ConnectCommand.Previous -> previous()
                    is ConnectCommand.Seek -> seek(command.seconds)
                    is ConnectCommand.Select -> select(command.index)
                }
            }
        }

        scope.launch {
            var lastConnected = connect.state.value.isConnected
            connect.state.collect { conn ->
                if (lastConnected && !conn.isConnected) {
                    disconnected()
                }
                if ((!conn.isConnected || conn.installedPlugins.none { it.valid }) &&
                    _state.value.tab == TVTab.DISCOVER
                ) {
                    selectTab(TVTab.PLAYER)
                }
                lastConnected = conn.isConnected
            }
        }
    }

    private fun updateState(transform: (TVPlayerUiState) -> TVPlayerUiState) {
        _state.value = transform(_state.value)
    }

    fun selectTab(tab: TVTab) = updateState { it.copy(tab = tab) }
    fun dismissAlert() = updateState { it.copy(alert = null) }

    fun setRepeatOne(enabled: Boolean) {
        updateState { it.copy(repeatOne = enabled) }
        refreshPreload()
    }

    fun setPreloadNext(enabled: Boolean) {
        prefs.edit().putBoolean("preloadNext", enabled).apply()
        updateState { it.copy(preloadNext = enabled) }
        refreshPreload()
    }

    fun setPlayNext(enabled: Boolean) {
        prefs.edit().putBoolean("autoNext", enabled).apply()
        updateState { it.copy(playNext = enabled) }
    }

    fun setSkipSeconds(seconds: Int) {
        val valid = seconds.takeIf { it in listOf(10, 15, 30) } ?: 10
        prefs.edit().putInt("skipSeconds", valid).apply()
        updateState { it.copy(skipSeconds = valid) }
    }

    fun setLiquidGlass(enabled: Boolean) {
        prefs.edit().putBoolean("liquidGlass", enabled).apply()
        updateState { it.copy(liquidGlass = enabled) }
    }

    fun setSimulateKaraokeLrc(enabled: Boolean) {
        prefs.edit().putBoolean("simulateKaraokeLrc", enabled).apply()
        updateState { it.copy(simulateKaraokeLrc = enabled) }
    }

    fun setKaraokeGlow(enabled: Boolean) {
        prefs.edit().putBoolean("karaokeGlow", enabled).apply()
        updateState { it.copy(karaokeGlow = enabled) }
    }

    fun setKaraokeWordFloat(enabled: Boolean) {
        prefs.edit().putBoolean("karaokeWordFloat", enabled).apply()
        updateState { it.copy(karaokeWordFloat = enabled) }
    }

    fun setForeground(active: Boolean) {
        foreground = active
        if (active) {
            room.startMonitoring()
            room.refresh()
            if (connect.hasPairedDevice && !connect.state.value.isConnected && !connect.state.value.isBusy) {
                scope.launch {
                    runCatching { connect.connect() }
                }
            }
        } else {
            room.stopMonitoring()
            cancelLoad()
            discardPreload()
            pause()
            connect.disconnect()
        }
    }

    fun toggle() {
        if (_state.value.playing) pause() else play()
    }

    fun play() {
        val st = _state.value
        if (st.playing || !foreground || st.loadingTitle != null) return
        if (st.queue != null && engine == null) {
            if (!queueAvailable) {
                updateState { it.copy(alert = "连接已断开，请重新接力队列。") }
                return
            }
            load(st.queue, st.index, handoff = false, resumeAt = st.position)
            return
        }
        val activeEngine = engine ?: run {
            if (st.queue != null) return
            val r = room.state.value
            Media3PlayerEngine.forDemo(appContext, r.plan, r.bypass).also { engine = it }
        }
        val dur = activeEngine.duration
        val startPos = if (st.position >= dur) 0.0 else st.position
        updateState { it.copy(duration = dur, position = startPos) }
        startEngine(activeEngine, startPos)
    }

    private fun startEngine(target: Media3PlayerEngine, startPos: Double) {
        val r = room.state.value
        target.apply(r.plan, r.bypass)
        val token = UUID.randomUUID()
        generation = token
        target.playFrom(startPos) {
            scope.launch {
                if (generation != token || !_state.value.playing) return@launch
                pause()
                updateState { it.copy(position = 0.0) }
                if (_state.value.loadingTitle != null) {
                    publish()
                    return@launch
                }
                if (_state.value.repeatOne) {
                    play()
                } else if (_state.value.playNext && nextAvailable) {
                    next()
                } else {
                    publish()
                }
            }
        }
        stallSinceMs = null
        updateState { it.copy(playing = true, buffering = target.isBuffering) }
        refreshPreload()
        publish()

        clockJob?.cancel()
        clockJob = scope.launch {
            while (isActive) {
                delay(300L)
                val current = engine ?: return@launch
                if (!_state.value.playing) return@launch
                current.streamFailure?.let { err ->
                    failStream(err)
                    return@launch
                }
                val pos = current.position
                val dur = current.duration
                val buf = current.isBuffering
                if (current.isDirect) {
                    val frac = current.bufferedFraction
                    updateState {
                        it.copy(
                            position = pos,
                            duration = if (dur > 0.0) dur else it.duration,
                            buffering = buf,
                            bufferedFraction = frac,
                        )
                    }
                    if (buf) {
                        val now = System.currentTimeMillis()
                        val since = stallSinceMs ?: now.also { stallSinceMs = it }
                        if (now - since > 30_000L) {
                            failStream(ConnectFailure("直连音频长时间无法缓冲，请检查网络或链接是否有效。"))
                            return@launch
                        }
                    } else {
                        stallSinceMs = null
                    }
                    refreshPreload()
                } else {
                    updateState {
                        it.copy(
                            position = pos,
                            duration = if (dur > 0.0) dur else it.duration,
                            buffering = buf,
                        )
                    }
                }
                publish()
            }
        }
    }

    fun pause() {
        val st = _state.value
        if (!st.playing) return
        generation = UUID.randomUUID()
        clockJob?.cancel()
        clockJob = null
        val pos = engine?.let { max(st.position, it.position) } ?: st.position
        engine?.pause()
        stallSinceMs = null
        updateState { it.copy(playing = false, buffering = false, position = pos) }
        publish()
    }

    fun seek(seconds: Double) {
        if (!seconds.isFinite() || _state.value.loadingTitle != null) return
        val resume = _state.value.playing
        pause()
        val clamped = min(max(0.0, _state.value.duration - 0.1), max(0.0, seconds))
        updateState { it.copy(position = clamped) }
        if (resume) play() else publish()
    }

    fun previous() {
        val st = _state.value
        if (st.position > 3.0 || st.index == 0 || !queueAvailable) {
            seek(0.0)
        } else {
            select(st.index - 1)
        }
    }

    fun next() {
        if (nextAvailable) select(_state.value.index + 1)
    }

    fun select(index: Int) {
        val st = _state.value
        val q = st.queue ?: return
        val track = q.tracks.getOrNull(index) ?: return
        if (pendingTrackId == track.id) return
        if (st.index == index) {
            if (st.loadingTitle != null) cancelLoad()
            play()
            selectTab(TVTab.PLAYER)
        } else if (queueAvailable) {
            load(q, index, handoff = false)
        }
    }

    fun useDemo(autoplay: Boolean) {
        clearQueue()
        selectTab(TVTab.PLAYER)
        if (autoplay) play()
    }

    fun clearQueue() {
        cancelLoad()
        pause()
        coverJob?.cancel()
        coverJob = null
        lyricsJob?.cancel()
        lyricsJob = null
        releaseEngine()
        discardPreload()
        monitorJob?.cancel()
        monitorJob = null
        activeAsset?.cancel()
        activeAsset = null
        updateState {
            it.copy(
                bufferedFraction = 0.0,
                queue = null,
                index = 0,
                duration = 48.0,
                position = 0.0,
                artwork = demoArtwork,
                lyrics = demoLyrics,
            )
        }
    }

    fun cancelLoad() {
        transferJob?.cancel()
        transferJob = null
        pendingAsset?.cancel()
        pendingAsset = null
        pendingDirect?.release()
        pendingDirect = null
        pendingTrackId = null
        offer?.let { connect.acknowledge(it, accepted = false, error = "已取消") }
        offer = null
        updateState { it.copy(loadingTitle = null, loadingIsDirect = false) }
    }

    private fun releaseEngine() {
        engine?.release()
        engine = null
    }

    private fun discardPreload() {
        preloadJob?.cancel()
        preloadJob = null
        standbyAsset?.second?.cancel()
        standbyAsset = null
        standbyDirect?.second?.release()
        standbyDirect = null
        nextCoverJob?.cancel()
        nextCoverJob = null
        attemptedPreloadId = null
        updateState {
            if (it.preloadingIndex != null || it.preloadedIndex != null) {
                it.copy(preloadingIndex = null, preloadedIndex = null)
            } else {
                it
            }
        }
    }

    private fun refreshPreload() {
        // TV executes synced plugins directly on demand without pulling audio from the phone.
        if (standbyAsset != null || standbyDirect != null || attemptedPreloadId != null) {
            discardPreload()
        }
    }

    private fun disconnected() {
        cancelLoad()
        discardPreload()
        if (activeAsset != null && activeAsset?.complete != true) {
            failStream(ConnectFailure("连接中断，请重新接力队列。"))
        }
    }

    private fun failStream(error: Throwable) {
        val wasDirect = engine?.isDirect == true
        val trackTitle = _state.value.title
        pause()
        releaseEngine()
        monitorJob?.cancel()
        monitorJob = null
        activeAsset?.cancel()
        activeAsset = null
        discardPreload()
        updateState {
            it.copy(
                bufferedFraction = 0.0,
                alert = if (foreground && it.loadingTitle == null) {
                    "《$trackTitle》${if (wasDirect) "播放中断。" else "接收中断。"}${error.message.orEmpty()}"
                } else {
                    it.alert
                },
            )
        }
    }

    private fun watchAsset(audio: RelayAsset) {
        monitorJob?.cancel()
        val initial = audio.progress
        updateState { it.copy(bufferedFraction = initial.fraction) }
        if (initial.complete) return
        monitorJob = scope.launch {
            while (isActive) {
                delay(100L)
                if (activeAsset !== audio) return@launch
                val p = audio.progress
                p.failure?.let {
                    failStream(it)
                    return@launch
                }
                if (p.fraction != _state.value.bufferedFraction) {
                    updateState { it.copy(bufferedFraction = p.fraction) }
                }
                refreshPreload()
                if (p.complete) return@launch
            }
        }
    }

    private suspend fun waitForAudio(audio: RelayAsset, handoff: ConnectQueue?, resumeAt: Double) {
        while (true) {
            val p = audio.progress
            p.failure?.let { throw it }
            if (p.complete) return
            if (p.pcmChannels != null) {
                val dur = p.totalFrames / 48_000.0
                val seconds = handoff?.startPosition(handoff.age, dur) ?: resumeAt
                if (p.availableFrames / 48_000.0 >= seconds + 1.5) return
            }
            delay(50L)
        }
    }

    fun playPluginSong(plugin: TvPlugin, song: TvPluginSong) {
        playPluginQueue(plugin, listOf(song), startIndex = 0)
    }

    fun playPluginQueue(plugin: TvPlugin, songs: List<TvPluginSong>, startIndex: Int = 0) {
        if (!foreground || songs.isEmpty() || !plugin.valid) return
        val safeIndex = startIndex.coerceIn(0, songs.lastIndex)
        val sessionId = UUID.randomUUID()
        val tracks = songs.map { song ->
            ConnectTrack(
                id = "tvp-" + UUID.randomUUID().toString().lowercase(),
                isLocal = false,
                sourceId = plugin.id,
                trackId = song.id,
                title = song.title,
                artist = song.artist,
                album = song.album,
                duration = song.durationSec,
                streamId = null,
                direct = null,
                hasArtwork = false,
                hasLyrics = true,
                mimeType = "",
                sessionId = sessionId,
                coverUrl = song.coverUrl,
                locallyResolved = true,
            )
        }
        val queue = ConnectQueue(
            tracks = tracks,
            index = safeIndex,
            position = 0.0,
            playing = true,
            id = "tvp-" + UUID.randomUUID().toString().lowercase(),
            sessionId = sessionId,
            omittedPlugins = 0,
            initialAge = 0.0,
        )
        loadLocalPlugin(plugin, tracks[safeIndex], queue, index = safeIndex, handoff = false, resumeAt = 0.0, allowFallback = false)
    }

    private fun load(incoming: ConnectQueue, index: Int, handoff: Boolean, resumeAt: Double = 0.0) {
        if (!foreground) {
            if (handoff) connect.acknowledge(incoming, accepted = false, error = "播放器忙")
            return
        }
        cancelLoad()
        if (!handoff || !_state.value.playing || !incoming.playing) {
            pause()
        }
        offer = if (handoff) incoming else null
        val track = incoming.tracks[index]
        val localPlugin = if (!track.isLocal) {
            connect.findActivePlugin(track.sourceId)
        } else {
            null
        }
        if (localPlugin != null) {
            loadLocalPlugin(localPlugin, track, incoming, index, handoff, resumeAt, allowFallback = false)
            return
        }
        val msg = if (track.isLocal) {
            "电视端不接收手机本地音频，请在手机「连接」中发送在线音源插件。"
        } else {
            "请先在手机端发送「${track.sourceId}」插件到电视，电视端将直接获取在线音源。"
        }
        if (handoff) connect.acknowledge(incoming, accepted = false, error = msg, tier = "L1")
        updateState { it.copy(alert = msg) }
    }

    private fun loadLocalPlugin(
        plugin: TvPlugin,
        track: ConnectTrack,
        incoming: ConnectQueue,
        index: Int,
        handoff: Boolean,
        resumeAt: Double,
        allowFallback: Boolean,
    ) {
        discardPreload()
        attemptedPreloadId = track.id
        pendingTrackId = track.id
        updateState { it.copy(loadingTitle = track.title, loadingIsDirect = true) }

        transferJob = scope.launch {
            var fellBack = false
            val timeoutMs = if (handoff) max(1_000L, ((25.0 - incoming.age) * 1000.0).toLong()) else 25_000L
            try {
                val resolved = withTimeout(timeoutMs) { plugin.resolveStream(track.trackId) }
                if (!foreground) return@launch
                val r = room.state.value
                val localEngine = if (resolved.localFile != null) {
                    Media3PlayerEngine.forFile(appContext, resolved.localFile, track.duration, r.plan, r.bypass)
                } else {
                    Media3PlayerEngine.forDirectUrl(
                        context = appContext,
                        url = resolved.url,
                        durationHint = track.duration,
                        plan = r.plan,
                        bypass = r.bypass,
                        headers = resolved.headers,
                        mimeType = resolved.mimeType,
                    )
                }
                pendingDirect = localEngine
                withTimeout(20_000L) { localEngine.prepare() }
                if (!foreground) return@launch

                val dur = localEngine.duration.takeIf { it > 0.0 } ?: track.duration
                val offset = if (handoff) {
                    incoming.startPosition(incoming.age, dur)
                } else {
                    min(resumeAt, max(0.0, dur - 0.1))
                }
                pause()
                val oldEngine = engine
                val oldAsset = activeAsset
                engine = localEngine
                activeAsset = null
                pendingDirect = null
                attemptedPreloadId = null

                val updatedTrack = track.copy(
                    direct = DirectRoute(resolved.url, resolved.mimeType, dur, resolved.headers),
                    locallyResolved = true,
                )
                val updatedTracks = incoming.tracks.toMutableList().also { it[index] = updatedTrack }
                val updatedQueue = ConnectQueue(
                    tracks = updatedTracks,
                    index = index,
                    position = offset,
                    playing = !handoff || incoming.playing,
                    id = incoming.id,
                    sessionId = incoming.sessionId,
                    omittedPlugins = incoming.omittedPlugins,
                    initialAge = 0.0,
                )

                updateState {
                    it.copy(
                        queue = updatedQueue,
                        index = index,
                        position = offset,
                        duration = dur,
                        bufferedFraction = localEngine.bufferedFraction,
                        tab = TVTab.PLAYER,
                        artwork = null,
                        lyrics = emptyList(),
                    )
                }
                oldEngine?.release()
                oldAsset?.cancel()

                if (!handoff || incoming.playing) {
                    startEngine(localEngine, offset)
                }
                if (handoff) connect.acknowledge(incoming, accepted = true, tier = "L1")
                publish()
                attachCover(updatedTrack, null)
                attachLyrics(updatedTrack, preferredPlugin = plugin)
            } catch (t: Throwable) {
                if (t is CancellationException) return@launch
                pendingDirect?.release()
                pendingDirect = null
                if (allowFallback && (track.direct != null || track.streamId != null)) {
                    fellBack = true
                    transferJob = null
                    pendingTrackId = null
                    val fallbackRoute = track.direct
                    if (fallbackRoute != null) {
                        loadDirect(
                            fallbackRoute.url,
                            track,
                            incoming,
                            index,
                            handoff,
                            resumeAt,
                            fallbackRoute.headers,
                            fallbackRoute.mimeType,
                        )
                    } else {
                        loadRelay(track, incoming, index, handoff, resumeAt)
                    }
                    return@launch
                }
                val msg = (t as? ConnectFailure)?.message ?: "电视插件无法解析该歌曲"
                if (handoff) connect.acknowledge(incoming, accepted = false, error = msg, tier = "L1")
                updateState { it.copy(alert = "无法播放《${track.title}》。$msg") }
            } finally {
                if (!fellBack) {
                    offer = null
                    pendingTrackId = null
                    transferJob = null
                    updateState { it.copy(loadingTitle = null, loadingIsDirect = false) }
                    if (engine?.streamFailure == null && _state.value.current?.id == track.id) {
                        refreshPreload()
                    }
                }
            }
        }
    }

    private fun loadRelay(
        track: ConnectTrack,
        incoming: ConnectQueue,
        index: Int,
        handoff: Boolean,
        resumeAt: Double,
    ) {
        val reuse = !handoff && standbyAsset?.first == track.id && standbyAsset?.second?.failure == null
        val prepared = if (reuse) standbyAsset?.second else null
        val preparedCover = if (reuse) nextCoverJob else null
        if (reuse) {
            standbyAsset = null
            nextCoverJob = null
        }
        discardPreload()
        attemptedPreloadId = track.id
        pendingAsset = prepared
        pendingTrackId = track.id
        updateState { it.copy(loadingTitle = track.title, loadingIsDirect = false) }

        transferJob = scope.launch {
            val timeoutMs = if (handoff) max(1_000L, ((25.0 - incoming.age) * 1000.0).toLong()) else 120_000L
            try {
                val audio = prepared ?: connect.openAudio(track, prefetch = false)
                pendingAsset = audio
                withTimeout(timeoutMs) { waitForAudio(audio, if (handoff) incoming else null, resumeAt) }
                if (!foreground) return@launch

                val p = audio.progress
                val r = room.state.value
                val newEngine = if (p.complete) {
                    val file = p.file ?: throw ConnectFailure("音频文件不可用。")
                    Media3PlayerEngine.forFile(appContext, file, track.duration, r.plan, r.bypass)
                } else {
                    Media3PlayerEngine.forProgressiveWav(appContext, audio, r.plan, r.bypass)
                }
                withTimeout(15_000L) { newEngine.prepare() }

                val dur = newEngine.duration.takeIf { it > 0.0 } ?: track.duration
                val offset = if (handoff) {
                    incoming.startPosition(incoming.age, dur)
                } else {
                    min(resumeAt, max(0.0, dur - 0.1))
                }

                pause()
                val oldEngine = engine
                val oldAsset = activeAsset
                engine = newEngine
                activeAsset = audio
                pendingAsset = null
                attemptedPreloadId = null

                updateState {
                    it.copy(
                        queue = incoming,
                        index = index,
                        position = offset,
                        duration = dur,
                        bufferedFraction = p.fraction,
                        tab = TVTab.PLAYER,
                        artwork = null,
                        lyrics = emptyList(),
                    )
                }
                oldEngine?.release()
                oldAsset?.cancel()

                if (!handoff || incoming.playing) {
                    startEngine(newEngine, offset)
                }
                watchAsset(audio)
                if (handoff) connect.acknowledge(incoming, accepted = true)
                publish()
                attachCover(track, preparedCover)
                attachLyrics(track)
            } catch (t: Throwable) {
                if (t is CancellationException) return@launch
                pendingAsset?.cancel()
                pendingAsset = null
                val msg = (t as? ConnectFailure)?.message ?: "无法接收音频"
                if (handoff) connect.acknowledge(incoming, accepted = false, error = msg)
                updateState { it.copy(alert = "无法接收《${track.title}》。$msg") }
            } finally {
                offer = null
                pendingTrackId = null
                transferJob = null
                updateState { it.copy(loadingTitle = null, loadingIsDirect = false) }
                if (activeAsset?.failure == null && _state.value.current?.id == track.id) {
                    refreshPreload()
                }
            }
        }
    }

    private fun loadDirect(
        url: String,
        track: ConnectTrack,
        incoming: ConnectQueue,
        index: Int,
        handoff: Boolean,
        resumeAt: Double,
        headers: Map<String, String> = emptyMap(),
        mimeType: String = "",
    ) {
        val reuse = !handoff && standbyDirect?.first == track.id && standbyDirect?.second?.streamFailure == null
        val prepared = if (reuse) standbyDirect?.second else null
        val preparedCover = if (reuse) nextCoverJob else null
        if (reuse) {
            standbyDirect = null
            nextCoverJob = null
        }
        discardPreload()
        attemptedPreloadId = track.id
        val r = room.state.value
        val directPlayer = prepared ?: Media3PlayerEngine.forDirectUrl(
            appContext,
            url,
            track.duration,
            r.plan,
            r.bypass,
            headers = headers,
            mimeType = mimeType,
        )
        pendingDirect = directPlayer
        pendingTrackId = track.id
        updateState { it.copy(loadingTitle = track.title, loadingIsDirect = true) }

        transferJob = scope.launch {
            var fellBack = false
            val timeoutMs = if (handoff) max(1_000L, ((25.0 - incoming.age) * 1000.0).toLong()) else 20_000L
            try {
                withTimeout(timeoutMs) { directPlayer.prepare() }
                if (!foreground) return@launch
                val dur = directPlayer.duration
                if (dur <= 0.0) throw ConnectFailure("直连音频没有可用的时长信息，请稍后重试。")
                val offset = if (handoff) {
                    incoming.startPosition(incoming.age, dur)
                } else {
                    min(resumeAt, max(0.0, dur - 0.1))
                }

                pause()
                val oldEngine = engine
                val oldAsset = activeAsset
                engine = directPlayer
                activeAsset = null
                pendingDirect = null
                attemptedPreloadId = null

                updateState {
                    it.copy(
                        queue = incoming,
                        index = index,
                        position = offset,
                        duration = dur,
                        bufferedFraction = directPlayer.bufferedFraction,
                        tab = TVTab.PLAYER,
                        artwork = null,
                        lyrics = emptyList(),
                    )
                }
                oldEngine?.release()
                oldAsset?.cancel()

                if (!handoff || incoming.playing) {
                    startEngine(directPlayer, offset)
                }
                if (handoff) connect.acknowledge(incoming, accepted = true, tier = "L1")
                publish()
                attachCover(track, preparedCover)
                attachLyrics(track)
            } catch (t: Throwable) {
                if (t is CancellationException) return@launch
                pendingDirect?.release()
                pendingDirect = null
                if (track.streamId != null) {
                    fellBack = true
                    transferJob = null
                    pendingTrackId = null
                    loadRelay(track, incoming, index, handoff, resumeAt)
                    return@launch
                }
                val msg = (t as? ConnectFailure)?.message ?: "无法播放直连音频"
                if (handoff) connect.acknowledge(incoming, accepted = false, error = msg, tier = "L1")
                updateState { it.copy(alert = "无法播放《${track.title}》。$msg") }
            } finally {
                if (fellBack) return@launch
                offer = null
                pendingTrackId = null
                transferJob = null
                updateState { it.copy(loadingTitle = null, loadingIsDirect = false) }
                if (engine?.streamFailure == null && _state.value.current?.id == track.id) {
                    refreshPreload()
                }
            }
        }
    }

    private fun attachCover(track: ConnectTrack, promoted: Deferred<Bitmap?>?) {
        coverJob?.cancel()
        val deferred = promoted ?: fetchCoverAsync(track) ?: return
        coverJob = scope.launch {
            val bmp = deferred.await()
            if (_state.value.current?.id == track.id) {
                updateState { it.copy(artwork = bmp) }
            }
        }
    }

    private fun attachLyrics(track: ConnectTrack, preferredPlugin: TvPlugin? = null) {
        lyricsJob?.cancel()
        val plugin = preferredPlugin ?: if (!track.isLocal) connect.findActivePlugin(track.sourceId) else null
        if (plugin == null) {
            updateState { it.copy(lyrics = emptyList()) }
            return
        }
        lyricsJob = scope.launch {
            val raw = if (plugin.valid && track.trackId.isNotEmpty()) {
                plugin.fetchLyrics(track.trackId)
            } else {
                null
            }
            val parsed = withContext(Dispatchers.Default) { LrcParser.parse(raw) }
            if (_state.value.current?.id == track.id) {
                updateState { it.copy(lyrics = parsed) }
            }
        }
    }

    private fun fetchCoverAsync(track: ConnectTrack): Deferred<Bitmap?>? {
        val directCover = track.coverUrl?.takeIf { it.startsWith("https://") || it.startsWith("http://") }
            ?: return null
        return scope.async {
            try {
                val bytes = withContext(Dispatchers.IO) {
                    val req = Request.Builder().url(directCover).build()
                    coverHttp.newCall(req).execute().use { resp ->
                        if (!resp.isSuccessful) null else resp.body?.bytes()
                    }
                } ?: return@async null
                withContext(Dispatchers.Default) { decodeScaledBitmap(bytes, 1280) }
            } catch (_: Throwable) {
                null
            }
        }
    }

    private fun decodeScaledBitmap(bytes: ByteArray, maxPx: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val maxDim = max(bounds.outWidth, bounds.outHeight)
        if (maxDim <= 0) return null
        var sample = 1
        while (maxDim / sample > maxPx * 2) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }

    private fun publish() {
        val st = _state.value
        val q = st.queue ?: return
        connect.publish(
            queue = q,
            index = st.index,
            position = st.position,
            playing = st.playing && !st.buffering,
            duration = engine?.duration ?: st.duration,
        )
    }

    fun release() {
        cancelLoad()
        discardPreload()
        pause()
        releaseEngine()
        activeAsset?.cancel()
        activeAsset = null
        room.stopMonitoring()
        connect.disconnect()
        coverHttp.dispatcher.executorService.shutdown()
        coverHttp.connectionPool.evictAll()
        scope.cancel()
    }

    companion object {
        // Built-in word-by-word demo lyrics for `潮汐之后` showcasing desktop sweep & soft glow.
        private val DEMO_LYRICS_YRC = """
            [0,6000](0,800,0)海(800,900,0)风(1700,800,0)轻(2500,1100,0)轻(3600,900,0)抚(4500,1100,0)过
            [6000,6000](6000,700,0)暮(6700,900,0)色(7600,800,0)渐(8400,1000,0)渐(9400,900,0)沉(10300,1200,0)落
            [12000,6000](12000,900,0)潮(12900,900,0)汐(13800,700,0)退(14500,1000,0)去(15500,800,0)之(16300,1200,0)后
            [18000,6500](18000,800,0)留(18800,800,0)下(19600,900,0)微(20500,1200,0)光(21700,900,0)闪(22600,1400,0)烁
            [24500,6500](24500,900,0)听(25400,800,0)见(26200,1100,0)远(27300,900,0)方(28200,1000,0)回(29200,1300,0)声
            [31000,6500](31000,900,0)穿(31900,800,0)过(32700,1100,0)静(33800,1100,0)谧(34900,900,0)夜(35800,1400,0)空
            [37500,10000](37500,1100,0)让(38600,1100,0)这(39700,1200,0)旋(40900,1400,0)律(42300,1300,0)伴(43600,1400,0)你(45000,1900,0)入(46900,900,0)梦
        """.trimIndent()

        private val DEMO_LYRICS_TRANSLATION = """
            [00:00.00]The sea breeze softly brushes past
            [00:06.00]As twilight slowly settles down
            [00:12.00]After the tide pulls back away
            [00:18.00]A gentle shimmer stays behind
            [00:24.50]Hearing the echoes from afar
            [00:31.00]Drifting across the quiet sky
            [00:37.50]Let this melody carry you to sleep
        """.trimIndent()
    }
}
