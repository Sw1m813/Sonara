// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ConnectClient.swift.

package com.sw1m813.sonara.tv.connect

import android.content.Context
import com.sw1m813.sonara.tv.plugin.TvArchive
import com.sw1m813.sonara.tv.plugin.TvArchiveTransfer
import com.sw1m813.sonara.tv.plugin.TvPlugin
import com.sw1m813.sonara.tv.plugin.TvPluginOffer
import com.sw1m813.sonara.tv.plugin.TvPluginSyncOffer
import com.sw1m813.sonara.tv.plugin.TvSyncPluginSummary
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.lang.ref.WeakReference
import java.util.Collections
import java.util.UUID
import kotlin.math.abs
import kotlin.math.roundToInt

data class PairedSource(
    val id: String,
    val name: String,
    val address: String,
)

data class PluginRow(
    val id: String,
    val title: String,
    val artist: String,
    val searchable: Boolean,
) {
    companion object {
        fun parse(data: JSONObject): PluginRow? {
            val id = data.optString("id", "")
            val title = data.optString("title", "")
            if (id.length != 32 || !NetValidation.isHex(id) || title.isEmpty()) return null
            return PluginRow(
                id = id,
                title = title.take(120),
                artist = data.optString("artist", "").take(120),
                searchable = data.optBoolean("search", false),
            )
        }
    }
}

data class ConnectUiState(
    val devices: List<PairedSource> = emptyList(),
    val activeDeviceId: String? = null,
    val deviceName: String? = null,
    val pairingRevision: Int = 0,
    val isConnected: Boolean = false,
    val supportsPluginRelay: Boolean = false,
    val supportsTvPlugin: Boolean = false,
    val isBusy: Boolean = false,
    val awaitingCode: Boolean = false,
    val pairingDeviceName: String? = null,
    val status: String = "尚未配对",
    val fingerprint: String = "",
    val pluginSources: List<PluginRow> = emptyList(),
    val pluginSongs: List<PluginRow> = emptyList(),
    val catalogStatus: String = "",
    val catalogBusy: Boolean = false,
    val installedPlugins: List<TvPlugin> = emptyList(),
    val pendingPluginOffer: TvPluginOffer? = null,
    val pendingSyncOffer: TvPluginSyncOffer? = null,
    val syncProgressText: String? = null,
)

class ConnectClient(context: Context) {
    private val appContext = context.applicationContext
    private val cacheDir = appContext.cacheDir
    private val store = PeerStore(context)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _state = MutableStateFlow(ConnectUiState())
    val state: StateFlow<ConnectUiState> = _state.asStateFlow()

    var onHandoff: ((ConnectQueue) -> Unit)? = null
    var onCommand: ((ConnectCommand) -> Unit)? = null
    var onSourceChange: (() -> Unit)? = null
    var onPluginEnd: (() -> Unit)? = null

    private var installingPlugin: TvPlugin? = null
    private var archiveTransfer: TvArchiveTransfer? = null
    private var archiveTimeout: Job? = null
    private var inspectingArchive = false
    private var autoAcceptSyncTotal = 0
    private var autoAcceptSyncRemaining = 0
    private var autoAcceptTimeout: Job? = null

    private var peers: List<ConnectPeer> = emptyList()
    private val currentPeer: ConnectPeer? get() = peers.firstOrNull()
    val hasPairedDevice: Boolean get() = currentPeer != null
    private var storeError: Throwable? = null
    private val initialClientId = "tv-" + UUID.randomUUID().toString().lowercase()
    private val clientId: String get() = currentPeer?.clientId ?: initialClientId

    private var pairingAttempt = UUID.randomUUID()
    private var pendingTransport: ConnectTransport? = null
    private var pendingId: String? = null

    private var transport: ConnectTransport? = null
    private var socket: WebSocket? = null
    private var sessionId = UUID.randomUUID()
    private var pullTimer: Job? = null
    private var catalogTimer: Job? = null
    private var catalogRequestId: String? = null
    private var catalogRequestKind: CatalogRequest? = null

    private val audioAssets = Collections.synchronizedList(ArrayList<WeakReference<RelayAsset>>())

    private var revision = 0
    private var offeredId: String? = null
    private var activeId: String? = null
    private var lastState: JSONObject? = null
    private var publishedTracks: MutableList<JSONObject> = ArrayList()
    private var queueVersion = 0

    private enum class CatalogRequest(val action: String) {
        PLUGIN_LIST("pluginList"),
        PLUGIN_SEARCH("pluginSearch"),
        PLUGIN_PLAY("pluginPlay"),
    }

    init {
        // Session-only guarantee: purge any leftover plugins or login state on startup.
        TvPlugin.purgeAll(appContext)
        try {
            peers = store.loadAll()
            updateState {
                syncPeersLocked(it).copy(
                    installedPlugins = emptyList(),
                    status = if (currentPeer != null) "已配对" else "尚未配对",
                )
            }
        } catch (t: Throwable) {
            storeError = t
            updateState {
                it.copy(
                    installedPlugins = emptyList(),
                    status = t.message ?: "无法读取配对",
                )
            }
        }
    }

    fun findActivePlugin(sourceId: String): TvPlugin? {
        if (sourceId.isEmpty() || sourceId == "local" || sourceId == "plugin") return null
        return _state.value.installedPlugins.firstOrNull { it.id == sourceId && it.valid }
    }

    fun reviewSyncOffer(offer: TvPluginSyncOffer, accept: Boolean) {
        if (!_state.value.isConnected) {
            updateState { it.copy(pendingSyncOffer = null) }
            return
        }
        updateState { it.copy(pendingSyncOffer = null) }
        if (!accept) {
            autoAcceptSyncTotal = 0
            autoAcceptSyncRemaining = 0
            autoAcceptTimeout?.cancel()
            autoAcceptTimeout = null
            send(
                "tvPlugin",
                JSONObject().put("action", "syncAccept").put("accepted", false),
                offer.id,
            )
            updateState {
                it.copy(
                    syncProgressText = null,
                    status = "已取消同步插件，可随时在连接页点击「同步手机插件」",
                )
            }
            return
        }
        val total = offer.plugins.size.coerceAtLeast(1)
        autoAcceptSyncTotal = total
        autoAcceptSyncRemaining = total
        autoAcceptTimeout?.cancel()
        val activeSession = sessionId
        autoAcceptTimeout = scope.launch {
            delay(90_000L)
            if (sessionId == activeSession && autoAcceptSyncTotal > 0) {
                autoAcceptSyncTotal = 0
                autoAcceptSyncRemaining = 0
                updateState { it.copy(syncProgressText = null) }
            }
        }
        updateState {
            it.copy(
                syncProgressText = "正在同步在线音源插件 (0/$total)…",
                status = "正在同步在线音源插件与登录状态…",
            )
        }
        send(
            "tvPlugin",
            JSONObject().put("action", "syncAccept").put("accepted", true),
            offer.id,
        )
    }

    fun requestPluginSync() {
        if (!_state.value.isConnected || !_state.value.supportsTvPlugin) return
        updateState { it.copy(status = "正在请求手机同步插件…") }
        send("tvPlugin", JSONObject().put("action", "syncRequest"))
    }

    fun reviewPluginOffer(offer: TvPluginOffer, accept: Boolean, fromBatch: Boolean = false) {
        if (!_state.value.isConnected || !offer.plugin.valid) {
            updateState { it.copy(pendingPluginOffer = null) }
            return
        }
        if (!fromBatch) updateState { it.copy(pendingPluginOffer = null) }
        if (!accept) {
            offer.plugin.revoke()
            send(
                "tvPlugin",
                JSONObject().put("action", "result").put("installed", false),
                offer.id,
            )
            return
        }
        val activeSession = sessionId
        installingPlugin = offer.plugin
        scope.launch {
            var success = false
            try {
                if (offer.plugin.relayHandle == null) {
                    val ok = offer.plugin.check()
                    if (!ok) throw ConnectFailure("无法识别插件入口")
                }
                if (sessionId != activeSession) return@launch
                activateSessionPlugin(offer.plugin)
                success = true
                val count = _state.value.installedPlugins.size
                val loginNote = if (offer.plugin.hasLoginState) "（含登录状态）" else ""
                updateState {
                    it.copy(status = "已同步 $count 个插件：${offer.plugin.name}$loginNote，可在「发现」浏览专辑和歌单")
                }
            } catch (t: Throwable) {
                if (sessionId == activeSession) {
                    updateState { it.copy(status = t.message ?: "插件安装失败") }
                }
            } finally {
                if (installingPlugin === offer.plugin) installingPlugin = null
                if (!_state.value.installedPlugins.any { it === offer.plugin }) {
                    offer.plugin.revoke()
                }
            }
            if (sessionId == activeSession) {
                if (fromBatch && autoAcceptSyncTotal > 0) {
                    autoAcceptSyncRemaining = (autoAcceptSyncRemaining - 1).coerceAtLeast(0)
                    val done = (autoAcceptSyncTotal - autoAcceptSyncRemaining).coerceAtLeast(0)
                    if (autoAcceptSyncRemaining <= 0) {
                        autoAcceptSyncTotal = 0
                        autoAcceptTimeout?.cancel()
                        autoAcceptTimeout = null
                        updateState { it.copy(syncProgressText = null) }
                    } else {
                        updateState {
                            it.copy(syncProgressText = "正在同步在线音源插件 ($done/$autoAcceptSyncTotal)…")
                        }
                    }
                }
                // Clear installingPlugin above BEFORE sending result so the next batch zipPart isn't rejected.
                send(
                    "tvPlugin",
                    JSONObject().put("action", "result").put("installed", success),
                    offer.id,
                )
            }
        }
    }

    private fun activateSessionPlugin(plugin: TvPlugin) {
        if (!plugin.valid) throw ConnectFailure("插件已取消")
        val current = _state.value.installedPlugins
        val kept = current.filter { it.id != plugin.id }
        if (kept.sumOf { it.archiveSize.toLong() } + plugin.archiveSize.toLong() > 96L shl 20) {
            throw ConnectFailure("插件占用过多，请先移除其他插件")
        }
        if (kept.size >= 12) throw ConnectFailure("插件数量已达上限")
        current.firstOrNull { it.id == plugin.id }?.let { old ->
            old.revoke(removeData = true)
            onPluginEnd?.invoke()
        }
        // Keep strictly in memory + session scratch dir; never persist to disk.
        updateState { it.copy(installedPlugins = kept + plugin) }
    }

    fun removePlugin(plugin: TvPlugin) {
        val current = _state.value.installedPlugins
        if (current.none { it === plugin }) return
        plugin.revoke(removeData = true)
        val remaining = current.filter { p -> p !== plugin }
        if (remaining.isEmpty()) TvPlugin.purgeAll(appContext)
        updateState {
            it.copy(
                installedPlugins = remaining,
                status = "已移除 ${plugin.name} 及其登录状态",
            )
        }
        onPluginEnd?.invoke()
    }

    private fun updateState(transform: (ConnectUiState) -> ConnectUiState) {
        _state.value = transform(_state.value)
    }

    private fun syncPeersLocked(base: ConnectUiState): ConnectUiState {
        val list = peers.map { p ->
            val host = if (p.address.host.contains(':')) "[${p.address.host}]" else p.address.host
            PairedSource(id = p.id, name = p.name, address = "$host:${p.address.port}")
        }
        return base.copy(
            devices = list,
            activeDeviceId = currentPeer?.id,
            deviceName = currentPeer?.name,
        )
    }

    private val connectedStatus: String
        get() = if (_state.value.supportsPluginRelay) {
            "已连接，可接力本地和插件歌曲"
        } else {
            "已连接，可接力本地歌曲。要共享插件，请更新来源设备上的 Sonara。"
        }

    private suspend fun runOp(message: String, block: suspend () -> Unit) {
        if (_state.value.isBusy) throw ConnectFailure("正在连接，请稍候")
        updateState { it.copy(isBusy = true, status = message) }
        try {
            block()
        } catch (t: Throwable) {
            if (t !is kotlinx.coroutines.CancellationException) {
                updateState { it.copy(status = t.message ?: "连接失败") }
            }
            throw t
        } finally {
            updateState { it.copy(isBusy = false) }
        }
    }

    suspend fun requestCode(nearby: NearbySource) {
        requestCode(host = nearby.host, port = nearby.port, expected = nearby)
    }

    suspend fun requestCode(host: String, port: Int = 37421, expected: NearbySource? = null) {
        runOp("正在请求配对码") {
            storeError?.let { throw it }
            clearPending()
            val address = ConnectAddress(host.trim(), port)
            val attempt = pairingAttempt
            val probe = ConnectTransport(address, expected?.pin, cacheDir)
            val response = withContext(Dispatchers.IO) { probe.pairRequest(clientId) }
            if (attempt != pairingAttempt) {
                probe.close()
                throw kotlinx.coroutines.CancellationException()
            }
            val pin = probe.fingerprint
            val id = response.optString("deviceId", "")
            if (pin == null || id.toByteArray(Charsets.UTF_8).size !in 1..128 || (expected != null && expected.id != id)) {
                probe.close()
                throw ConnectFailure("来源设备无法验证")
            }
            pendingTransport = probe
            pendingId = id
            val formattedFp = (0 until 16 step 4)
                .joinToString(":") { pin.substring(it, it + 4).uppercase() }
            updateState {
                it.copy(
                    pairingDeviceName = displayName(response),
                    fingerprint = formattedFp,
                    awaitingCode = true,
                    status = "请先核对来源设备的指纹，再输入配对码",
                )
            }
        }
    }

    private fun clearPending() {
        pairingAttempt = UUID.randomUUID()
        pendingTransport?.close()
        pendingTransport = null
        pendingId = null
        updateState {
            it.copy(
                pairingDeviceName = null,
                awaitingCode = false,
                fingerprint = "",
            )
        }
    }

    fun cancelPairing() {
        clearPending()
        val msg = when {
            _state.value.isConnected -> connectedStatus
            currentPeer == null -> "尚未配对"
            else -> "已配对"
        }
        updateState { it.copy(status = msg) }
    }

    suspend fun pairWithCode(code: String) {
        runOp("正在配对") {
            val probe = pendingTransport ?: throw ConnectFailure("请先请求配对码")
            val id = pendingId ?: throw ConnectFailure("请先请求配对码")
            register(probe, id, code)
            openSocket()
        }
    }

    suspend fun pairWithLink(link: String) {
        runOp("正在配对") {
            storeError?.let { throw it }
            clearPending()
            val attempt = pairingAttempt
            val invitation = ConnectInvitation.parse(link)
            for (address in invitation.addresses.take(3)) {
                val origin = ConnectTransport(address, invitation.pin, cacheDir)
                try {
                    register(origin, invitation.id, invitation.code)
                    openSocket()
                    return@runOp
                } catch (_: IOException) {
                    origin.close()
                    if (attempt != pairingAttempt) throw kotlinx.coroutines.CancellationException()
                } catch (t: Throwable) {
                    origin.close()
                    throw t
                }
            }
            throw ConnectFailure("无法连接配对链接中的局域网地址")
        }
    }

    suspend fun pair(scanned: QRSource) {
        runOp("正在配对") {
            storeError?.let { throw it }
            clearPending()
            val origin = ConnectTransport(scanned.address, scanned.invitation.pin, cacheDir)
            try {
                register(origin, scanned.invitation.id, scanned.invitation.code)
                openSocket()
            } catch (t: Throwable) {
                origin.close()
                throw t
            }
        }
    }

    private suspend fun register(origin: ConnectTransport, id: String, code: String) {
        val attempt = pairingAttempt
        val response = withContext(Dispatchers.IO) { origin.pairRequest(clientId, code) }
        if (attempt != pairingAttempt) throw kotlinx.coroutines.CancellationException()
        val pin = origin.fingerprint
        val respFp = response.optString("fingerprintSha256", "").lowercase()
        val respId = response.optString("deviceId", "")
        val token = response.optString("token", "")
        if (pin == null || respFp != pin || respId != id || token.length != 64 || !NetValidation.isHex(token)) {
            throw ConnectFailure("设备信息已更改，请重新配对")
        }
        val newPeer = ConnectPeer(
            address = origin.address,
            id = id,
            name = displayName(response),
            pin = pin,
            token = token,
            clientId = clientId,
        )
        replaceSources(listOf(newPeer) + peers.filter { it.id != id })
        origin.close()
        pendingTransport = null
        pendingId = null
        updateState { it.copy(pairingRevision = it.pairingRevision + 1) }
    }

    private fun replaceSources(next: List<ConnectPeer>) {
        storeError?.let { throw it }
        if (next.isNotEmpty()) {
            store.save(next.first(), next.drop(1))
        } else if (!store.remove()) {
            throw ConnectFailure("无法移除已保存的配对")
        }
        if (currentPeer != null) onSourceChange?.invoke()
        cancelAllAssets(onlyIncomplete = false)
        disconnect()
        peers = next
        updateState {
            syncPeersLocked(it).copy(status = if (currentPeer == null) "尚未配对" else "已配对")
        }
    }

    suspend fun selectDevice(id: String) {
        runOp("正在连接") {
            val selected = peers.firstOrNull { it.id == id } ?: throw ConnectFailure("找不到已配对的设备")
            if (id != currentPeer?.id) {
                replaceSources(listOf(selected) + peers.filter { it.id != id })
                updateState { it.copy(status = "正在连接") }
            }
            openSocket()
        }
    }

    suspend fun connect() {
        runOp("正在连接") { openSocket() }
    }

    private suspend fun openSocket() {
        val peer = currentPeer ?: throw ConnectFailure("请先配对 Sonara 设备")
        if (_state.value.isConnected) {
            updateState { it.copy(status = connectedStatus) }
            return
        }
        val origin = ConnectTransport(peer.address, peer.pin, cacheDir)
        val firstMessage = CompletableDeferred<Triple<String, String, JSONObject>>()
        var firstConsumed = false
        lateinit var ws: WebSocket
        ws = origin.openWebSocket(
            peer.token,
            object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    val parsed = parseEnvelope(text)
                    if (parsed == null) {
                        if (!firstConsumed) {
                            firstConsumed = true
                            firstMessage.completeExceptionally(ConnectFailure("无法解析来源设备消息"))
                        }
                        return
                    }
                    if (!firstConsumed) {
                        firstConsumed = true
                        firstMessage.complete(parsed)
                    } else {
                        scope.launch {
                            if (socket === webSocket) handle(parsed.first, parsed.second, parsed.third)
                        }
                    }
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    if (!firstConsumed) {
                        firstConsumed = true
                        firstMessage.completeExceptionally(ConnectFailure("连接来源设备失败，请确认 Sonara 在前台"))
                    }
                    scope.launch {
                        if (socket === webSocket) disconnect()
                    }
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    if (!firstConsumed) {
                        firstConsumed = true
                        firstMessage.completeExceptionally(ConnectFailure("连接已关闭"))
                    }
                    scope.launch {
                        if (socket === webSocket) disconnect()
                    }
                }
            },
        )
        transport = origin
        socket = ws
        try {
            val (kind, _, hello) = withTimeout(10_000L) { firstMessage.await() }
            if (socket !== ws || kind != "helloAck" || hello.optString("deviceId") != peer.id) {
                throw ConnectFailure("请重新配对来源设备")
            }
            syncRevision(hello)
            val payload = JSONObject()
                .put("deviceId", clientId)
                .put("deviceName", "Sonara · Android TV")
                .put("protocolVersion", 1)
                .put("capabilities", JSONArray(ConnectHello.CAPABILITIES))
            val envelope = JSONObject()
                .put("type", "hello")
                .put("id", UUID.randomUUID().toString())
                .put("payload", payload)
            if (!ws.send(envelope.toString())) {
                throw ConnectFailure("发送握手信息失败")
            }
            val relay = ConnectHello.canRelayPlugins(hello)
            val tvPluginCap = ConnectHello.supportsTvPlugin(hello)
            updateState {
                it.copy(
                    isConnected = true,
                    supportsPluginRelay = relay,
                    supportsTvPlugin = tvPluginCap,
                    status = when {
                        tvPluginCap -> "已连接，请在手机「连接」中发送插件与登录状态"
                        else -> "来源设备暂不支持发送电视插件，请更新来源设备上的 Sonara"
                    },
                )
            }
            if (socket === ws && tvPluginCap) {
                val readyMsg = JSONObject()
                    .put("type", "tvPlugin")
                    .put("id", UUID.randomUUID().toString())
                    .put(
                        "payload",
                        JSONObject()
                            .put("action", "ready")
                            .put("sessionOnly", true)
                            .put("zipV1", true)
                            .put("autoSync", true),
                    )
                ws.send(readyMsg.toString())
            }
        } catch (t: Throwable) {
            if (socket === ws) disconnect()
            throw t
        }
    }

    fun listPlugins() {
        if (_state.value.catalogBusy) return
        updateState { it.copy(pluginSources = emptyList(), pluginSongs = emptyList()) }
        sendCatalogRequest(CatalogRequest.PLUGIN_LIST, JSONObject())
    }

    fun search(source: String, query: String) {
        val state = _state.value
        if (state.catalogBusy || state.pluginSources.none { it.id == source && it.searchable }) return
        updateState { it.copy(pluginSongs = emptyList()) }
        val text = query.trim()
        if (text.isEmpty() || text.length > 128) {
            updateState { it.copy(catalogStatus = "请输入较短的歌名或歌手名") }
            return
        }
        sendCatalogRequest(
            CatalogRequest.PLUGIN_SEARCH,
            JSONObject().put("source", source).put("query", text),
        )
    }

    fun playSharedSong(id: String) {
        if (_state.value.catalogBusy || _state.value.pluginSongs.none { it.id == id }) return
        sendCatalogRequest(CatalogRequest.PLUGIN_PLAY, JSONObject().put("song", id))
    }

    fun endSearch() {
        finishCatalogRequest("")
        updateState { it.copy(pluginSongs = emptyList()) }
    }

    private fun sendCatalogRequest(kind: CatalogRequest, fields: JSONObject) {
        val st = _state.value
        if (!st.isConnected || !st.supportsPluginRelay) {
            updateState { it.copy(catalogStatus = "请先连接来源设备") }
            return
        }
        val id = UUID.randomUUID().toString()
        catalogRequestId = id
        catalogRequestKind = kind
        updateState { it.copy(catalogStatus = "", catalogBusy = true) }
        fields.put("scope", "pluginRelay").put("action", kind.action)
        send("libraryRequest", fields, id)
        catalogTimer?.cancel()
        catalogTimer = scope.launch {
            delay(16_000L)
            if (catalogRequestId == id) finishCatalogRequest("来源设备响应超时，请重试。")
        }
    }

    private fun finishCatalogRequest(message: String) {
        catalogTimer?.cancel()
        catalogTimer = null
        catalogRequestId = null
        catalogRequestKind = null
        updateState { it.copy(catalogBusy = false, catalogStatus = message) }
    }

    private fun receiveCatalog(payload: JSONObject, id: String) {
        val kind = catalogRequestKind ?: return
        if (catalogRequestId != id) return
        if (payload.has("error") && !payload.isNull("error")) {
            val msg = when (payload.optString("error")) {
                "busy" -> "来源设备正忙，请稍后重试。"
                "expired" -> "插件已变更，请返回并刷新插件。"
                "query" -> "请缩短搜索内容。"
                else -> "请检查来源设备上的插件和登录状态。"
            }
            finishCatalogRequest(msg)
            return
        }
        if (kind == CatalogRequest.PLUGIN_PLAY) {
            finishCatalogRequest(if (payload.optBoolean("accepted", false)) "" else "无法播放这首歌")
            return
        }
        val listing = kind == CatalogRequest.PLUGIN_LIST
        val arr = payload.optJSONArray("items") ?: run {
            finishCatalogRequest("无法读取列表")
            return
        }
        val seen = HashSet<String>()
        val rows = ArrayList<PluginRow>()
        val limit = minOf(arr.length(), if (listing) 100 else 40)
        for (i in 0 until limit) {
            val item = arr.optJSONObject(i)?.let(PluginRow::parse) ?: continue
            if (seen.add(item.id)) rows.add(item)
        }
        updateState {
            if (listing) it.copy(pluginSources = rows) else it.copy(pluginSongs = rows)
        }
        val emptyMsg = if (rows.isEmpty()) {
            if (listing) "请在来源设备上启用音乐插件。" else "未找到歌曲"
        } else {
            ""
        }
        finishCatalogRequest(emptyMsg)
    }

    suspend fun pull() {
        runOp("正在获取播放队列") {
            openSocket()
            updateState { it.copy(status = "正在获取播放队列") }
            send("command", JSONObject().put("action", "requestHandoff"))
            pullTimer?.cancel()
            pullTimer = scope.launch {
                delay(15_000L)
                updateState {
                    it.copy(
                        status = if (it.supportsPluginRelay) {
                            "未收到队列，请先在手机或电脑上播放一首可接力的歌曲。"
                        } else {
                            "未收到队列，请先在来源设备上播放一首本地歌曲。"
                        },
                    )
                }
            }
        }
    }

    fun disconnect() {
        clearPending()
        endSearch()
        pullTimer?.cancel()
        pullTimer = null
        cancelAllAssets(onlyIncomplete = true)
        try {
            socket?.close(1000, "bye")
        } catch (_: Exception) {
        }
        socket = null
        transport?.close()
        transport = null
        sessionId = UUID.randomUUID()
        revision = 0
        queueVersion = 0
        activeId = null
        offeredId = null
        lastState = null
        publishedTracks = ArrayList()
        archiveTimeout?.cancel()
        archiveTimeout = null
        archiveTransfer = null
        inspectingArchive = false
        autoAcceptTimeout?.cancel()
        autoAcceptTimeout = null
        autoAcceptSyncTotal = 0
        autoAcceptSyncRemaining = 0
        val currentPlugins = _state.value.installedPlugins
        if (currentPlugins.isNotEmpty()) {
            currentPlugins.forEach { it.revoke(removeData = true) }
        }
        TvPlugin.purgeAll(appContext)
        updateState {
            it.copy(
                isConnected = false,
                supportsPluginRelay = false,
                supportsTvPlugin = false,
                pluginSources = emptyList(),
                pendingPluginOffer = null,
                pendingSyncOffer = null,
                syncProgressText = null,
                installedPlugins = emptyList(),
                status = if (currentPeer == null) "尚未配对" else "已断开连接（已清除插件与登录状态）",
            )
        }
        onPluginEnd?.invoke()
    }

    fun forget() {
        if (_state.value.isBusy || currentPeer == null) return
        try {
            replaceSources(peers.drop(1))
        } catch (t: Throwable) {
            updateState { it.copy(status = t.message ?: "移除配对失败") }
        }
    }

    fun canFetch(queue: ConnectQueue): Boolean =
        _state.value.isConnected && queue.sessionId == sessionId && queue.id == activeId

    fun openAudio(track: ConnectTrack, prefetch: Boolean): RelayAsset {
        val origin = transport ?: throw ConnectFailure("请重新接力队列")
        val peer = currentPeer ?: throw ConnectFailure("请重新接力队列")
        if (!_state.value.isConnected || track.sessionId != sessionId) {
            throw ConnectFailure("请重新接力队列")
        }
        val asset = origin.openAudio(track, peer.token, prefetch)
        audioAssets.add(WeakReference(asset))
        return asset
    }

    suspend fun artwork(track: ConnectTrack): ByteArray? {
        if (!track.hasArtwork) return null
        val origin = transport ?: throw ConnectFailure("请重新接力队列")
        val peer = currentPeer ?: throw ConnectFailure("请重新接力队列")
        if (!_state.value.isConnected || track.sessionId != sessionId) {
            throw ConnectFailure("请重新接力队列")
        }
        return withContext(Dispatchers.IO) { origin.artwork(track, peer.token) }
    }

    suspend fun lyrics(track: ConnectTrack): String? {
        if (!track.hasLyrics) return null
        val origin = transport ?: return null
        val peer = currentPeer ?: return null
        if (!_state.value.isConnected || track.sessionId != sessionId) return null
        return withContext(Dispatchers.IO) { origin.lyrics(track, peer.token) }
    }

    fun acknowledge(queue: ConnectQueue, accepted: Boolean, error: String = "", tier: String = "L3") {
        if (queue.sessionId != sessionId || queue.id != offeredId) return
        offeredId = null
        reply(queue.id, accepted, error, tier)
        if (accepted) {
            val count = queue.tracks.size
            val msg = when {
                queue.omittedPlugins > 0 -> {
                    val reason = if (_state.value.supportsPluginRelay) {
                        "首插件歌曲不可用。"
                    } else {
                        "首插件歌曲需要更新来源设备上的 Sonara。"
                    }
                    "已接收 $count 首，另有 ${queue.omittedPlugins} $reason"
                }
                queue.pluginCount > 0 -> {
                    val direct = if (queue.directCount > 0) "，${queue.directCount} 首由电视直连播放" else ""
                    "已接收 $count 首，其中 ${queue.pluginCount} 首来自插件$direct"
                }
                queue.directCount > 0 ->
                    "已接收 $count 首，其中 ${queue.directCount} 首由电视直连播放"
                else -> "已接收 $count 首本地歌曲"
            }
            activeId = queue.id
            queueVersion++
            publishedTracks = queue.tracks.map { it.metadataJson() }.toMutableList()
            lastState = null
            updateState { it.copy(status = msg) }
        } else {
            updateState { it.copy(status = error.ifEmpty { "接力失败" }) }
        }
    }

    fun publish(queue: ConnectQueue, index: Int, position: Double, playing: Boolean, duration: Double? = null) {
        if (queue.sessionId != sessionId || activeId != queue.id ||
            index !in publishedTracks.indices || position !in 0.0..864_000.0
        ) return
        val now = System.currentTimeMillis()
        val elapsed = (position * 1000.0).roundToInt()
        var changed = false
        if (duration != null && duration > 0.0 && duration <= 864_000.0) {
            val ms = (duration * 1000.0).roundToInt()
            if (publishedTracks[index].optInt("durationMs", -1) != ms) {
                publishedTracks[index].put("durationMs", ms)
                changed = true
                if (lastState != null) queueVersion++
            }
        }
        val prev = lastState
        if (!changed && prev != null &&
            prev.optBoolean("playing") == playing &&
            prev.optInt("queueIndex") == index &&
            abs(now - prev.optLong("timestampMs")) < 1500L &&
            abs(elapsed - prev.optInt("positionMs")) < 2000
        ) return

        revision++
        val track = publishedTracks[index]
        val stateObj = JSONObject()
            .put("originDeviceId", clientId)
            .put("revision", revision)
            .put("timestampMs", now)
            .put("positionCapturedAtMs", now)
            .put("positionMs", elapsed)
            .put("durationMs", track.optInt("durationMs", 0))
            .put("playing", playing)
            .put("currentTrack", track)
            .put("queueVersion", queueVersion)
            .put("queueIndex", index)
            .put("queueTotal", publishedTracks.size)
            .put("volume", 1.0)
        if (lastState == null || changed) {
            val arr = JSONArray()
            for (t in publishedTracks) arr.put(t)
            stateObj.put("queue", arr)
        }
        lastState = stateObj
        send("stateUpdate", JSONObject().put("snapshot", stateObj))
    }

    private fun handle(kind: String, id: String, payload: JSONObject) {
        syncRevision(payload)
        when (kind) {
            "helloAck" -> updateState {
                it.copy(
                    supportsPluginRelay = ConnectHello.canRelayPlugins(payload),
                    supportsTvPlugin = ConnectHello.supportsTvPlugin(payload),
                )
            }
            "tvPlugin" -> handleTvPluginMessage(id, payload)
            "libraryResponse" -> receiveCatalog(payload, id)
            "handoffRequest" -> {
                pullTimer?.cancel()
                try {
                    val localIds = _state.value.installedPlugins.filter { it.valid }.map { it.id }.toSet()
                    val queue = ConnectQueue.parse(
                        payload,
                        sessionId,
                        _state.value.supportsPluginRelay,
                        localPluginIds = localIds,
                    )
                    val handler = onHandoff ?: throw ConnectFailure("播放器尚未就绪")
                    if (offeredId == queue.id) return
                    if (activeId == queue.id) {
                        reply(queue.id, accepted = true, error = "")
                        return
                    }
                    offeredId?.let { reply(it, accepted = false, error = "已由新队列替换") }
                    offeredId = queue.id
                    val selected = queue.tracks[queue.index]
                    val msg = when {
                        selected.sourceId in localIds -> "正在通过电视插件直连音源"
                        selected.direct != null -> "正在连接电视直连音频"
                        selected.isLocal -> "正在接收本地歌曲"
                        else -> "正在接收来源设备解码的音频"
                    }
                    updateState { it.copy(status = msg) }
                    handler(queue)
                } catch (t: Throwable) {
                    val err = t.message ?: "无法接力队列"
                    updateState { it.copy(status = err) }
                    val handoffId = payload.optString("handoffId", id).ifEmpty { id }
                    reply(handoffId, accepted = false, error = err)
                }
            }
            "command" -> {
                if (activeId != null) {
                    ConnectCommand.parse(payload)?.let { onCommand?.invoke(it) }
                }
            }
            "queueRequest" -> {
                val snap = lastState ?: return
                val copy = JSONObject(snap.toString())
                val arr = JSONArray()
                for (t in publishedTracks) arr.put(t)
                copy.put("queue", arr)
                send("queueResponse", JSONObject().put("snapshot", copy), id)
            }
        }
    }

    private fun handleTvPluginMessage(id: String, payload: JSONObject) {
        if (!_state.value.isConnected || id.isEmpty() || id.toByteArray(Charsets.UTF_8).size > 64) return
        fun reject() {
            send("tvPlugin", JSONObject().put("action", "result").put("installed", false), id)
        }
        val action = payload.optString("action", "")
        if (action == "scene") return
        if (action == "syncEmpty") {
            autoAcceptSyncTotal = 0
            autoAcceptSyncRemaining = 0
            autoAcceptTimeout?.cancel()
            autoAcceptTimeout = null
            updateState {
                it.copy(
                    syncProgressText = null,
                    status = "来源设备暂无可同步的在线音源插件，请先在手机启用音乐插件",
                )
            }
            return
        }
        if (action == "syncDone") {
            autoAcceptSyncTotal = 0
            autoAcceptSyncRemaining = 0
            autoAcceptTimeout?.cancel()
            autoAcceptTimeout = null
            val sent = payload.optInt("sent", 0)
            updateState {
                it.copy(
                    syncProgressText = null,
                    status = if (sent <= 0 && it.installedPlugins.isEmpty()) {
                        "未能同步插件，请检查手机端插件状态并重试"
                    } else {
                        it.status
                    },
                )
            }
            return
        }
        if (action == "syncOffer") {
            if (_state.value.pendingSyncOffer != null || _state.value.pendingPluginOffer != null || autoAcceptSyncTotal > 0) {
                return
            }
            val arr = payload.optJSONArray("plugins") ?: return
            val list = ArrayList<TvSyncPluginSummary>()
            for (i in 0 until minOf(arr.length(), 12)) {
                val obj = arr.optJSONObject(i) ?: continue
                val pid = obj.optString("id", "").trim()
                val pname = obj.optString("name", "").trim()
                if (pid.isNotEmpty() && pname.isNotEmpty()) {
                    list.add(TvSyncPluginSummary(pid, pname))
                }
            }
            if (list.isEmpty()) return
            val senderName = _state.value.deviceName ?: "手机"
            updateState {
                it.copy(pendingSyncOffer = TvPluginSyncOffer(id = id, sender = senderName, plugins = list))
            }
            return
        }
        if (_state.value.pendingPluginOffer != null || installingPlugin != null || inspectingArchive) {
            reject()
            return
        }
        if (action == "zipPart") {
            val offset = payload.optInt("offset", -1)
            if (offset == 0) {
                val size = payload.optInt("length", -1)
                archiveTransfer = TvArchiveTransfer(id, size)
                archiveTimeout?.cancel()
                archiveTimeout = scope.launch {
                    delay(90_000L)
                    if (archiveTransfer?.id == id) archiveTransfer = null
                }
            }
            val current = archiveTransfer
            if (current == null || current.id != id || !current.append(payload)) {
                if (current?.id == id) archiveTransfer = null
                reject()
                return
            }
            return
        }
        if (action != "offer") {
            reject()
            return
        }
        val received = archiveTransfer
        if (received == null || received.id != id) {
            reject()
            return
        }
        archiveTransfer = null
        archiveTimeout?.cancel()
        archiveTimeout = null
        inspectingArchive = true
        val activeSession = sessionId
        val senderName = _state.value.deviceName ?: "来源设备"
        scope.launch {
            val plugin = withContext(Dispatchers.Default) {
                TvPlugin.fromOffer(appContext, payload, received)
            }
            if (sessionId != activeSession || !_state.value.isConnected) {
                plugin?.revoke()
                inspectingArchive = false
                return@launch
            }
            inspectingArchive = false
            if (plugin == null) {
                updateState { it.copy(status = "插件 ZIP 校验失败或格式不受支持") }
                reject()
                return@launch
            }
            val offer = TvPluginOffer(id = id, plugin = plugin, sender = senderName)
            if (autoAcceptSyncTotal > 0 && autoAcceptSyncRemaining > 0) {
                reviewPluginOffer(offer, accept = true, fromBatch = true)
            } else {
                updateState { it.copy(pendingPluginOffer = offer) }
            }
        }
    }

    private fun reply(id: String, accepted: Boolean, error: String, tier: String = "L3") {
        val payload = JSONObject()
            .put("handoffId", id)
            .put("accepted", accepted)
            .put("tier", tier)
            .put("startedAtMs", System.currentTimeMillis())
            .put("error", error.take(160))
        send("handoffAck", payload, id)
    }

    private fun send(kind: String, payload: JSONObject, id: String = UUID.randomUUID().toString()) {
        val ws = socket ?: return
        if (!_state.value.isConnected) return
        val envelope = JSONObject()
            .put("type", kind)
            .put("id", id)
            .put("payload", payload)
        if (!ws.send(envelope.toString())) {
            disconnect()
        }
    }

    private fun syncRevision(payload: JSONObject) {
        val next = payload.optJSONObject("snapshot")?.optInt("revision", 0) ?: 0
        if (next > revision && next < Int.MAX_VALUE / 2) {
            revision = next
        }
    }

    private fun cancelAllAssets(onlyIncomplete: Boolean) {
        synchronized(audioAssets) {
            val it = audioAssets.iterator()
            while (it.hasNext()) {
                val asset = it.next().get()
                if (asset == null) {
                    it.remove()
                } else if (!onlyIncomplete || !asset.complete) {
                    asset.cancel()
                    it.remove()
                }
            }
        }
    }

    private fun parseEnvelope(text: String): Triple<String, String, JSONObject>? {
        return try {
            val obj = JSONObject(text)
            val kind = obj.optString("type", "")
            if (kind.isEmpty()) return null
            val id = obj.optString("id", "")
            val payload = obj.optJSONObject("payload") ?: JSONObject()
            Triple(kind, id, payload)
        } catch (_: Exception) {
            null
        }
    }

    private fun displayName(response: JSONObject): String {
        val label = response.optString("deviceName", "").trim()
        return if (label.isEmpty()) "Sonara" else label.take(80)
    }
}
