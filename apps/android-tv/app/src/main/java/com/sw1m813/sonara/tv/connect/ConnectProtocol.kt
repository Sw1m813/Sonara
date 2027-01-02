// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ConnectProtocol.swift (Connect v1).

package com.sw1m813.sonara.tv.connect

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

class ConnectFailure(override val message: String) : Exception(message)

object ConnectHello {
    /**
     * pluginDirect announces L1 handoff support: the television opens an HTTPS
     * URL supplied by the source instead of receiving decoded PCM from it.
     */
    /**
     * `l3Stream` / `pluginRelay` stay in capabilities strictly so unmodified
     * Phone/Desktop Sonara clients unlock `sendTVPlugin` via `_relayPeer`.
     * Android TV itself never pulls audio from the phone; it executes synced
     * plugins locally with their synced login state.
     */
    val CAPABILITIES: List<String> = listOf(
        "l3Stream",
        "artworkProxy",
        "lyricsProxy",
        "pluginRelay",
        "pluginDirect",
        "tvPlugin",
    )

    fun canRelayPlugins(hello: JSONObject): Boolean {
        val arr = hello.optJSONArray("capabilities") ?: return false
        var hasRelay = false
        var hasStream = false
        for (i in 0 until arr.length()) {
            when (arr.optString(i)) {
                "pluginRelay" -> hasRelay = true
                "l3Stream" -> hasStream = true
            }
        }
        return hasRelay && hasStream
    }

    fun supportsTvPlugin(hello: JSONObject): Boolean {
        val arr = hello.optJSONArray("capabilities") ?: return false
        for (i in 0 until arr.length()) {
            if (arr.optString(i) == "tvPlugin") return true
        }
        return false
    }
}

internal object NetValidation {
    fun isHex(s: String): Boolean = s.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }

    fun isAsciiAlphaNum(c: Char): Boolean = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9'

    /**
     * Strict IPv4 literal parser (no shorthand like `127.1` or integer notation).
     * Returns 4 unsigned byte values in 0..255 or null.
     */
    fun parseIpv4(host: String): IntArray? {
        val parts = host.split('.')
        if (parts.size != 4) return null
        val out = IntArray(4)
        for (i in 0 until 4) {
            val part = parts[i]
            if (part.isEmpty() || part.length > 3) return null
            if (part.length > 1 && part[0] == '0') return null
            if (!part.all { it in '0'..'9' }) return null
            val v = part.toIntOrNull() ?: return null
            if (v !in 0..255) return null
            out[i] = v
        }
        return out
    }

    /**
     * Strict RFC 4291 IPv6 literal parser supporting `::` compression and
     * embedded IPv4 tail. Returns 16 bytes (0..255) or null.
     */
    fun parseIpv6(rawHost: String): IntArray? {
        val host = if (rawHost.startsWith("[") && rawHost.endsWith("]")) {
            rawHost.substring(1, rawHost.length - 1)
        } else {
            rawHost
        }
        if (host.isEmpty() || !host.contains(':')) return null
        if (host.contains('%')) return null // reject zone IDs
        val doubleColonSplit = host.split("::")
        if (doubleColonSplit.size > 2) return null

        val hasCompression = doubleColonSplit.size == 2
        val leftParts = if (doubleColonSplit[0].isEmpty()) emptyList() else doubleColonSplit[0].split(':')
        val rightParts = if (hasCompression && doubleColonSplit[1].isNotEmpty()) {
            doubleColonSplit[1].split(':')
        } else {
            emptyList()
        }

        val bytes = ArrayList<Int>(16)

        val leftBytes = ArrayList<Int>()
        for (part in leftParts) {
            if (part.contains('.')) {
                if (hasCompression || part != leftParts.last()) return null
                val ipv4 = parseIpv4(part) ?: return null
                leftBytes.addAll(ipv4.toList())
            } else {
                if (part.isEmpty() || part.length > 4 || !isHex(part)) return null
                val v = part.toInt(16)
                leftBytes.add((v ushr 8) and 0xFF)
                leftBytes.add(v and 0xFF)
            }
        }

        val rightBytes = ArrayList<Int>()
        for (part in rightParts) {
            if (part.contains('.')) {
                if (part != rightParts.last()) return null
                val ipv4 = parseIpv4(part) ?: return null
                rightBytes.addAll(ipv4.toList())
            } else {
                if (part.isEmpty() || part.length > 4 || !isHex(part)) return null
                val v = part.toInt(16)
                rightBytes.add((v ushr 8) and 0xFF)
                rightBytes.add(v and 0xFF)
            }
        }

        if (hasCompression) {
            val missing = 16 - leftBytes.size - rightBytes.size
            if (missing < 2 || missing % 2 != 0) return null
            bytes.addAll(leftBytes)
            repeat(missing) { bytes.add(0) }
            bytes.addAll(rightBytes)
        } else {
            if (leftBytes.size != 16) return null
            bytes.addAll(leftBytes)
        }
        return if (bytes.size == 16) bytes.toIntArray() else null
    }

    fun isLanIpv4(host: String): Boolean {
        val b = parseIpv4(host) ?: return false
        return b[0] == 10 || (b[0] == 172 && b[1] in 16..31) || (b[0] == 192 && b[1] == 168)
    }

    fun isValidDnsLabel(label: String): Boolean =
        label.length in 1..63 &&
            label.first() != '-' &&
            label.last() != '-' &&
            label.all { isAsciiAlphaNum(it) || it == '-' }

    fun ipv4AllowedForDirect(b0: Int, b1: Int): Boolean =
        b0 != 0 && b0 != 127 && !(b0 == 169 && b1 == 254) && b0 < 224
}

/**
 * Mirrors discovery.dart. A beacon is a hint, never a trusted pairing record.
 */
data class NearbySource(
    val id: String,
    val name: String,
    val host: String,
    val port: Int,
    val pin: String,
) {
    companion object {
        const val PACKET_LIMIT = 2048
        private val PREFIX = "YPMC1:".toByteArray(Charsets.UTF_8)

        fun parse(packet: ByteArray, sender: String): NearbySource? {
            if (packet.size > PACKET_LIMIT || packet.size <= PREFIX.size) return null
            for (i in PREFIX.indices) {
                if (packet[i] != PREFIX[i]) return null
            }
            val ip = NetValidation.parseIpv4(sender) ?: return null
            if (ip[0] == 127 || (ip[0] == 169 && ip[1] == 254)) return null

            val jsonText = String(packet, PREFIX.size, packet.size - PREFIX.size, Charsets.UTF_8)
            val obj = try {
                JSONObject(jsonText)
            } catch (_: Exception) {
                return null
            }
            if (obj.optString("svc") != "_ypmconnect._tcp") return null
            if (obj.optInt("pv", -1) != 1) return null
            val port = obj.optInt("port", -1)
            if (!ConnectAddress(sender, port).valid) return null

            val id = obj.optString("id", "")
            val idBytes = id.toByteArray(Charsets.UTF_8)
            if (idBytes.size !in 1..128 || !id.all {
                    NetValidation.isAsciiAlphaNum(it) || it == '-' || it == '_' || it == '.'
                }
            ) return null

            val fp = obj.optString("fp", "")
            if (fp.length != 64 || !NetValidation.isHex(fp)) return null

            val rawName = obj.optString("name", "")
            if (rawName.toByteArray(Charsets.UTF_8).size > 160) return null
            if (rawName.any { it.isISOControl() || it == '\n' || it == '\r' || it == '/' || it == '\\' }) {
                return null
            }
            val name = rawName.trim()
            if (name.isEmpty()) return null
            return NearbySource(
                id = id,
                name = name,
                host = sender,
                port = port,
                pin = fp.lowercase(),
            )
        }
    }
}

data class ConnectAddress(val host: String, val port: Int) {
    val valid: Boolean
        get() {
            if (port !in 1..65535) return false
            val utf8 = host.toByteArray(Charsets.UTF_8)
            if (utf8.size !in 1..253 || utf8.contains(0)) return false

            NetValidation.parseIpv4(host)?.let { b ->
                val ip = (b[0] shl 24) or (b[1] shl 16) or (b[2] shl 8) or b[3]
                return (ip ushr 24) == 10 ||
                    (ip ushr 20) == 0xAC1 ||
                    (ip ushr 16) == 0xC0A8 ||
                    (ip ushr 16) == 0xA9FE ||
                    ip == 0x7F000001
            }
            NetValidation.parseIpv6(host)?.let { b ->
                return (b[0] and 0xFE) == 0xFC || (b[0] == 0xFE && (b[1] and 0xC0) == 0x80)
            }
            val lower = host.lowercase()
            return lower.endsWith(".local") && lower.split('.').all { NetValidation.isValidDnsLabel(it) }
        }

    fun urlString(path: String, websocket: Boolean = false): String {
        if (!valid) throw ConnectFailure("请输入局域网地址和有效端口")
        val scheme = if (websocket) "wss" else "https"
        val hostPart = if (host.contains(':')) "[$host]" else host
        val cleanPath = if (path.startsWith('/')) path else "/$path"
        return "$scheme://$hostPart:$port$cleanPath"
    }
}

data class ConnectInvitation(
    val addresses: List<ConnectAddress>,
    val id: String,
    val name: String,
    val pin: String,
    val code: String,
) {
    companion object {
        fun validCode(code: String): Boolean =
            code.length == 6 && code.all { it in '0'..'9' }

        fun parse(link: String): ConnectInvitation {
            val invalid = ConnectFailure("配对链接无效，请从 Sonara Connect 重新复制")
            val trimmed = link.trim()
            if (trimmed.toByteArray(Charsets.UTF_8).size > 4096) throw invalid
            val uri = try {
                URI(trimmed)
            } catch (_: Exception) {
                throw invalid
            }
            if (uri.scheme != "ypmconnect" || uri.host != "v1") throw invalid
            val rawQuery = uri.rawQuery ?: throw invalid
            val values = HashMap<String, String>()
            for (pair in rawQuery.split('&')) {
                if (pair.isEmpty()) continue
                val eq = pair.indexOf('=')
                if (eq <= 0) throw invalid
                val key = decodeQueryComponent(pair.substring(0, eq)) ?: throw invalid
                val value = decodeQueryComponent(pair.substring(eq + 1)) ?: throw invalid
                if (values.containsKey(key)) throw invalid
                values[key] = value
            }
            val port = values["port"]?.toIntOrNull() ?: throw invalid
            val hosts = values["hosts"] ?: throw invalid
            val fp = values["fp"] ?: throw invalid
            if (fp.length != 64 || !NetValidation.isHex(fp)) throw invalid
            val code = values["code"] ?: throw invalid
            if (!validCode(code)) throw invalid
            val id = values["id"] ?: throw invalid
            if (id.toByteArray(Charsets.UTF_8).size !in 1..128) throw invalid

            val addresses = hosts.split(',')
                .map { ConnectAddress(it, port) }
                .filter { it.valid }
            if (addresses.isEmpty()) throw invalid

            val rawLabel = values["name"].orEmpty()
                .replace('+', ' ')
                .filter { !it.isISOControl() && it != '\n' && it != '\r' }
                .trim()
            val name = if (rawLabel.isEmpty()) "iPhone" else rawLabel.take(64)
            return ConnectInvitation(
                addresses = addresses,
                id = id,
                name = name,
                pin = fp.lowercase(),
                code = code,
            )
        }

        private fun decodeQueryComponent(raw: String): String? {
            return try {
                java.net.URLDecoder.decode(raw, "UTF-8")
            } catch (_: Exception) {
                null
            }
        }
    }
}

sealed class ConnectCommand {
    data object Play : ConnectCommand()
    data object Pause : ConnectCommand()
    data object Toggle : ConnectCommand()
    data object Next : ConnectCommand()
    data object Previous : ConnectCommand()
    data class Seek(val seconds: Double) : ConnectCommand()
    data class Select(val index: Int) : ConnectCommand()

    companion object {
        fun parse(payload: JSONObject): ConnectCommand? {
            return when (payload.optString("action")) {
                "play" -> Play
                "pause" -> Pause
                "toggle" -> Toggle
                "next" -> Next
                "prev" -> Previous
                "seek" -> {
                    if (!payload.has("value") || payload.isNull("value")) return null
                    val raw = payload.opt("value")
                    val seconds = (raw as? Number)?.toDouble() ?: return null
                    if (seconds.isFinite() && seconds in 0.0..864_000.0) Seek(seconds) else null
                }
                "playQueueAt" -> {
                    val raw = payload.opt("index")
                    val index = when (raw) {
                        is Int -> raw
                        is Long -> if (raw in 0..Int.MAX_VALUE) raw.toInt() else return null
                        else -> return null
                    }
                    if (index >= 0) Select(index) else null
                }
                else -> null
            }
        }
    }
}

/**
 * L1 direct playback route: an HTTPS audio URL explicitly offered by the source.
 * Strictly blocks cleartext, file:, embedded credentials, loopback, link-local,
 * multicast, reserved ranges, localhost, and obfuscated numeric hosts.
 */
data class DirectRoute(
    val url: String,
    val mimeType: String,
    val duration: Double,
    val headers: Map<String, String> = emptyMap(),
) {
    companion object {
        fun parse(route: JSONObject): DirectRoute? {
            val raw = route.optString("url", "")
            if (raw.isEmpty() || raw.toByteArray(Charsets.UTF_8).size > 4096) return null
            val uri = try {
                URI(raw)
            } catch (_: Exception) {
                return null
            }
            if (uri.scheme?.lowercase() != "https") return null
            if (uri.rawUserInfo != null) return null
            val host = uri.host ?: return null
            if (host.isEmpty()) return null
            val port = if (uri.port == -1) 443 else uri.port
            if (port <= 0 || port > 65535) return null
            if (!isValidDirectHost(host)) return null

            val rawMime = route.optString("mimeType", "")
            val mime = rawMime.substringBefore(';').trim().lowercase()
            val ms = (route.opt("durationMs") as? Number)?.toDouble() ?: 0.0
            val duration = if (ms.isFinite()) min(864_000.0, max(0.0, ms / 1000.0)) else 0.0
            return DirectRoute(url = uri.toASCIIString(), mimeType = mime, duration = duration)
        }

        private fun isValidDirectHost(host: String): Boolean {
            if (!host.all { it.code < 128 }) return false
            val bare = if (host.startsWith("[") && host.endsWith("]")) {
                host.substring(1, host.length - 1)
            } else {
                host
            }
            NetValidation.parseIpv4(bare)?.let { b ->
                return NetValidation.ipv4AllowedForDirect(b[0], b[1])
            }
            NetValidation.parseIpv6(bare)?.let { b ->
                if (b[0] == 0xFF) return false // multicast
                if (b[0] == 0xFE && (b[1] and 0xC0) == 0x80) return false // link-local
                // ::, ::1, IPv4-compatible and IPv4-mapped forms sit in ::/96 or ::ffff:0:0/96.
                val firstTenZero = (0 until 10).all { b[it] == 0 }
                if (firstTenZero) {
                    return NetValidation.ipv4AllowedForDirect(b[12], b[13])
                }
                return true
            }
            val lower = bare.lowercase()
            if (lower == "localhost" || lower.endsWith(".localhost")) return false
            // Numeric-looking hosts that failed strict IP parsing (127.1, 2130706433) are rejected.
            if (bare.all { it in '0'..'9' || it == '.' || it == ':' }) return false
            val labels = bare.split('.')
            return labels.isNotEmpty() && labels.all { NetValidation.isValidDnsLabel(it) }
        }
    }
}

data class ConnectTrack(
    val id: String,
    val isLocal: Boolean,
    val sourceId: String,
    val trackId: String,
    val title: String,
    val artist: String,
    val album: String,
    val duration: Double,
    val streamId: String?,
    val direct: DirectRoute?,
    val hasArtwork: Boolean,
    val hasLyrics: Boolean = false,
    val mimeType: String,
    val sessionId: UUID,
    val coverUrl: String? = null,
    val locallyResolved: Boolean = false,
) {
    val sourceLabel: String
        get() = when {
            isLocal -> "本地歌曲"
            sourceId == "plugin" -> "插件歌曲"
            else -> "插件 · $sourceId"
        }

    fun metadataJson(): JSONObject = JSONObject()
        .put("trackId", trackId)
        .put("title", title)
        .put("artist", artist)
        .put("album", album)
        .put("sourceId", sourceId)
        .put("isLocal", isLocal)
        .put("durationMs", (duration * 1000.0).roundToLong())

    fun audioExtension(contentType: String?): String {
        val raw = contentType ?: if (isLocal) mimeType else ""
        val type = raw.substringBefore(';').trim().lowercase()
        val ext = when (type) {
            "audio/mpeg", "audio/mp3" -> "mp3"
            "audio/wav", "audio/x-wav" -> "wav"
            "audio/flac", "audio/x-flac" -> "flac"
            "audio/mp4", "audio/x-m4a", "audio/m4a" -> "m4a"
            "audio/aac", "audio/x-aac" -> "aac"
            "audio/ogg", "audio/opus", "application/ogg" -> "ogg"
            "audio/webm" -> "webm"
            "audio/aiff", "audio/x-aiff" -> "aiff"
            else -> null
        }
        if (!isLocal && ext == null) {
            throw failure(status = 422)
        }
        return ext ?: "audio"
    }

    fun failure(status: Int, relayError: String? = null): ConnectFailure {
        if (status == 401) {
            return ConnectFailure(
                if (isLocal) "连接授权已失效，请重新配对。"
                else "请检查来源设备上的插件是否已启用、配对是否有效，再重新接力。",
            )
        }
        if (status == 413) {
            return ConnectFailure("音频文件或解码后的 PCM 超过 256 MB，请选择较短的歌曲。")
        }
        if (isLocal) {
            return ConnectFailure("文件不可用，请在来源设备上重新接力。")
        }
        return when (status) {
            403 -> ConnectFailure("来源设备未允许访问插件的本机音频服务。请确认插件有运行辅助程序的权限，再重新加载插件。")
            404, 410 -> ConnectFailure("插件歌曲的接力已过期，请在来源设备上重新接力。")
            415 -> when (relayError) {
                "source" -> ConnectFailure("来源设备无法使用插件提供的地址或响应。请检查插件的音源设置。")
                "file" -> ConnectFailure("来源设备找不到可用的音频文件。请在来源设备上重新选曲。")
                "unsupported" -> ConnectFailure("此音源不支持接力。受保护的订阅内容和分段流无法通过 Sonara 传输。请选择其他音源。")
                "container" -> ConnectFailure("音频未通过格式检查，文件可能不完整或格式不受支持。请换用可播放的本地文件。")
                "decoder" -> ConnectFailure("来源设备的解码器无法读取这首歌。请在来源设备上检查文件或选择其他音质。")
                "pcm" -> ConnectFailure("来源设备输出的 PCM 音频不完整或格式错误。请更新来源设备上的 Sonara。")
                else -> ConnectFailure("此音源无法接力。请使用可解码的完整音频文件。受保护的订阅内容不支持接力。")
            }
            422 -> ConnectFailure("收到的音频格式不符。请更新来源设备上的 Sonara，使用支持 48 kHz、16 位 PCM 的版本。")
            429 -> ConnectFailure("插件请求过多，请稍后重试。")
            504 -> ConnectFailure("来源设备获取或解码歌曲超时，请稍后重试。")
            else -> ConnectFailure("来源设备未能获取插件歌曲，请检查插件登录状态和播放权限。")
        }
    }

    companion object {
        const val MAX_RELAY_BYTES: Long = 256L shl 20

        fun isLocalInfo(info: JSONObject): Boolean {
            val source = info.optString("sourceId", "")
            return source == "local" || if (info.has("isLocal")) info.optBoolean("isLocal", false) else source.isEmpty()
        }

        fun streamIdFromPath(path: String): String? {
            if (!path.startsWith("/stream/")) return null
            val stream = path.removePrefix("/stream/")
            val bytes = stream.toByteArray(Charsets.UTF_8)
            if (bytes.size !in 1..128) return null
            return if (stream.all {
                    NetValidation.isAsciiAlphaNum(it) || it == '-' || it == '_'
                }
            ) stream else null
        }

        fun create(
            info: JSONObject,
            l3: JSONObject?,
            direct: DirectRoute?,
            sessionId: UUID,
            allowLocalPlugin: Boolean = false,
        ): ConnectTrack? {
            val stream = if (l3 != null) {
                streamIdFromPath(l3.optString("streamPath", "")) ?: return null
            } else {
                null
            }
            if (stream == null && direct == null && !allowLocalPlugin) return null
            val hasArtwork = stream != null && l3?.optString("artworkPath") == "/artwork/$stream"
            val hasLyrics = stream != null && l3?.optString("lyricsPath") == "/lyrics/$stream"
            val mimeType = l3?.optString("mimeType", "").orEmpty().ifEmpty { direct?.mimeType.orEmpty() }

            fun identifier(key: String): String? {
                val v = info.optString(key, "")
                if (v.isEmpty() || v.toByteArray(Charsets.UTF_8).size !in 1..128) return null
                return if (v.all {
                        NetValidation.isAsciiAlphaNum(it) || it == '.' || it == '-' || it == '_'
                    }
                ) v else null
            }

            fun label(key: String): String {
                val v = info.optString(key, "").trim()
                if (v.isEmpty() ||
                    v.contains("://") ||
                    v.startsWith("/") ||
                    v.startsWith("~/") ||
                    v.contains("\\") ||
                    v.startsWith("file:")
                ) return ""
                return v.take(256)
            }

            val id = "tv-" + UUID.randomUUID().toString().lowercase()
            val local = isLocalInfo(info)
            val sourceId = if (local) "local" else (identifier("sourceId") ?: "plugin")
            val trackId = if (local) id else (identifier("trackId") ?: id)
            val name = label("title")
            val title = name.ifEmpty { if (local) "本地歌曲" else "插件歌曲" }
            val ms = (info.opt("durationMs") as? Number)?.toDouble() ?: 0.0
            val routeMs = (l3?.opt("durationMs") as? Number)?.toDouble() ?: 0.0
            val directMs = (direct?.duration ?: 0.0) * 1000.0
            val known = when {
                ms > 0.0 -> ms
                routeMs > 0.0 -> routeMs
                else -> directMs
            }
            val duration = min(864_000.0, max(0.0, known / 1000.0))
            return ConnectTrack(
                id = id,
                isLocal = local,
                sourceId = sourceId,
                trackId = trackId,
                title = title,
                artist = label("artist"),
                album = label("album"),
                duration = duration,
                streamId = stream,
                direct = direct,
                hasArtwork = hasArtwork,
                hasLyrics = hasLyrics,
                mimeType = mimeType,
                sessionId = sessionId,
            )
        }

        /**
         * Connect normalizes plugin audio to a 44-byte PCM WAV header with no
         * metadata chunks. Matches every field against the actual transfer size.
         */
        fun validatePluginPCM(header: ByteArray, size: Long) {
            val invalid = ConnectFailure("来源设备返回的 PCM 音频不完整或格式错误，请重新接力。")
            if (header.size != 44 || size <= 44L || size > MAX_RELAY_BYTES) throw invalid

            fun u16(i: Int): Int =
                (header[i].toInt() and 0xFF) or ((header[i + 1].toInt() and 0xFF) shl 8)

            fun u32(i: Int): Long =
                (u16(i).toLong() and 0xFFFFL) or ((u16(i + 2).toLong() and 0xFFFFL) shl 16)

            fun asciiEq(start: Int, text: String): Boolean {
                for (i in text.indices) {
                    if (header[start + i].toInt().toChar() != text[i]) return false
                }
                return true
            }

            val channels = u16(22)
            val dataLen = u32(40)
            if (!asciiEq(0, "RIFF") ||
                u32(4) != size - 8L ||
                !asciiEq(8, "WAVEfmt ") ||
                u32(16) != 16L ||
                u16(20) != 1 ||
                channels !in 1..2 ||
                u32(24) != 48_000L ||
                u32(28) != 96_000L * channels ||
                u16(32) != 2 * channels ||
                u16(34) != 16 ||
                !asciiEq(36, "data") ||
                dataLen != size - 44L ||
                (size - 44L) % (channels * 2L) != 0L
            ) {
                throw invalid
            }
        }
    }
}

class ConnectQueue(
    val tracks: List<ConnectTrack>,
    val index: Int,
    val position: Double,
    val playing: Boolean,
    val id: String,
    val sessionId: UUID,
    val omittedPlugins: Int,
    private val initialAge: Double,
    private val receivedNano: Long = System.nanoTime(),
) {
    val pluginCount: Int get() = tracks.count { !it.isLocal }
    val directCount: Int get() = tracks.count { it.direct != null }

    val age: Double
        get() = initialAge + max(0.0, (System.nanoTime() - receivedNano) / 1e9)

    fun startPosition(elapsed: Double, duration: Double): Double {
        if (elapsed >= 25.0) throw ConnectFailure("接力超时，请检查网络和两台设备的时间后重试。")
        val target = position + if (playing && position > 0.0) elapsed else 0.0
        if (duration > 0.0 && target >= duration) throw ConnectFailure("歌曲已结束，请重新接力当前队列。")
        return target
    }

    companion object {
        fun parse(
            payload: JSONObject,
            sessionId: UUID,
            supportsPluginRelay: Boolean = false,
            localPluginIds: Set<String> = emptySet(),
        ): ConnectQueue {
            val needSyncMsg = ConnectFailure("电视仅通过已同步插件直连在线音源。请先在手机「连接」中发送该音源插件到电视。")
            val handoff = payload.optString("handoffId", "")
            if (handoff.toByteArray(Charsets.UTF_8).size !in 1..128) throw needSyncMsg
            val snapshot = payload.optJSONObject("snapshot") ?: throw needSyncMsg
            val selected = snapshot.optInt("queueIndex", -1)
            if (selected !in 0 until 200) throw needSyncMsg

            val queueArray = snapshot.optJSONArray("queue") ?: JSONArray()
            val localIndices = sortedSetOf<Int>()
            for (i in 0 until min(200, queueArray.length())) {
                val info = queueArray.optJSONObject(i) ?: continue
                if (!ConnectTrack.isLocalInfo(info) && info.optString("sourceId", "") in localPluginIds) {
                    localIndices.add(i)
                }
            }
            if (selected !in localIndices) {
                val selInfo = if (selected < queueArray.length()) queueArray.optJSONObject(selected)
                else snapshot.optJSONObject("currentTrack")
                if (selInfo != null && !ConnectTrack.isLocalInfo(selInfo) &&
                    selInfo.optString("sourceId", "") in localPluginIds
                ) {
                    localIndices.add(selected)
                }
            }
            val result = ArrayList<ConnectTrack>()
            var current: Int? = null
            for (i in localIndices) {
                val info = when {
                    i < queueArray.length() -> queueArray.optJSONObject(i)
                    i == selected -> snapshot.optJSONObject("currentTrack")
                    else -> null
                } ?: continue
                val track = ConnectTrack.create(
                    info,
                    l3 = null,
                    direct = null,
                    sessionId = sessionId,
                    allowLocalPlugin = true,
                ) ?: continue
                if (i == selected) current = result.size
                result.add(track)
            }
            val currentIndex = current ?: throw needSyncMsg

            var totalPlugins = 0
            for (i in 0 until min(200, queueArray.length())) {
                val item = queueArray.optJSONObject(i) ?: continue
                if (!ConnectTrack.isLocalInfo(item)) totalPlugins++
            }
            val omittedPlugins = max(0, totalPlugins - result.count { !it.isLocal })
            val playing = if (snapshot.has("playing")) snapshot.optBoolean("playing", true) else true
            val capturedMs = (snapshot.opt("positionCapturedAtMs") as? Number)?.toDouble() ?: 0.0
            val initialAge = if (capturedMs > 0.0) max(0.0, System.currentTimeMillis() / 1000.0 - capturedMs / 1000.0) else 0.0
            val elapsedMs = (snapshot.opt("positionMs") as? Number)?.toDouble() ?: 0.0
            val maxDur = if (result[currentIndex].duration > 0.0) result[currentIndex].duration else 864_000.0
            val position = min(maxDur, max(0.0, elapsedMs / 1000.0))

            return ConnectQueue(
                tracks = result,
                index = currentIndex,
                position = position,
                playing = playing,
                id = handoff,
                sessionId = sessionId,
                omittedPlugins = omittedPlugins,
                initialAge = initialAge,
            )
        }
    }
}
