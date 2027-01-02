// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.plugin

import com.sw1m813.sonara.tv.connect.ConnectFailure
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.zip.CRC32
import java.util.zip.Inflater
import kotlin.math.max

/**
 * Pure-Kotlin RFC 4648 Base64 codec that works uniformly on Android API 24+
 * and in plain JVM unit tests without mocking `android.util.Base64`.
 */
internal object Base64Compat {
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    private val DECODE = IntArray(256) { -1 }.apply {
        for (i in ALPHABET.indices) this[ALPHABET[i].code] = i
    }

    fun encode(bytes: ByteArray): String {
        val out = StringBuilder(((bytes.size + 2) / 3) * 4)
        var i = 0
        while (i < bytes.size) {
            val a = bytes[i].toInt() and 0xFF
            val hasB = i + 1 < bytes.size
            val hasC = i + 2 < bytes.size
            val b = if (hasB) bytes[i + 1].toInt() and 0xFF else 0
            val c = if (hasC) bytes[i + 2].toInt() and 0xFF else 0
            out.append(ALPHABET[a ushr 2])
            out.append(ALPHABET[((a and 0x03) shl 4) or (b ushr 4)])
            out.append(if (hasB) ALPHABET[((b and 0x0F) shl 2) or (c ushr 6)] else '=')
            out.append(if (hasC) ALPHABET[c and 0x3F] else '=')
            i += 3
        }
        return out.toString()
    }

    fun decode(raw: String): ByteArray? {
        val out = ByteArrayOutputStream((raw.length * 3) / 4 + 3)
        var buf = 0
        var bits = 0
        var ended = false
        for (ch in raw) {
            if (ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t') continue
            if (ch == '=') {
                ended = true
                continue
            }
            if (ended) return null
            val code = ch.code
            if (code >= 256) return null
            val v = DECODE[code]
            if (v < 0) return null
            buf = (buf shl 6) or v
            bits += 6
            if (bits >= 8) {
                bits -= 8
                out.write((buf ushr bits) and 0xFF)
            }
        }
        return out.toByteArray()
    }
}

/**
 * One bounded, ordered ZIP transfer per connection. Discarded on disconnect.
 * Mirrors `apps/tvos/SonaraTV/TVArchive.swift`.
 */
class TvArchiveTransfer(
    val id: String,
    val size: Int,
) {
    private val buffer = ByteArrayOutputStream()

    val byteCount: Int get() = buffer.size()

    fun bytes(): ByteArray = buffer.toByteArray()

    fun append(payload: JSONObject): Boolean {
        if (size <= 0 || size > MAX_ZIP_BYTES) return false
        if (payload.optInt("length", -1) != size) return false
        if (payload.optInt("offset", -1) != buffer.size()) return false
        val text = payload.optString("bytes", "")
        if (text.isEmpty() || text.toByteArray(Charsets.UTF_8).size > MAX_PART_TEXT_BYTES) return false
        val part = Base64Compat.decode(text) ?: return false
        if (part.isEmpty() || part.size > size - buffer.size()) return false
        buffer.write(part)
        return true
    }

    fun verified(offer: JSONObject): Boolean {
        val current = buffer.toByteArray()
        if (size != current.size || offer.optInt("zipLength", -1) != size) return false
        val sha = sha256Hex(current)
        return offer.optString("zipSHA256", "").equals(sha, ignoreCase = false)
    }

    companion object {
        const val MAX_ZIP_BYTES = 50 shl 20
        const val MAX_PART_TEXT_BYTES = 256 shl 10

        fun sha256Hex(data: ByteArray): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(data)
            val sb = StringBuilder(digest.size * 2)
            for (b in digest) {
                val v = b.toInt() and 0xFF
                sb.append("0123456789abcdef"[v ushr 4])
                sb.append("0123456789abcdef"[v and 0x0F])
            }
            return sb.toString()
        }
    }
}

/**
 * Reads ordinary single-volume ZIPs in memory without extracting paths to disk.
 * Mirrors `apps/tvos/SonaraTV/TVArchive.swift`.
 */
class TvArchive private constructor(
    val bytes: ByteArray,
    val root: String,
    val manifest: String,
    val modules: Map<String, String>,
) {
    companion object {
        private const val MAX_ENTRIES = 5000
        private const val MAX_TOTAL_UNCOMPRESSED = 200L shl 20

        fun parse(data: ByteArray, offer: JSONObject): TvArchive {
            val invalid = ConnectFailure("ZIP 损坏、格式不受支持或内容超过限制。")
            if (data.size < 22 || data.size > TvArchiveTransfer.MAX_ZIP_BYTES) throw invalid

            fun u16(i: Int): Int =
                (data[i].toInt() and 0xFF) or ((data[i + 1].toInt() and 0xFF) shl 8)

            fun u32(i: Int): Long =
                (u16(i).toLong() or (u16(i + 2).toLong() shl 16)) and 0xFFFFFFFFL

            var end = -1
            val minEnd = max(0, data.size - 65557)
            for (i in data.size - 22 downTo minEnd) {
                if (u32(i) == 0x06054b50L && i + 22 + u16(i + 20) == data.size) {
                    end = i
                    break
                }
            }
            if (end < 0) throw invalid
            if (u32(end + 4) != 0L) throw invalid
            val entryCount = u16(end + 8)
            if (entryCount != u16(end + 10) || entryCount !in 1..MAX_ENTRIES) throw invalid

            val central = u32(end + 16).toInt()
            val centralSize = u32(end + 12).toInt()
            if (central < 0 || centralSize < 0 || central + centralSize != end) throw invalid

            var cursor = central
            var total = 0L
            val seenPaths = HashSet<String>()
            val scripts = LinkedHashMap<String, String>()

            for (idx in 0 until entryCount) {
                if (cursor + 46 > end) throw invalid
                if (u32(cursor) != 0x02014b50L) throw invalid
                if ((u16(cursor + 8) and 1) != 0) throw invalid // reject encrypted entries

                val method = u16(cursor + 10)
                val expectedCrc = u32(cursor + 16)
                val packedLong = u32(cursor + 20)
                val lengthLong = u32(cursor + 24)
                val nameLen = u16(cursor + 28)
                val extraLen = u16(cursor + 30)
                val commentLen = u16(cursor + 32)
                val localLong = u32(cursor + 42)

                if (packedLong > TvArchiveTransfer.MAX_ZIP_BYTES || lengthLong > MAX_TOTAL_UNCOMPRESSED) {
                    throw invalid
                }
                val packed = packedLong.toInt()
                val length = lengthLong.toInt()
                val local = localLong.toInt()

                val nameStart = cursor + 46
                val nextCursor = nameStart + nameLen + extraLen + commentLen
                if (nextCursor > end || local < 0 || local + 30 > central) throw invalid
                cursor = nextCursor

                total += lengthLong
                if (total > MAX_TOTAL_UNCOMPRESSED) throw invalid

                if (u32(local) != 0x04034b50L) throw invalid
                if (u16(local + 8) != method || u16(local + 26) != nameLen) throw invalid

                val name = String(data, nameStart, nameLen, Charsets.UTF_8)
                if (name.contains('\\') || name.contains('\u0000')) throw invalid
                if (!seenPaths.add(name)) throw invalid
                val pathCheck = if (name.endsWith("/")) name.dropLast(1) else name
                if (!TvPlugin.safePath(pathCheck)) throw invalid

                for (j in 0 until nameLen) {
                    if (data[local + 30 + j] != data[nameStart + j]) throw invalid
                }

                val dataStart = local + 30 + nameLen + u16(local + 28)
                if (dataStart < 0 || dataStart + packed > central) throw invalid

                val output = when (method) {
                    0 -> {
                        if (packed != length) throw invalid
                        data.copyOfRange(dataStart, dataStart + packed)
                    }
                    8 -> inflateRaw(data, dataStart, packed, length, invalid)
                    else -> throw invalid
                }

                val crc = CRC32().apply { update(output) }.value
                if (crc != expectedCrc) throw invalid

                if (name.endsWith(".js") || name.endsWith(".mjs") || name.endsWith(".json")) {
                    scripts[name] = String(output, Charsets.UTF_8)
                }
            }

            if (cursor != end) throw invalid

            val manifestPath = scripts.keys
                .filter { it == "plugin.json" || it.endsWith("/plugin.json") }
                .minWithOrNull(compareBy({ it.count { ch -> ch == '/' } }, { it }))
                ?: throw invalid

            val manifest = scripts[manifestPath] ?: throw invalid
            val manifestObj = try {
                JSONObject(manifest)
            } catch (_: Throwable) {
                throw invalid
            }
            val id = manifestObj.optString("id", "")
            val offerId = offer.optString("id", "")
            if (id.isEmpty() || id != offerId) throw invalid
            val manifestMain = manifestObj.optString("main", "index.js").ifEmpty { "index.js" }
            if (manifestMain != offer.optString("main", "index.js")) throw invalid

            val prefix = manifestPath.removeSuffix("plugin.json")
            val modules = LinkedHashMap<String, String>()
            for ((name, text) in scripts) {
                if (name.startsWith(prefix) && name != manifestPath) {
                    modules[name.removePrefix(prefix)] = text
                }
            }
            return TvArchive(data, prefix, manifest, modules)
        }

        private fun inflateRaw(
            src: ByteArray,
            offset: Int,
            packed: Int,
            expectedLength: Int,
            invalid: ConnectFailure,
        ): ByteArray {
            val inflater = Inflater(true)
            return try {
                inflater.setInput(src, offset, packed)
                val out = ByteArray(expectedLength)
                var totalRead = 0
                while (!inflater.finished()) {
                    val remaining = expectedLength - totalRead
                    if (remaining <= 0) {
                        val probe = ByteArray(1)
                        val extra = inflater.inflate(probe)
                        if (extra > 0) throw invalid
                        if (inflater.needsInput() || inflater.needsDictionary()) throw invalid
                        break
                    }
                    val n = inflater.inflate(out, totalRead, remaining)
                    if (n == 0) {
                        if (inflater.needsInput() || inflater.needsDictionary()) throw invalid
                        break
                    }
                    totalRead += n
                }
                if (!inflater.finished() || totalRead != expectedLength || inflater.bytesRead != packed.toLong()) {
                    throw invalid
                }
                out
            } catch (e: ConnectFailure) {
                throw e
            } catch (_: Throwable) {
                throw invalid
            } finally {
                inflater.end()
            }
        }
    }
}
