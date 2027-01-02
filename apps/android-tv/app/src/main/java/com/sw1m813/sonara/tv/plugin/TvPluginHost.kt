// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.plugin

import android.os.Build
import android.os.Process
import com.sw1m813.sonara.tv.connect.NetValidation
import okhttp3.Call
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

/**
 * Synchronous host callback backing one QuickJS plugin invocation.
 * Mirrors `apps/tvos/SonaraTV/TVPluginRuntime.swift`.
 */
class TvPluginHost(
    private val plugin: TvPlugin,
) : QuickJsBridge.HostCallback, AutoCloseable {

    private data class TimerState(
        var dueMs: Long,
        val intervalMs: Long,
        val repeats: Boolean,
    )

    private val settings: Map<String, String> = plugin.mergedSettings()
    private val storage: JSONObject = plugin.readStorage()
    private val dataDir: File = plugin.dataDirectory
    private val filesDir: File = File(dataDir, "files").apply { mkdirs() }
    private val timers = HashMap<Int, TimerState>()
    @Volatile
    private var activeCall: Call? = null

    private val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .writeTimeout(30, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build()

    init {
        plugin.setCancelHook { activeCall?.cancel() }
    }

    override fun close() {
        plugin.setCancelHook(null)
        activeCall?.cancel()
        activeCall = null
        http.dispatcher.executorService.shutdown()
        http.connectionPool.evictAll()
    }

    override fun onHostCall(op: String, json: ByteArray, errOut: IntArray): ByteArray? {
        return try {
            val text = String(json, Charsets.UTF_8)
            val reply = handle(op, text)
            errOut[0] = 0
            reply.toByteArray(Charsets.UTF_8)
        } catch (t: Throwable) {
            errOut[0] = 1
            (t.message ?: "host call failed").toByteArray(Charsets.UTF_8)
        }
    }

    private fun handle(op: String, json: String): String {
        if (!plugin.valid) throw IllegalStateException("plugin revoked")
        if (op == "module") {
            return plugin.moduleSource(json)
                ?: throw IllegalStateException("module not found: ${json.take(80)}")
        }
        val args = if (json.isBlank()) JSONObject() else runCatching { JSONObject(json) }.getOrElse { JSONObject() }
        return when (op) {
            "signInPrompt", "log", "cache.invalidate", "openURL", "ui.toast" -> "null"
            "info" -> JSONObject()
                .put("platform", "android-tv")
                .put("arch", Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64")
                .put("dir", dataDir.path)
                .put("dataDir", dataDir.path)
                .put("pid", Process.myPid())
                .toString()
            "poll" -> poll()
            "timer" -> {
                val id = args.optInt("id", -1)
                if (id < 0) throw IllegalArgumentException("timer id")
                val ms = maxOf(0L, args.optLong("ms", 0L))
                val repeats = args.optBoolean("repeat", false)
                val now = monotonicMs()
                timers[id] = TimerState(now + ms, maxOf(ms, 1L), repeats)
                "null"
            }
            "clearTimer" -> {
                timers.remove(args.optInt("id", -1))
                "null"
            }
            "storage.get" -> {
                val key = args.optString("key", "")
                if (!storage.has(key) || storage.isNull(key)) "null"
                else jsonScalarOrObject(storage.get(key))
            }
            "storage.set" -> {
                val key = args.optString("key", "")
                storage.put(key, if (args.has("value")) args.get("value") else JSONObject.NULL)
                plugin.updateStorage(storage)
                "null"
            }
            "storage.remove" -> {
                storage.remove(args.optString("key", ""))
                plugin.updateStorage(storage)
                "null"
            }
            "files.write" -> {
                val target = resolveUserFile(args.optString("name", ""))
                val bytes = when {
                    args.has("text") -> args.optString("text", "").toByteArray(Charsets.UTF_8)
                    args.has("base64") -> Base64Compat.decode(args.optString("base64", ""))
                        ?: throw IllegalArgumentException("invalid base64")
                    else -> throw IllegalArgumentException("files.write needs text or base64 data")
                }
                if (bytes.size > 32 shl 20) throw IllegalArgumentException("plugin file is too large")
                target.parentFile?.mkdirs()
                target.writeBytes(bytes)
                JSONObject.quote(target.toURI().toString())
            }
            "files.read" -> {
                val target = resolveUserFile(args.optString("name", ""))
                if (!target.isFile || target.length() > 64L shl 20) return "null"
                val bytes = target.readBytes()
                if (args.optString("as") == "text") JSONObject.quote(String(bytes, Charsets.UTF_8))
                else JSONObject.quote(Base64Compat.encode(bytes))
            }
            "files.url" -> {
                val target = resolveUserFile(args.optString("name", ""))
                if (!target.isFile) "null" else JSONObject.quote(target.toURI().toString())
            }
            "files.remove" -> {
                resolveUserFile(args.optString("name", "")).delete()
                "null"
            }
            "setting" -> JSONObject.quote(settings[args.optString("key", "")] ?: "")
            "language" -> JSONObject.quote("zh-CN")
            "t" -> JSONObject.quote(args.optString("text", ""))
            "md5" -> {
                val text = args.optString("text", "")
                val digest = MessageDigest.getInstance("MD5").digest(text.toByteArray(Charsets.UTF_8))
                JSONObject.quote(digest.joinToString("") { "%02x".format(it) })
            }
            "aesEcbEncrypt" -> {
                val rawKey = args.optString("key", "").toByteArray(Charsets.UTF_8)
                val input = args.optString("text", "").toByteArray(Charsets.UTF_8)
                if (rawKey.size !in listOf(16, 24, 32)) throw IllegalArgumentException("Invalid AES key length")
                val cipher = Cipher.getInstance("AES/ECB/PKCS5Padding")
                cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(rawKey, "AES"))
                val out = cipher.doFinal(input)
                JSONObject.quote(out.joinToString("") { "%02x".format(it) })
            }
            "fetch" -> fetch(args)
            "player.current" -> "null"
            "player.queue" -> "{\"items\":[]}"
            "player.control" -> throw IllegalStateException("playback control is not available to television plugins")
            else -> throw IllegalStateException("unsupported host operation: ${op.take(40)}")
        }
    }

    private fun jsonScalarOrObject(v: Any): String = when (v) {
        is String -> JSONObject.quote(v)
        is Number, is Boolean -> v.toString()
        is JSONObject, is JSONArray -> v.toString()
        JSONObject.NULL -> "null"
        else -> JSONObject.quote(v.toString())
    }

    private fun poll(): String {
        val now = monotonicMs()
        var bestId = -1
        var bestState: TimerState? = null
        for ((id, st) in timers) {
            if (bestState == null || st.dueMs < bestState.dueMs) {
                bestId = id
                bestState = st
            }
        }
        val next = bestState ?: return "none"
        return if (next.dueMs <= now) {
            if (next.repeats) {
                next.dueMs = now + next.intervalMs
            } else {
                timers.remove(bestId)
            }
            "fire $bestId"
        } else {
            val wait = maxOf(1L, next.dueMs - now)
            "wait $wait"
        }
    }

    private fun resolveUserFile(name: String): File {
        if (!TvPlugin.safePath(name) || name.toByteArray(Charsets.UTF_8).size > 300) {
            throw IllegalArgumentException("invalid plugin file name")
        }
        val base = filesDir.canonicalFile
        val target = File(base, name).canonicalFile
        if (target.path != base.path && !target.path.startsWith(base.path + File.separator)) {
            throw IllegalArgumentException("invalid plugin file name")
        }
        return target
    }

    private fun isHostAllowed(uri: URI): Boolean {
        val scheme = uri.scheme?.lowercase() ?: return false
        if (scheme != "https" && scheme != "http") return false
        if (uri.rawUserInfo != null) return false
        val host = uri.host?.lowercase() ?: return false
        if (host.isEmpty() || host == "localhost" || host == "::1" || host == "[::1]") return false
        val ipv4 = NetValidation.parseIpv4(host)
        if (ipv4 != null && !NetValidation.ipv4AllowedForDirect(ipv4[0], ipv4[1])) return false
        return plugin.networkHosts.any { pattern ->
            val p = pattern.lowercase()
            if (p.startsWith("*.")) host.endsWith(p.drop(1)) else host == p
        }
    }

    private fun fetch(args: JSONObject): String {
        val rawUrl = args.optString("url", "")
        if (rawUrl.isEmpty() || rawUrl.toByteArray(Charsets.UTF_8).size > 8192) {
            throw IllegalArgumentException("network access is not allowed for this URL")
        }
        var currentUri = runCatching { URI(rawUrl) }.getOrNull()
            ?: throw IllegalArgumentException("network access is not allowed for this URL")
        if (!isHostAllowed(currentUri)) {
            throw IllegalArgumentException("network access is not allowed for this URL")
        }

        val method = args.optString("method", "GET").uppercase().ifEmpty { "GET" }
        val redirectMode = args.optString("redirect", "follow")
        val headersArr = args.optJSONArray("headers")

        var bodyBytes: ByteArray? = null
        var contentType: String? = null
        if (headersArr != null) {
            for (i in 0 until headersArr.length()) {
                val pair = headersArr.optJSONArray(i) ?: continue
                if (pair.length() == 2 && pair.optString(0).equals("content-type", ignoreCase = true)) {
                    contentType = pair.optString(1)
                }
            }
        }
        if (args.has("bodyBase64") && !args.isNull("bodyBase64")) {
            bodyBytes = Base64Compat.decode(args.optString("bodyBase64", ""))
        } else if (args.has("body") && !args.isNull("body")) {
            bodyBytes = args.optString("body", "").toByteArray(Charsets.UTF_8)
        }

        val allowBody = method != "GET" && method != "HEAD"
        val requestBody = if (allowBody) {
            (bodyBytes ?: ByteArray(0)).toRequestBody(contentType?.toMediaTypeOrNull())
        } else {
            null
        }

        var currentMethod = method
        var currentBody = requestBody
        var redirected = false

        for (hop in 0 until 8) {
            val builder = Request.Builder().url(currentUri.toString())
            if (headersArr != null) {
                for (i in 0 until headersArr.length()) {
                    val pair = headersArr.optJSONArray(i) ?: continue
                    if (pair.length() != 2) continue
                    val k = pair.optString(0, "")
                    val v = pair.optString(1, "")
                    if (k.isNotEmpty()) builder.header(k, v)
                }
            }
            builder.method(currentMethod, currentBody)
            val call = http.newCall(builder.build())
            activeCall = call
            val resp = call.execute()
            try {
                val code = resp.code
                if (code in listOf(301, 302, 303, 307, 308) && redirectMode != "manual") {
                    if (redirectMode == "error") throw IllegalStateException("redirect not allowed")
                    val loc = resp.header("Location") ?: break
                    val nextUri = currentUri.resolve(loc)
                    if (!isHostAllowed(nextUri)) {
                        throw IllegalStateException("network redirect is not allowed")
                    }
                    if (code == 303 || ((code == 301 || code == 302) && currentMethod == "POST")) {
                        currentMethod = "GET"
                        currentBody = null
                    }
                    currentUri = nextUri
                    redirected = true
                    continue
                }

                val respHeaders = JSONArray()
                for ((k, v) in resp.headers) {
                    respHeaders.put(JSONArray().put(k).put(v))
                }
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (bytes.size > 16 shl 20) throw IllegalStateException("response body is too large")
                return JSONObject()
                    .put("status", code)
                    .put("statusText", resp.message)
                    .put("url", currentUri.toString())
                    .put("redirected", redirected)
                    .put("headers", respHeaders)
                    .put("body", Base64Compat.encode(bytes))
                    .toString()
            } finally {
                resp.close()
                if (activeCall === call) activeCall = null
            }
        }
        throw IllegalStateException("too many redirects")
    }

    private fun monotonicMs(): Long = System.nanoTime() / 1_000_000L
}
