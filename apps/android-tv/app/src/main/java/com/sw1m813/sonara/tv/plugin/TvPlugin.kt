// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.plugin

import android.content.Context
import com.sw1m813.sonara.tv.connect.ConnectFailure
import com.sw1m813.sonara.tv.connect.NetValidation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.net.URI
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlin.math.max

data class TvPluginSong(
    val id: String,
    val title: String,
    val artist: String,
    val album: String = "",
    val coverUrl: String? = null,
    val durationSec: Double = 0.0,
)

data class TvPluginAlbum(
    val id: String,
    val name: String,
    val artist: String = "",
    val coverUrl: String? = null,
    val released: String = "",
    val trackCount: Int = 0,
)

data class TvPluginPlaylist(
    val id: String,
    val name: String,
    val subtitle: String = "",
    val owner: String = "",
    val coverUrl: String? = null,
    val trackCount: Int = 0,
)

data class TvDiscoverData(
    val playlists: List<TvPluginPlaylist> = emptyList(),
    val albums: List<TvPluginAlbum> = emptyList(),
    val tracks: List<TvPluginSong> = emptyList(),
)

data class ResolvedPluginStream(
    val url: String,
    val headers: Map<String, String>,
    val mimeType: String,
    val localFile: File? = null,
)

data class TvPluginOffer(
    val id: String,
    val plugin: TvPlugin,
    val sender: String,
)

data class TvSyncPluginSummary(
    val id: String,
    val name: String,
)

data class TvPluginSyncOffer(
    val id: String,
    val sender: String,
    val plugins: List<TvSyncPluginSummary>,
)

data class TvPluginSettingOption(
    val value: String,
    val label: String,
)

data class TvPluginSettingDef(
    val key: String,
    val label: String,
    val type: String,
    val help: String,
    val defaultValue: String,
    val options: List<TvPluginSettingOption>,
)

/**
 * Represents a synced or installed Sonara JS plugin running directly on Android TV
 * inside QuickJS. Mirrors `apps/tvos/SonaraTV/TVPluginPackage.swift`.
 */
class TvPlugin private constructor(
    val id: String,
    val name: String,
    val version: String,
    val main: String,
    val files: Map<String, String>,
    val manifest: String,
    private val temporaryDirectory: File?,
    private val persistentRoot: File,
    initialSettings: Map<String, String>,
    initialStorage: JSONObject,
    var archiveBytes: ByteArray? = null,
    var relayHandle: String? = null,
    var supportsSignIn: Boolean = false,
    var supportsLyrics: Boolean = false,
    var supportedOps: Set<String> = emptySet(),
    var requiresSource: Boolean = false,
) {
    fun can(op: String): Boolean = op in supportedOps
    private val lock = ReentrantLock()
    private var settings: MutableMap<String, String> = LinkedHashMap(initialSettings)
    private var storageJson: String = initialStorage.toString()
    @Volatile
    private var active: Boolean = true
    @Volatile
    private var activeCancelHook: (() -> Unit)? = null

    val sessionOnly: Boolean get() = temporaryDirectory != null
    val dataDirectory: File get() = temporaryDirectory ?: File(persistentRoot, "data/$id")
    val valid: Boolean get() = lock.withLock { active }
    val archiveSize: Int get() = lock.withLock { archiveBytes?.size ?: 0 }

    val needsSession: Boolean
        get() = relayHandle != null || lock.withLock {
            settings.isNotEmpty() || storageJson != "{}"
        }

    val hasLoginState: Boolean
        get() = lock.withLock {
            if (storageJson != "{}") return@withLock true
            settings.keys.any { k ->
                k.contains("cookie", ignoreCase = true) ||
                    k.contains("token", ignoreCase = true) ||
                    k.contains("auth", ignoreCase = true) ||
                    k.contains("session", ignoreCase = true) ||
                    k.contains("password", ignoreCase = true)
            }
        }

    val networkHosts: List<String> by lazy {
        val perms = manifestObj.optJSONObject("permissions") ?: return@lazy emptyList()
        val arr = perms.optJSONArray("network") ?: return@lazy emptyList()
        val out = ArrayList<String>()
        for (i in 0 until minOf(arr.length(), 256)) {
            val value = arr.optString(i, "").trim().lowercase()
            if (value.isEmpty() || value.toByteArray(Charsets.UTF_8).size > 253) continue
            if (value.all {
                    it in 'a'..'z' || it in '0'..'9' || it == '.' || it == '-' || it == '*'
                }
            ) {
                out.add(value)
            }
        }
        out
    }

    val settingDefinitions: List<TvPluginSettingDef> by lazy {
        val arr = manifestObj.optJSONArray("settings") ?: return@lazy emptyList()
        val out = ArrayList<TvPluginSettingDef>()
        for (i in 0 until minOf(arr.length(), 64)) {
            val item = arr.optJSONObject(i) ?: continue
            val key = item.optString("key", "")
            if (key.isEmpty()) continue
            val optsArr = item.optJSONArray("options")
            val opts = ArrayList<TvPluginSettingOption>()
            if (optsArr != null) {
                for (j in 0 until minOf(optsArr.length(), 64)) {
                    val o = optsArr.optJSONObject(j) ?: continue
                    val v = o.optString("value", "")
                    if (v.isEmpty() && !o.has("value")) continue
                    opts.add(TvPluginSettingOption(v, o.optString("label", v)))
                }
            }
            val rawDefault = item.opt("default")
            val defaultVal = when (rawDefault) {
                is String -> rawDefault
                is Boolean -> if (rawDefault) "true" else "false"
                is Number -> rawDefault.toString()
                else -> ""
            }
            val type = when (item.optString("type", "text")) {
                "select", "boolean", "password", "text" -> item.optString("type")
                else -> "text"
            }
            out.add(
                TvPluginSettingDef(
                    key = key,
                    label = item.optString("label", key),
                    type = type,
                    help = item.optString("help", ""),
                    defaultValue = defaultVal,
                    options = opts,
                ),
            )
        }
        out
    }

    private val manifestObj: JSONObject by lazy {
        try {
            JSONObject(manifest)
        } catch (_: Throwable) {
            JSONObject()
        }
    }

    fun localCopy(): TvPlugin = TvPlugin(
        id = id,
        name = name,
        version = version,
        main = main,
        files = files,
        manifest = manifest,
        temporaryDirectory = null,
        persistentRoot = persistentRoot,
        initialSettings = emptyMap(),
        initialStorage = JSONObject(),
        archiveBytes = lock.withLock { archiveBytes?.copyOf() },
        relayHandle = null,
        supportsSignIn = supportsSignIn,
        supportsLyrics = supportsLyrics,
        requiresSource = relayHandle != null || requiresSource,
    )

    fun setCancelHook(hook: (() -> Unit)?) {
        lock.withLock { activeCancelHook = hook }
    }

    fun revoke(removeData: Boolean = true) {
        val hook: (() -> Unit)?
        lock.withLock {
            active = false
            archiveBytes = null
            hook = activeCancelHook
            activeCancelHook = null
            settings.clear()
            storageJson = "{}"
        }
        try {
            hook?.invoke()
        } catch (_: Throwable) {
        }
        if (sessionOnly || removeData) {
            runCatching { dataDirectory.deleteRecursively() }
        }
    }

    fun mergedSettings(): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        for (def in settingDefinitions) out[def.key] = def.defaultValue
        lock.withLock {
            if (!active) return emptyMap()
            out.putAll(settings)
        }
        return out
    }

    fun readStorage(): JSONObject = lock.withLock {
        if (!active) throw ConnectFailure("插件已停用")
        if (!sessionOnly && storageJson == "{}") {
            val file = File(dataDirectory, "storage.json")
            if (file.isFile && file.length() <= MAX_STORAGE_BYTES) {
                runCatching {
                    val parsed = JSONObject(file.readText(Charsets.UTF_8))
                    if (parsed.length() <= 4096) storageJson = parsed.toString()
                }
            }
        }
        JSONObject(storageJson)
    }

    fun updateStorage(values: JSONObject) {
        lock.withLock {
            if (!active) throw ConnectFailure("插件已停用")
            val serialized = values.toString()
            if (serialized.toByteArray(Charsets.UTF_8).size > MAX_STORAGE_BYTES) {
                throw ConnectFailure("插件存储空间超出限制")
            }
            storageJson = serialized
            if (sessionOnly) return
            runCatching {
                dataDirectory.mkdirs()
                val tmp = File(dataDirectory, "storage.json.tmp")
                tmp.writeText(serialized, Charsets.UTF_8)
                tmp.renameTo(File(dataDirectory, "storage.json"))
            }
        }
    }

    private fun settingsSnapshot(): Map<String, String> = lock.withLock { LinkedHashMap(settings) }

    fun moduleSource(name: String): String? {
        files[name]?.let { return it }
        for (suffix in listOf(".js", ".mjs")) {
            files[name + suffix]?.let { return it }
        }
        if (name.startsWith("./")) {
            files[name.removePrefix("./")]?.let { return it }
        }
        return null
    }

    suspend fun invokeRaw(
        op: String,
        args: JSONObject = JSONObject(),
        timeoutMs: Int = DEFAULT_TIMEOUT_MS,
        runtime: JsRuntime = QuickJsBridge,
    ): Any? {
        if (!valid) throw ConnectFailure("插件已停用")
        val inputJson = JSONObject()
            .put("op", op)
            .put("args", args)
            .put("entry", main)
            .toString()

        val rawBytes = withContext(pluginDispatcher) {
            if (!valid) throw ConnectFailure("插件已停用")
            val host = TvPluginHost(this@TvPlugin)
            try {
                runtime.run(
                    prelude = TvPluginPrelude.SOURCE.toByteArray(Charsets.UTF_8),
                    input = inputJson.toByteArray(Charsets.UTF_8),
                    callback = host,
                    timeoutMs = timeoutMs,
                )
            } finally {
                host.close()
            }
        } ?: throw ConnectFailure("插件运行失败或超时，请稍后重试。")

        if (!valid) throw ConnectFailure("插件已停用")
        val text = String(rawBytes, Charsets.UTF_8).trim()
        if (text.isEmpty() || text == "null") return null
        val value = try {
            JSONTokener(text).nextValue()
        } catch (_: Throwable) {
            throw ConnectFailure("插件没有返回有效结果。")
        }
        if (value is JSONObject) {
            val err = value.optJSONObject("__tvError")
            if (err != null) {
                throw ConnectFailure(err.optString("message", "插件运行失败。").ifEmpty { "插件运行失败。" })
            }
        }
        return if (value === JSONObject.NULL) null else value
    }

    suspend fun invoke(
        op: String,
        args: JSONObject = JSONObject(),
        timeoutMs: Int = DEFAULT_TIMEOUT_MS,
        runtime: JsRuntime = QuickJsBridge,
    ): JSONObject {
        val value = invokeRaw(op, args, timeoutMs, runtime)
        if (value is JSONObject) return value
        throw ConnectFailure("插件没有返回有效结果。")
    }

    suspend fun check(runtime: JsRuntime = QuickJsBridge): Boolean {
        val result = invoke("check", timeoutMs = 20_000, runtime = runtime)
        supportsSignIn = result.optBoolean("signIn", false)
        supportsLyrics = result.optBoolean("lyrics", false)
        val opsArr = result.optJSONArray("ops")
        if (opsArr != null) {
            val ops = LinkedHashSet<String>()
            for (i in 0 until opsArr.length()) {
                val op = opsArr.optString(i, "").trim()
                if (op.isNotEmpty()) ops.add(op)
            }
            supportedOps = ops
        }
        return result.optBoolean("ok", false)
    }

    suspend fun loadDiscover(runtime: JsRuntime = QuickJsBridge): TvDiscoverData {
        val playlists = LinkedHashMap<String, TvPluginPlaylist>()
        val albums = LinkedHashMap<String, TvPluginAlbum>()
        val tracks = LinkedHashMap<String, TvPluginSong>()

        if (can("playlists")) {
            runCatching { invokeRaw("playlists", JSONObject(), timeoutMs = 20_000, runtime = runtime) }
                .getOrNull()?.let { raw ->
                    for (p in parsePlaylistList(raw)) playlists.putIfAbsent(p.id, p)
                }
        }
        if (can("savedAlbums")) {
            runCatching { invokeRaw("savedAlbums", JSONObject().put("offset", 0), timeoutMs = 20_000, runtime = runtime) }
                .getOrNull()?.let { raw ->
                    for (a in parseAlbumList(raw)) albums.putIfAbsent(a.id, a)
                }
        }
        if (can("home")) {
            runCatching { invokeRaw("home", JSONObject(), timeoutMs = 25_000, runtime = runtime) }
                .getOrNull()?.let { raw ->
                    if (raw is JSONObject) {
                        val homeData = parseDiscoverFromHome(raw)
                        for (p in homeData.playlists) playlists.putIfAbsent(p.id, p)
                        for (a in homeData.albums) albums.putIfAbsent(a.id, a)
                        for (t in homeData.tracks) tracks.putIfAbsent(t.id, t)
                    }
                }
        }
        if (albums.isEmpty() && can("library")) {
            runCatching {
                invokeRaw("library", JSONObject().put("kind", "albums").put("offset", 0), timeoutMs = 20_000, runtime = runtime)
            }.getOrNull()?.let { raw ->
                for (a in parseAlbumList(raw)) albums.putIfAbsent(a.id, a)
            }
        }
        if (playlists.isEmpty() && albums.isEmpty() && can("browse")) {
            runCatching {
                invokeRaw("browse", JSONObject().put("page", ""), timeoutMs = 20_000, runtime = runtime)
            }.getOrNull()?.let { raw ->
                if (raw is JSONObject) {
                    val bData = parseDiscoverFromHome(raw)
                    for (p in bData.playlists) playlists.putIfAbsent(p.id, p)
                    for (a in bData.albums) albums.putIfAbsent(a.id, a)
                    for (t in bData.tracks) tracks.putIfAbsent(t.id, t)
                }
            }
        }
        return TvDiscoverData(
            playlists = playlists.values.toList(),
            albums = albums.values.toList(),
            tracks = tracks.values.toList(),
        )
    }

    suspend fun loadAlbumDetail(
        albumId: String,
        runtime: JsRuntime = QuickJsBridge,
    ): Pair<TvPluginAlbum?, List<TvPluginSong>> {
        if (!can("album")) throw ConnectFailure("此插件不支持读取专辑详情。")
        val res = invoke("album", JSONObject().put("id", albumId), timeoutMs = 25_000, runtime = runtime)
        return parseAlbumDetail(res)
    }

    suspend fun loadPlaylistDetail(
        playlistId: String,
        runtime: JsRuntime = QuickJsBridge,
    ): Pair<TvPluginPlaylist?, List<TvPluginSong>> {
        if (!can("playlist")) throw ConnectFailure("此插件不支持读取歌单详情。")
        val res = invoke("playlist", JSONObject().put("id", playlistId), timeoutMs = 25_000, runtime = runtime)
        return parsePlaylistDetail(res)
    }

    suspend fun searchCatalog(
        query: String,
        kind: String = "tracks",
        runtime: JsRuntime = QuickJsBridge,
    ): TvDiscoverData {
        val result = invoke(
            "search",
            JSONObject()
                .put("query", query.take(120))
                .put("kind", kind)
                .put("offset", 0),
            timeoutMs = 30_000,
            runtime = runtime,
        )
        return TvDiscoverData(
            playlists = parsePlaylistList(result.optJSONArray("playlists")),
            albums = parseAlbumList(result.optJSONArray("albums")),
            tracks = parseTrackList(result.optJSONArray("tracks")),
        )
    }

    suspend fun search(query: String, runtime: JsRuntime = QuickJsBridge): List<TvPluginSong> {
        val result = invoke(
            "search",
            JSONObject()
                .put("query", query.take(120))
                .put("kind", "tracks")
                .put("offset", 0),
            timeoutMs = 30_000,
            runtime = runtime,
        )
        if (!result.has("tracks")) throw ConnectFailure("插件未返回歌曲列表。")
        return parseTrackList(result.optJSONArray("tracks"))
    }

    /**
     * Resolves a direct online stream URL (plus custom HTTP headers!) or a local
     * decrypted file written inside this plugin's sandboxed `files/` directory.
     */
    suspend fun resolveStream(trackId: String, runtime: JsRuntime = QuickJsBridge): ResolvedPluginStream {
        val response = invoke(
            "stream",
            JSONObject().put("id", trackId),
            timeoutMs = 25_000,
            runtime = runtime,
        )
        val rawUrl = response.optString("url", "").trim()
        if (rawUrl.isEmpty() || rawUrl.toByteArray(Charsets.UTF_8).size > 4096) {
            throw ConnectFailure("此插件没有提供可用的音频地址。")
        }
        val uri = try {
            URI(rawUrl)
        } catch (_: Throwable) {
            throw ConnectFailure("插件返回的音频地址无效。")
        }
        val mime = response.optString("mimeType", "").trim().lowercase().ifEmpty {
            when (response.optString("type", "").trim().lowercase()) {
                "m4a", "mp4" -> "audio/mp4"
                "mp3" -> "audio/mpeg"
                "wav" -> "audio/wav"
                "flac" -> "audio/flac"
                "aac" -> "audio/aac"
                "ogg", "opus" -> "audio/ogg"
                "m3u8", "hls" -> "application/x-mpegURL"
                else -> ""
            }
        }
        val headers = LinkedHashMap<String, String>()
        response.optJSONObject("headers")?.let { hdr ->
            val keys = hdr.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val v = hdr.optString(k, "")
                if (k.isNotBlank() && v.isNotBlank() && !k.contains('\r') && !k.contains('\n') &&
                    !v.contains('\r') && !v.contains('\n')
                ) {
                    headers[k] = v
                }
            }
        }

        val scheme = uri.scheme?.lowercase().orEmpty()
        if (scheme == "https" || scheme == "http") {
            val host = uri.host?.lowercase().orEmpty()
            if (host.isEmpty() || uri.rawUserInfo != null) {
                throw ConnectFailure("插件返回的音频地址不受支持。")
            }
            val ipv4 = NetValidation.parseIpv4(host)
            if (ipv4 != null && !NetValidation.ipv4AllowedForDirect(ipv4[0], ipv4[1])) {
                throw ConnectFailure("插件返回的音频地址被安全策略拒绝。")
            }
            if (host == "localhost" || host == "::1" || host == "[::1]") {
                throw ConnectFailure("插件返回的音频地址被安全策略拒绝。")
            }
            return ResolvedPluginStream(url = rawUrl, headers = headers, mimeType = mime)
        }

        if (scheme == "file") {
            if (!uri.host.isNullOrEmpty()) throw ConnectFailure("插件本地音频地址无效。")
            val filesDir = File(dataDirectory, "files").canonicalFile
            val target = File(uri.path).canonicalFile
            val basePrefix = filesDir.path + File.separator
            if (!target.path.startsWith(basePrefix) || !target.isFile) {
                throw ConnectFailure("插件本地音频文件不存在或越界。")
            }
            val ext = target.extension.lowercase()
            if (ext !in setOf("m4a", "mp4", "mp3", "aac", "wav", "flac", "ogg", "opus", "webm", "aiff")) {
                throw ConnectFailure("插件本地音频格式不受支持。")
            }
            return ResolvedPluginStream(
                url = target.toURI().toString(),
                headers = emptyMap(),
                mimeType = mime,
                localFile = target,
            )
        }
        throw ConnectFailure("不支持的音频协议：$scheme")
    }

    /**
     * Fetches lyrics directly from the local TV plugin. Returns a raw LRC/YRC/QRC/JSON
     * string ready for `LrcParser.parse`, or null if unavailable.
     */
    suspend fun fetchLyrics(trackId: String, runtime: JsRuntime = QuickJsBridge): String? {
        if (!valid) return null
        return try {
            val res = invoke(
                "lyrics",
                JSONObject().put("id", trackId),
                timeoutMs = 15_000,
                runtime = runtime,
            )
            normalizePluginLyricsResponse(res)
        } catch (_: Throwable) {
            null
        }
    }

    companion object {
        private const val MAX_STORAGE_BYTES = 2 shl 20
        private const val MAX_PLUGINS = 12
        private const val MAX_ARCHIVE_TOTAL = 96L shl 20
        private const val DEFAULT_TIMEOUT_MS = 150_000
        private val ID_REGEX = Regex("""^[a-z0-9][a-z0-9._-]{0,63}$""")
        private val REL_IMPORT_REGEX = Regex("""(["'])(\.\.?/[^"'\r\n]+)\1""")

        private val pluginDispatcher = Executors.newSingleThreadExecutor { r ->
            Thread(r, "sonara-tv-qjs").apply { isDaemon = true }
        }.asCoroutineDispatcher()

        fun pluginRootDir(context: Context): File =
            File(context.filesDir, "sonara-tv-plugins")

        fun scratchRootDir(context: Context): File =
            File(context.cacheDir, "sonara-tv-sessions")

        fun cleanScratch(context: Context) {
            runCatching { scratchRootDir(context).deleteRecursively() }
        }

        /**
         * Deletes every synced session scratch directory and any legacy persisted plugin store.
         */
        fun purgeAll(context: Context) {
            purgeDirs(pluginRootDir(context), scratchRootDir(context))
        }

        internal fun purgeDirs(pluginRoot: File, scratchRoot: File) {
            runCatching { scratchRoot.deleteRecursively() }
            runCatching { pluginRoot.deleteRecursively() }
        }

        internal fun extractCoverUrl(obj: JSONObject?): String? {
            if (obj == null) return null
            val candidates = ArrayList<String>(8)
            for (key in listOf("imageUrl", "cover", "picUrl", "coverUrl")) {
                val v = obj.optString(key, "").trim()
                if (v.isNotEmpty()) candidates.add(v)
            }
            obj.optJSONObject("images")?.let { imgs ->
                for (key in listOf("large", "medium", "small", "url")) {
                    val v = imgs.optString(key, "").trim()
                    if (v.isNotEmpty()) candidates.add(v)
                }
            }
            obj.optJSONObject("album")?.let { al ->
                extractCoverUrl(al)?.let { candidates.add(it) }
            }
            return candidates.firstOrNull { it.startsWith("https://") || it.startsWith("http://") }
        }

        private fun extractArtists(obj: JSONObject): String {
            val single = obj.opt("artist")
            if (single is String && single.isNotBlank()) return single.trim()
            val arr = obj.optJSONArray("artists") ?: return ""
            return (0 until arr.length()).mapNotNull { j ->
                arr.optJSONObject(j)?.optString("name", "")?.trim()?.takeIf { it.isNotEmpty() }
            }.joinToString(", ")
        }

        internal fun parseTrackList(rows: JSONArray?, fallbackCover: String? = null): List<TvPluginSong> {
            if (rows == null) return emptyList()
            val seen = HashSet<String>()
            val out = ArrayList<TvPluginSong>()
            for (i in 0 until minOf(rows.length(), 200)) {
                val row = rows.optJSONObject(i) ?: continue
                val rawId = row.opt("id")?.toString().orEmpty()
                if (rawId.isEmpty() || rawId.toByteArray(Charsets.UTF_8).size > 200 || !seen.add(rawId)) continue
                val title = row.optString("name", "").ifEmpty { row.optString("title", "") }.trim()
                if (title.isEmpty()) continue
                val artist = extractArtists(row)
                val album = when (val al = row.opt("album")) {
                    is String -> al
                    is JSONObject -> al.optString("name", "")
                    else -> ""
                }
                val cover = extractCoverUrl(row) ?: fallbackCover
                val durationMs = (row.opt("duration") as? Number)?.toDouble()
                    ?: (row.opt("durationMs") as? Number)?.toDouble()
                    ?: 0.0
                out.add(
                    TvPluginSong(
                        id = rawId,
                        title = title.take(180),
                        artist = artist.take(120),
                        album = album.take(120),
                        coverUrl = cover,
                        durationSec = max(0.0, durationMs) / 1000.0,
                    ),
                )
            }
            return out
        }

        internal fun parsePlaylistList(raw: Any?): List<TvPluginPlaylist> {
            val arr = when (raw) {
                is JSONArray -> raw
                is JSONObject -> raw.optJSONArray("playlists") ?: raw.optJSONArray("items")
                else -> null
            } ?: return emptyList()
            val seen = HashSet<String>()
            val out = ArrayList<TvPluginPlaylist>()
            for (i in 0 until minOf(arr.length(), 200)) {
                val obj = arr.optJSONObject(i) ?: continue
                val id = obj.opt("id")?.toString().orEmpty().trim()
                val name = obj.optString("name", "").ifEmpty { obj.optString("title", "") }.trim()
                if (id.isEmpty() || name.isEmpty() || !seen.add(id)) continue
                val subtitle = obj.optString("subtitle", "").ifEmpty { obj.optString("description", "") }.trim()
                val owner = obj.optString("owner", "").trim()
                val trackCount = obj.optInt("trackCount", obj.optJSONArray("tracks")?.length() ?: 0).coerceAtLeast(0)
                out.add(
                    TvPluginPlaylist(
                        id = id,
                        name = name.take(160),
                        subtitle = subtitle.take(160),
                        owner = owner.take(80),
                        coverUrl = extractCoverUrl(obj),
                        trackCount = trackCount,
                    ),
                )
            }
            return out
        }

        internal fun parseAlbumList(raw: Any?): List<TvPluginAlbum> {
            val arr = when (raw) {
                is JSONArray -> raw
                is JSONObject -> raw.optJSONArray("albums") ?: raw.optJSONArray("items")
                else -> null
            } ?: return emptyList()
            val seen = HashSet<String>()
            val out = ArrayList<TvPluginAlbum>()
            for (i in 0 until minOf(arr.length(), 200)) {
                val obj = arr.optJSONObject(i) ?: continue
                val id = obj.opt("id")?.toString().orEmpty().trim()
                val name = obj.optString("name", "").ifEmpty { obj.optString("title", "") }.trim()
                if (id.isEmpty() || name.isEmpty() || !seen.add(id)) continue
                out.add(
                    TvPluginAlbum(
                        id = id,
                        name = name.take(160),
                        artist = extractArtists(obj).take(120),
                        coverUrl = extractCoverUrl(obj),
                        released = obj.optString("released", "").take(32),
                        trackCount = obj.optInt("trackCount", obj.optJSONArray("tracks")?.length() ?: 0).coerceAtLeast(0),
                    ),
                )
            }
            return out
        }

        internal fun parseDiscoverFromHome(home: JSONObject): TvDiscoverData {
            val playlists = LinkedHashMap<String, TvPluginPlaylist>()
            val albums = LinkedHashMap<String, TvPluginAlbum>()
            val tracks = LinkedHashMap<String, TvPluginSong>()
            val sections = home.optJSONArray("sections") ?: return TvDiscoverData()
            for (i in 0 until minOf(sections.length(), 64)) {
                val sec = sections.optJSONObject(i) ?: continue
                for (p in parsePlaylistList(sec.optJSONArray("playlists"))) {
                    playlists.putIfAbsent(p.id, p)
                }
                for (a in parseAlbumList(sec.optJSONArray("albums"))) {
                    albums.putIfAbsent(a.id, a)
                }
                for (t in parseTrackList(sec.optJSONArray("tracks"))) {
                    tracks.putIfAbsent(t.id, t)
                }
                val modes = sec.optJSONArray("modes")
                if (modes != null) {
                    for (j in 0 until minOf(modes.length(), 32)) {
                        val m = modes.optJSONObject(j) ?: continue
                        val pid = m.optString("playlist", "").trim()
                        val title = m.optString("title", "").trim()
                        if (pid.isNotEmpty() && title.isNotEmpty()) {
                            playlists.putIfAbsent(
                                pid,
                                TvPluginPlaylist(
                                    id = pid,
                                    name = title.take(160),
                                    subtitle = m.optString("subtitle", "").ifEmpty { m.optString("note", "") }.take(160),
                                    coverUrl = extractCoverUrl(m),
                                ),
                            )
                        }
                    }
                }
            }
            return TvDiscoverData(
                playlists = playlists.values.toList(),
                albums = albums.values.toList(),
                tracks = tracks.values.toList(),
            )
        }

        internal fun parseAlbumDetail(res: JSONObject): Pair<TvPluginAlbum?, List<TvPluginSong>> {
            val albumObj = res.optJSONObject("album")
            val album = if (albumObj != null) parseAlbumList(JSONArray().put(albumObj)).firstOrNull() else null
            val tracks = parseTrackList(res.optJSONArray("tracks"), fallbackCover = album?.coverUrl)
            return album to tracks
        }

        internal fun parsePlaylistDetail(res: JSONObject): Pair<TvPluginPlaylist?, List<TvPluginSong>> {
            val pl = parsePlaylistList(JSONArray().put(res)).firstOrNull()
            val tracks = parseTrackList(res.optJSONArray("tracks"), fallbackCover = pl?.coverUrl)
            return pl to tracks
        }

        fun safePath(path: String): Boolean {
            if (path.isEmpty() || path.toByteArray(Charsets.UTF_8).size > 240) return false
            if (path.startsWith("/") || path.contains('\u0000')) return false
            val parts = path.split('/')
            return parts.isNotEmpty() && parts.all { it.isNotEmpty() && it != "." && it != ".." }
        }

        private fun resolveRelative(specifier: String, fromDir: String): String? {
            val parts = ArrayList<String>()
            if (fromDir.isNotEmpty()) parts.addAll(fromDir.split('/'))
            for (part in specifier.split('/')) {
                when (part) {
                    "." -> Unit
                    ".." -> {
                        if (parts.isEmpty()) return null
                        parts.removeAt(parts.lastIndex)
                    }
                    else -> parts.add(part)
                }
            }
            return parts.joinToString("/")
        }

        /**
         * Rewrites relative module imports (`./lib/x.js`, `../a.js`) to bundle-root paths
         * so QuickJS can fetch every module via a flat lookup table.
         */
        fun rewriteImports(files: Map<String, String>): Map<String, String> {
            val out = LinkedHashMap<String, String>(files.size)
            for ((path, source) in files) {
                if (!path.endsWith(".js") && !path.endsWith(".mjs") && !path.endsWith(".mjs.js")) {
                    out[path] = source
                    continue
                }
                val slash = path.lastIndexOf('/')
                val dir = if (slash >= 0) path.substring(0, slash) else ""
                val rewritten = REL_IMPORT_REGEX.replace(source) { match ->
                    val quote = match.groupValues[1]
                    val spec = match.groupValues[2]
                    val resolved = resolveRelative(spec, dir) ?: return@replace match.value
                    quote + resolved + quote
                }
                out[path] = rewritten
            }
            return out
        }

        fun fromOffer(context: Context, offer: JSONObject, transfer: TvArchiveTransfer): TvPlugin? {
            if (!transfer.verified(offer)) return null
            val archive = try {
                TvArchive.parse(transfer.bytes(), offer)
            } catch (_: Throwable) {
                return null
            }
            return fromOfferAndArchive(
                persistentRoot = pluginRootDir(context),
                scratchRoot = scratchRootDir(context),
                offer = offer,
                archive = archive,
            )
        }

        internal fun fromOfferAndArchive(
            persistentRoot: File,
            scratchRoot: File,
            offer: JSONObject,
            archive: TvArchive,
        ): TvPlugin? {
            val id = offer.optString("id", "")
            val name = offer.optString("name", "")
            val version = offer.optString("version", "")
            if (!ID_REGEX.matches(id)) return null
            if (name.length !in 1..80 || version.length !in 1..32) return null
            if ((name + version + id).any { it.isISOControl() }) return null

            val main = offer.optString("main", "index.js").ifEmpty { "index.js" }
            if (!safePath(main) || (!main.endsWith(".js") && !main.endsWith(".mjs"))) return null
            if (archive.modules.size > 512 || !archive.modules.containsKey(main)) return null
            var totalBytes = 0L
            for ((path, text) in archive.modules) {
                if (!safePath(path) || text.contains('\u0000')) return null
                totalBytes += text.toByteArray(Charsets.UTF_8).size
                if (totalBytes > 4L shl 20) return null
            }
            if (archive.manifest.toByteArray(Charsets.UTF_8).size > 256 shl 10) return null

            val settingsMap = LinkedHashMap<String, String>()
            offer.optJSONObject("settings")?.let { sObj ->
                if (sObj.length() > 64) return null
                val keys = sObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = sObj.opt(k)?.toString().orEmpty()
                    if (k.toByteArray(Charsets.UTF_8).size > 80 || v.toByteArray(Charsets.UTF_8).size > 65536) {
                        return null
                    }
                    settingsMap[k] = v
                }
            }

            val storageObj = offer.optJSONObject("storage") ?: JSONObject()
            if (storageObj.toString().toByteArray(Charsets.UTF_8).size > MAX_STORAGE_BYTES) return null

            val relayHandle = offer.optString("relayHandle", "").takeIf { it.isNotEmpty() }
            if (relayHandle != null && id !in setOf("apple-music-catalog", "jdxb.apple-music")) {
                return null
            }

            val tempDir = File(scratchRoot, UUID.randomUUID().toString())
            return TvPlugin(
                id = id,
                name = name,
                version = version,
                main = main,
                files = rewriteImports(archive.modules),
                manifest = archive.manifest,
                temporaryDirectory = tempDir,
                persistentRoot = persistentRoot,
                initialSettings = settingsMap,
                initialStorage = storageObj,
                archiveBytes = archive.bytes,
                relayHandle = relayHandle,
            )
        }

        private fun storeFile(context: Context): File = File(pluginRootDir(context), "plugins.json")

        private fun loadStoredSettings(persistentRoot: File, id: String): Map<String, String> {
            val file = File(persistentRoot, "data/$id/settings.json")
            if (!file.isFile || file.length() > 1 shl 20) return emptyMap()
            return runCatching {
                val obj = JSONObject(file.readText(Charsets.UTF_8))
                val out = LinkedHashMap<String, String>()
                val keys = obj.keys()
                while (keys.hasNext() && out.size < 64) {
                    val k = keys.next()
                    out[k] = obj.optString(k, "")
                }
                out
            }.getOrDefault(emptyMap())
        }

        fun loadInstalled(context: Context): List<TvPlugin> {
            val root = pluginRootDir(context)
            val file = storeFile(context)
            if (!file.isFile || file.length() > 200L shl 20) return emptyList()
            return runCatching {
                val arr = JSONArray(file.readText(Charsets.UTF_8))
                val out = ArrayList<TvPlugin>()
                for (i in 0 until minOf(arr.length(), MAX_PLUGINS)) {
                    val rec = arr.optJSONObject(i) ?: continue
                    val id = rec.optString("id", "")
                    val name = rec.optString("name", "")
                    val version = rec.optString("version", "")
                    val main = rec.optString("main", "index.js")
                    val manifest = rec.optString("manifest", "{}")
                    val filesObj = rec.optJSONObject("files") ?: continue
                    val files = LinkedHashMap<String, String>()
                    val fKeys = filesObj.keys()
                    while (fKeys.hasNext()) {
                        val k = fKeys.next()
                        files[k] = filesObj.optString(k, "")
                    }
                    val savedSettings = LinkedHashMap<String, String>()
                    rec.optJSONObject("settings")?.let { s ->
                        val sKeys = s.keys()
                        while (sKeys.hasNext()) {
                            val k = sKeys.next()
                            savedSettings[k] = s.optString(k, "")
                        }
                    }
                    savedSettings.putAll(loadStoredSettings(root, id))
                    val archiveB64 = rec.optString("archive", "")
                    val archiveBytes = if (archiveB64.isNotEmpty()) Base64Compat.decode(archiveB64) else null
                    out.add(
                        TvPlugin(
                            id = id,
                            name = name,
                            version = version,
                            main = main,
                            files = rewriteImports(files),
                            manifest = manifest,
                            temporaryDirectory = null,
                            persistentRoot = root,
                            initialSettings = savedSettings,
                            initialStorage = JSONObject(),
                            archiveBytes = archiveBytes,
                            supportsSignIn = rec.optBoolean("signIn", false),
                            supportsLyrics = rec.optBoolean("lyrics", false),
                            requiresSource = rec.optBoolean("requiresSource", false),
                        ),
                    )
                }
                out
            }.getOrDefault(emptyList())
        }

        fun saveInstalled(context: Context, plugins: List<TvPlugin>) {
            val persistent = plugins.filter { !it.sessionOnly }
            if (persistent.size > MAX_PLUGINS) throw ConnectFailure("插件数量已达上限")
            val totalArchive = persistent.sumOf { it.archiveSize.toLong() }
            if (totalArchive > MAX_ARCHIVE_TOTAL) throw ConnectFailure("电视插件总大小超过 96 MB。")

            val arr = JSONArray()
            for (plugin in persistent) {
                val filesObj = JSONObject()
                for ((k, v) in plugin.files) filesObj.put(k, v)
                val settingsObj = JSONObject()
                for ((k, v) in plugin.settingsSnapshot()) settingsObj.put(k, v)
                val rec = JSONObject()
                    .put("id", plugin.id)
                    .put("name", plugin.name)
                    .put("version", plugin.version)
                    .put("main", plugin.main)
                    .put("files", filesObj)
                    .put("manifest", plugin.manifest)
                    .put("settings", settingsObj)
                    .put("signIn", plugin.supportsSignIn)
                    .put("lyrics", plugin.supportsLyrics)
                    .put("requiresSource", plugin.requiresSource)
                plugin.lock.withLock { plugin.archiveBytes }?.let { bytes ->
                    rec.put("archive", Base64Compat.encode(bytes))
                }
                arr.put(rec)
            }
            val text = arr.toString()
            if (text.toByteArray(Charsets.UTF_8).size > 200L shl 20) {
                throw ConnectFailure("插件空间不足，请先移除其他插件。")
            }
            val dir = pluginRootDir(context)
            dir.mkdirs()
            val target = storeFile(context)
            val tmp = File(dir, "plugins.json.tmp")
            tmp.writeText(text, Charsets.UTF_8)
            tmp.renameTo(target)
        }

        fun normalizePluginLyricsResponse(res: JSONObject): String? {
            if (res.has("lines") && res.optJSONArray("lines") != null) {
                return res.toString()
            }
            val format = res.optString("format", "").trim().lowercase()
            val text = res.optString("text", "")
            val tr = res.optString("translation", "")
            if (format.isNotEmpty() && text.isNotEmpty()) {
                return if (tr.isNotEmpty() && (format == "lrc" || format == "elrc")) {
                    JSONObject().put("lrc", text).put("translation", tr).toString()
                } else {
                    text
                }
            }
            val lrc = res.optString("lrc", "")
            if (lrc.isNotEmpty()) {
                return if (tr.isNotEmpty()) {
                    JSONObject().put("lrc", lrc).put("translation", tr).toString()
                } else {
                    lrc
                }
            }
            return null
        }
    }
}
