// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ConnectTransport.swift with pinned TLS and OkHttp streaming.

package com.sw1m813.sonara.tv.connect

import android.content.Context
import okhttp3.Call
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

data class ConnectPeer(
    val address: ConnectAddress,
    val id: String,
    val name: String,
    val pin: String,
    val token: String,
    val clientId: String,
) {
    fun toJsonObject(): JSONObject = JSONObject()
        .put("address", JSONObject().put("host", address.host).put("port", address.port))
        .put("id", id)
        .put("name", name)
        .put("pin", pin)
        .put("token", token)
        .put("clientID", clientId)

    companion object {
        fun fromJsonObject(obj: JSONObject): ConnectPeer? {
            val addrObj = obj.optJSONObject("address") ?: return null
            val host = addrObj.optString("host", "")
            val port = addrObj.optInt("port", -1)
            val id = obj.optString("id", "")
            val name = obj.optString("name", "")
            val pin = obj.optString("pin", "")
            val token = obj.optString("token", "")
            val clientId = obj.optString("clientID", "")
            return ConnectPeer(ConnectAddress(host, port), id, name, pin, token, clientId)
        }
    }
}

class PeerStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("sonara_tv_connect", Context.MODE_PRIVATE)

    fun loadAll(): List<ConnectPeer> {
        val raw = prefs.getString(KEY_PEERS, null) ?: return emptyList()
        val failure = ConnectFailure("无法读取配对，请重新打开 Sonara")
        val root = try {
            JSONObject(raw)
        } catch (_: Exception) {
            throw failure
        }
        val selected = ConnectPeer.fromJsonObject(root) ?: throw failure
        val peers = ArrayList<ConnectPeer>()
        peers.add(selected)
        val others = root.optJSONArray("others")
        if (others != null) {
            for (i in 0 until others.length()) {
                val item = others.optJSONObject(i)?.let(ConnectPeer::fromJsonObject) ?: throw failure
                peers.add(item)
            }
        }
        val seen = HashSet<String>()
        for (peer in peers) {
            if (!peer.address.valid ||
                peer.id.isEmpty() ||
                !seen.add(peer.id) ||
                peer.clientId.isEmpty() ||
                peer.pin.length != 64 || !NetValidation.isHex(peer.pin) ||
                peer.token.length != 64 || !NetValidation.isHex(peer.token)
            ) {
                throw failure
            }
        }
        return peers
    }

    fun save(selected: ConnectPeer, others: List<ConnectPeer>) {
        val root = selected.toJsonObject()
        if (others.isNotEmpty()) {
            val arr = JSONArray()
            for (peer in others) arr.put(peer.toJsonObject())
            root.put("others", arr)
        }
        val ok = prefs.edit().putString(KEY_PEERS, root.toString()).commit()
        if (!ok) throw ConnectFailure("无法保存配对，请检查可用空间")
    }

    fun remove(): Boolean = prefs.edit().remove(KEY_PEERS).commit()

    companion object {
        private const val KEY_PEERS = "peer.v1"
    }
}

/**
 * Leaf certificate SHA-256 pinning for Connect v1 LAN TLS.
 * Only /pair/request may start with expectedPin == null; the UI displays the
 * captured fingerprint for user confirmation before transmitting a pairing code.
 */
class PinnedTrustManager(initialPin: String?) : X509TrustManager {
    private val lock = Any()
    private var expectedPin: String? = initialPin?.lowercase()

    val fingerprint: String?
        get() = synchronized(lock) { expectedPin }

    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        throw CertificateException("Client certificates not supported")
    }

    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        if (chain.isNullOrEmpty()) throw CertificateException("Empty server certificate chain")
        val leaf = chain[0]
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(leaf.encoded)
            .joinToString("") { "%02x".format(it) }
        val matches = synchronized(lock) {
            if (expectedPin == null) {
                expectedPin = digest
            }
            val expected = expectedPin!!
            MessageDigest.isEqual(
                digest.toByteArray(Charsets.US_ASCII),
                expected.toByteArray(Charsets.US_ASCII),
            )
        }
        if (!matches) throw CertificateException("Certificate fingerprint mismatch")
    }

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}

data class RelayProgress(
    val file: File? = null,
    val pcmChannels: Int? = null,
    val totalFrames: Int = 0,
    val availableFrames: Int = 0,
    val receivedBytes: Long = 0L,
    val expectedBytes: Long? = null,
    val fraction: Double = 0.0,
    val complete: Boolean = false,
    val failure: Throwable? = null,
)

/**
 * Writes an incoming Connect audio stream synchronously to a temp file in `cacheDir/relay/`.
 * Notifies any waiting reader (e.g. ProgressiveWavDataSource) immediately on new bytes,
 * completion, or failure.
 */
class RelayWriter(
    private val track: ConnectTrack,
    private val relayDir: File,
) {
    private val lock = Object()
    @Volatile
    private var published = RelayProgress()
    private var header = ByteArray(0)
    private var received = 0L
    private var expected: Long? = null
    private var createdFile: File? = null
    private var output: FileOutputStream? = null
    private var isWavStream = false
    @Volatile
    private var cancelled = false

    val progress: RelayProgress get() = published

    fun waitForUpdate(afterReceivedBytes: Long, timeoutMs: Long = 500L) {
        synchronized(lock) {
            val state = published
            if (state.complete || state.failure != null || cancelled || state.receivedBytes > afterReceivedBytes) {
                return
            }
            try {
                lock.wait(timeoutMs)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
    }

    fun wakeReaders() {
        synchronized(lock) { lock.notifyAll() }
    }

    fun streamFrom(response: Response) {
        try {
            val code = response.code
            if (code != 200 && code != 206) {
                throw track.failure(code, response.header("X-Sonara-Relay-Error"))
            }
            val encoding = response.header("Content-Encoding")
            if (encoding != null && !encoding.equals("identity", ignoreCase = true)) {
                throw INCOMPLETE
            }
            val contentLengthHeader = response.header("Content-Length")
            if (contentLengthHeader != null) {
                val len = contentLengthHeader.toLongOrNull() ?: throw INCOMPLETE
                if (len <= 0L) throw INCOMPLETE
                expected = len
            } else {
                val bodyLen = response.body?.contentLength() ?: -1L
                if (bodyLen >= 0L) expected = bodyLen
            }
            val range = response.header("Content-Range")
            if (code == 206) {
                if (range == null) throw INCOMPLETE
                val totalLen = range.substringAfterLast('/', "").toLongOrNull() ?: throw INCOMPLETE
                if (totalLen <= 0L) throw INCOMPLETE
                if (totalLen > ConnectTrack.MAX_RELAY_BYTES) throw track.failure(413)
                if (range != "bytes 0-${totalLen - 1}/$totalLen" || (expected != null && expected != totalLen)) {
                    throw INCOMPLETE
                }
                expected = totalLen
            } else if (range != null) {
                throw INCOMPLETE
            }
            expected?.let {
                if (it > ConnectTrack.MAX_RELAY_BYTES) throw track.failure(413)
            }

            val ext = track.audioExtension(response.header("Content-Type"))
            isWavStream = (ext == "wav")
            if (!relayDir.exists() && !relayDir.mkdirs()) {
                throw ConnectFailure("无法创建临时音频目录，请检查可用空间。")
            }
            val file = File(relayDir, "sonara-tv-${UUID.randomUUID()}.$ext")
            val fos = FileOutputStream(file)
            synchronized(lock) {
                if (cancelled) {
                    fos.close()
                    file.delete()
                    return
                }
                createdFile = file
                output = fos
                published = published.copy(file = file, expectedBytes = expected)
                lock.notifyAll()
            }

            val body = response.body ?: throw INCOMPLETE
            val input = body.byteStream()
            val buf = ByteArray(16 * 1024)
            while (true) {
                if (cancelled) throw IOException("Cancelled")
                val read = input.read(buf)
                if (read < 0) break
                if (read == 0) continue
                append(buf, read)
            }

            synchronized(lock) {
                if (cancelled) return
                val exp = expected
                val state = published
                if (received <= 0L || (exp != null && received != exp) || (!track.isLocal && isWavStream && state.pcmChannels == null)) {
                    throw INCOMPLETE
                }
                output?.flush()
                output?.close()
                output = null
                published = state.copy(
                    receivedBytes = received,
                    expectedBytes = exp ?: received,
                    fraction = 1.0,
                    complete = true,
                )
                lock.notifyAll()
            }
        } catch (t: Throwable) {
            if (!cancelled) {
                fail(t)
            }
            discardFile()
        }
    }

    private fun append(chunk: ByteArray, length: Int) {
        if (length.toLong() > ConnectTrack.MAX_RELAY_BYTES - received) {
            throw track.failure(413)
        }
        var pcmChannels = published.pcmChannels
        var totalFrames = published.totalFrames
        var exp = expected
        if (isWavStream && header.size < 44) {
            val need = minOf(44 - header.size, length)
            header = header.copyOf(header.size + need)
            System.arraycopy(chunk, 0, header, header.size - need, need)
            if (header.size == 44) {
                val parsed = inspectHeader(header)
                if (parsed != null) {
                    val (size, ch) = parsed
                    if (exp != null && size != exp) throw INCOMPLETE
                    exp = size
                    expected = size
                    pcmChannels = ch
                    totalFrames = ((size - 44L) / (ch * 2L)).toInt()
                }
            }
        }
        val end = received + length
        if (exp != null && end > exp) throw INCOMPLETE
        val fos = synchronized(lock) {
            if (cancelled) throw IOException("Cancelled")
            output ?: throw INCOMPLETE
        }
        fos.write(chunk, 0, length)
        received = end
        val availableFrames = if (pcmChannels != null && received >= 44L) {
            ((received - 44L) / (pcmChannels * 2L)).toInt()
        } else {
            0
        }
        val fraction = if (exp != null && exp > 0L) (received.toDouble() / exp.toDouble()).coerceIn(0.0, 1.0) else 0.0
        synchronized(lock) {
            if (cancelled) return
            published = published.copy(
                pcmChannels = pcmChannels,
                totalFrames = totalFrames,
                availableFrames = availableFrames,
                receivedBytes = received,
                expectedBytes = exp,
                fraction = fraction,
            )
            lock.notifyAll()
        }
    }

    /** Returns Pair(totalFileSize, channels) for canonical 44-byte 48kHz 16-bit PCM WAV. */
    private fun inspectHeader(h: ByteArray): Pair<Long, Int>? {
        val dataLen = ((h[40].toLong() and 0xFFL)) or
            ((h[41].toLong() and 0xFFL) shl 8) or
            ((h[42].toLong() and 0xFFL) shl 16) or
            ((h[43].toLong() and 0xFFL) shl 24)
        val size = 44L + dataLen
        try {
            ConnectTrack.validatePluginPCM(h, size)
        } catch (e: ConnectFailure) {
            if (track.isLocal) return null
            throw e
        }
        val channels = h[22].toInt() and 0xFF
        return size to channels
    }

    fun fail(error: Throwable) {
        synchronized(lock) {
            if (published.failure != null || published.complete) return
            published = published.copy(failure = error)
            lock.notifyAll()
        }
        try {
            output?.close()
        } catch (_: Exception) {
        } finally {
            output = null
        }
    }

    fun cancel() {
        cancelled = true
        fail(ConnectFailure("已取消"))
        discardFile()
    }

    private fun discardFile() {
        val toDelete: File?
        synchronized(lock) {
            try {
                output?.close()
            } catch (_: Exception) {
            } finally {
                output = null
            }
            toDelete = createdFile
            createdFile = null
        }
        toDelete?.delete()
    }

    companion object {
        private val INCOMPLETE = ConnectFailure("音频文件接收不完整，请重试")
    }
}

class RelayAsset internal constructor(
    val track: ConnectTrack,
    private val writer: RelayWriter,
    private val call: Call,
) {
    val progress: RelayProgress get() = writer.progress
    val complete: Boolean get() = writer.progress.complete
    val failure: Throwable? get() = writer.progress.failure
    val fraction: Double get() = writer.progress.fraction

    fun waitForUpdate(afterReceivedBytes: Long, timeoutMs: Long = 500L) {
        writer.waitForUpdate(afterReceivedBytes, timeoutMs)
    }

    fun cancel() {
        writer.cancel()
        call.cancel()
    }
}

class ConnectTransport(
    val address: ConnectAddress,
    pin: String?,
    cacheDir: File,
) {
    private val trustManager = PinnedTrustManager(pin)
    private val relayDir = File(cacheDir, "relay")
    private val streamExecutor = Executors.newCachedThreadPool()
    private val client: OkHttpClient

    val fingerprint: String? get() = trustManager.fingerprint

    init {
        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf<TrustManager>(trustManager), SecureRandom())
        client = OkHttpClient.Builder()
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier(HostnameVerifier { _, _ -> true })
            .followRedirects(false)
            .followSslRedirects(false)
            .cache(null)
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .writeTimeout(10, TimeUnit.SECONDS)
            .pingInterval(20, TimeUnit.SECONDS)
            .build()
    }

    fun close() {
        val pool = client.connectionPool
        val dispatcher = client.dispatcher
        streamExecutor.shutdownNow()
        Thread {
            try {
                dispatcher.cancelAll()
                pool.evictAll()
            } catch (_: Throwable) {
            }
        }.apply { isDaemon = true }.start()
    }

    fun pairRequest(clientId: String, code: String? = null): JSONObject {
        val path = if (code == null) "/pair/request" else "/pair"
        val bodyJson = JSONObject()
            .put("deviceName", "Sonara · Android TV")
            .put("deviceId", clientId)
        if (code != null) {
            if (fingerprint == null || !ConnectInvitation.validCode(code)) {
                throw ConnectFailure("请输入六位配对码")
            }
            bodyJson.put("code", code)
        }
        val req = Request.Builder()
            .url(address.urlString(path))
            .post(bodyJson.toString().toRequestBody(JSON_MEDIA_TYPE))
            .build()
        client.newCall(req).execute().use { response ->
            when (response.code) {
                200 -> Unit
                401 -> throw ConnectFailure("配对码错误或已过期")
                429 -> throw ConnectFailure("配对请求过多，请稍后重试")
                else -> throw ConnectFailure("连接失败，请检查来源设备上的 Sonara Connect")
            }
            val bytes = response.body?.bytes() ?: throw ConnectFailure("来源设备响应为空")
            if (bytes.size > 32 * 1024) throw ConnectFailure("来源设备响应过大")
            return try {
                JSONObject(String(bytes, Charsets.UTF_8))
            } catch (_: Exception) {
                throw ConnectFailure("无法解析来源设备响应")
            }
        }
    }

    fun openWebSocket(token: String, listener: WebSocketListener): WebSocket {
        val req = Request.Builder()
            .url(address.urlString("/ws", websocket = true))
            .header("Authorization", "Bearer $token")
            .build()
        return client.newWebSocket(req, listener)
    }

    fun openAudio(track: ConnectTrack, token: String, prefetch: Boolean): RelayAsset {
        if (fingerprint == null) throw ConnectFailure("请重新配对来源设备")
        val streamId = track.streamId ?: throw ConnectFailure("这首歌没有可接力的音频。")
        val builder = Request.Builder()
            .url(address.urlString("/stream/$streamId"))
            .header("Authorization", "Bearer $token")
            .header("Accept-Encoding", "identity")
        val streamClient = if (track.isLocal) {
            builder.header("Range", "bytes=0-${ConnectTrack.MAX_RELAY_BYTES}")
            client.newBuilder()
                .readTimeout(120, TimeUnit.SECONDS)
                .build()
        } else {
            builder.header("Accept", "audio/wav, audio/*;q=0.9")
            client.newBuilder()
                .readTimeout(60, TimeUnit.SECONDS)
                .build()
        }
        val writer = RelayWriter(track, relayDir)
        val call = streamClient.newCall(builder.build())
        val asset = RelayAsset(track, writer, call)
        streamExecutor.execute {
            try {
                call.execute().use { response -> writer.streamFrom(response) }
            } catch (t: Throwable) {
                if (!call.isCanceled()) writer.fail(t)
            }
        }
        return asset
    }

    fun artwork(track: ConnectTrack, token: String): ByteArray {
        val streamId = track.streamId ?: throw ConnectFailure("这首歌没有可用的封面。")
        val req = Request.Builder()
            .url(address.urlString("/artwork/$streamId"))
            .header("Authorization", "Bearer $token")
            .build()
        val artClient = client.newBuilder().readTimeout(20, TimeUnit.SECONDS).build()
        artClient.newCall(req).execute().use { response ->
            if (response.code != 200) throw track.failure(response.code)
            val body = response.body ?: throw ConnectFailure("封面为空")
            val input = body.byteStream()
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(8192)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                if (out.size() + n > 8 shl 20) throw ConnectFailure("封面为空或超过 8 MB")
                out.write(buf, 0, n)
            }
            val result = out.toByteArray()
            if (result.isEmpty()) throw ConnectFailure("封面为空或超过 8 MB")
            return result
        }
    }

    fun lyrics(track: ConnectTrack, token: String): String? {
        val streamId = track.streamId ?: return null
        val req = Request.Builder()
            .url(address.urlString("/lyrics/$streamId"))
            .header("Authorization", "Bearer $token")
            .build()
        val lyricClient = client.newBuilder().readTimeout(10, TimeUnit.SECONDS).build()
        return try {
            lyricClient.newCall(req).execute().use { response ->
                if (response.code != 200) return@use null
                val body = response.body ?: return@use null
                val input = body.byteStream()
                val out = java.io.ByteArrayOutputStream()
                val buf = ByteArray(4096)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    if (out.size() + n > 512 * 1024) return@use null
                    out.write(buf, 0, n)
                }
                val text = String(out.toByteArray(), Charsets.UTF_8).trim()
                if (text.isEmpty()) null else text
            }
        } catch (_: Throwable) {
            null
        }
    }

    companion object {
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

        fun cleanupRelayCache(cacheDir: File) {
            val dir = File(cacheDir, "relay")
            if (dir.isDirectory) {
                dir.listFiles()?.forEach { it.delete() }
            }
        }
    }
}
