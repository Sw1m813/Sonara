// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.connect.ConnectTrack
import com.sw1m813.sonara.tv.connect.RelayWriter
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

class RelayWriterTest {
    @Test
    fun streamsCanonicalPluginWavToCompletion() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "sonara-tv-test-${UUID.randomUUID()}")
        try {
            val frames = 24_000
            val header = ConnectProtocolTest.makeWavHeader(channels = 2, frames = frames)
            val pcm = ByteArray(frames * 4)
            val fullWav = header + pcm
            val track = ConnectTrack.create(
                info = JSONObject().put("title", "Demo").put("sourceId", "plugin").put("isLocal", false),
                l3 = JSONObject().put("streamPath", "/stream/s1"),
                direct = null,
                sessionId = UUID.randomUUID(),
            )!!
            val writer = RelayWriter(track, tempDir)
            val response = Response.Builder()
                .request(Request.Builder().url("https://192.168.1.5:37421/stream/s1").build())
                .protocol(Protocol.HTTP_1_1)
                .code(200)
                .message("OK")
                .header("Content-Type", "audio/wav")
                .header("Content-Length", fullWav.size.toString())
                .body(fullWav.toResponseBody("audio/wav".toMediaType()))
                .build()

            writer.streamFrom(response)
            val progress = writer.progress
            assertNull(progress.failure)
            assertTrue(progress.complete)
            assertEquals(2, progress.pcmChannels)
            assertEquals(frames, progress.totalFrames)
            assertEquals(frames, progress.availableFrames)
            assertEquals(1.0, progress.fraction, 1e-6)
            assertNotNull(progress.file)
            assertEquals(fullWav.size.toLong(), progress.file!!.length())
            progress.file!!.delete()
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun mapsHttp415HeaderCategory() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "sonara-tv-test-${UUID.randomUUID()}")
        try {
            val track = ConnectTrack.create(
                info = JSONObject().put("title", "Demo").put("sourceId", "plugin").put("isLocal", false),
                l3 = JSONObject().put("streamPath", "/stream/s2"),
                direct = null,
                sessionId = UUID.randomUUID(),
            )!!
            val writer = RelayWriter(track, tempDir)
            val response = Response.Builder()
                .request(Request.Builder().url("https://192.168.1.5:37421/stream/s2").build())
                .protocol(Protocol.HTTP_1_1)
                .code(415)
                .message("Unsupported Media Type")
                .header("X-Sonara-Relay-Error", "decoder")
                .body(ByteArray(0).toResponseBody())
                .build()

            writer.streamFrom(response)
            val failure = writer.progress.failure
            assertNotNull(failure)
            assertTrue(failure!!.message!!.contains("解码器"))
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun streamsProxiedPluginMp3AndFlacToCompletion() {
        val tempDir = File(System.getProperty("java.io.tmpdir"), "sonara-tv-test-${UUID.randomUUID()}")
        try {
            for ((mime, expectedExt) in listOf("audio/mpeg" to "mp3", "audio/flac" to "flac")) {
                val payload = ByteArray(4096) { (it % 127).toByte() }
                val track = ConnectTrack.create(
                    info = JSONObject().put("title", "Online").put("sourceId", "plugin").put("isLocal", false),
                    l3 = JSONObject().put("streamPath", "/stream/p_$expectedExt"),
                    direct = null,
                    sessionId = UUID.randomUUID(),
                )!!
                val writer = RelayWriter(track, tempDir)
                val response = Response.Builder()
                    .request(Request.Builder().url("https://192.168.1.5:37421/stream/p_$expectedExt").build())
                    .protocol(Protocol.HTTP_1_1)
                    .code(200)
                    .message("OK")
                    .header("Content-Type", mime)
                    .header("Content-Length", payload.size.toString())
                    .body(payload.toResponseBody(mime.toMediaType()))
                    .build()

                writer.streamFrom(response)
                val progress = writer.progress
                assertNull("Unexpected failure for $mime: ${progress.failure}", progress.failure)
                assertTrue(progress.complete)
                assertNull(progress.pcmChannels)
                assertEquals(1.0, progress.fraction, 1e-6)
                assertNotNull(progress.file)
                assertTrue(progress.file!!.name.endsWith(".$expectedExt"))
                assertEquals(payload.size.toLong(), progress.file!!.length())
                progress.file!!.delete()
            }
        } finally {
            tempDir.deleteRecursively()
        }
    }
}
