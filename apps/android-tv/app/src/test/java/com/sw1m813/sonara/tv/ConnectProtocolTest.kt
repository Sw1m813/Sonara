// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.connect.ConnectAddress
import com.sw1m813.sonara.tv.connect.ConnectCommand
import com.sw1m813.sonara.tv.connect.ConnectFailure
import com.sw1m813.sonara.tv.connect.ConnectHello
import com.sw1m813.sonara.tv.connect.ConnectInvitation
import com.sw1m813.sonara.tv.connect.ConnectQueue
import com.sw1m813.sonara.tv.connect.ConnectTrack
import com.sw1m813.sonara.tv.connect.DirectRoute
import com.sw1m813.sonara.tv.connect.NearbySource
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

class ConnectProtocolTest {
    private val validPin = "a".repeat(64)

    @Test
    fun nearbyBeaconValidation() {
        val beacon = JSONObject()
            .put("svc", "_ypmconnect._tcp")
            .put("pv", 1)
            .put("id", "mac-studio-1")
            .put("name", "My Mac")
            .put("port", 37421)
            .put("fp", validPin)
        val packet = ("YPMC1:$beacon").toByteArray(Charsets.UTF_8)

        val parsed = NearbySource.parse(packet, "192.168.1.25")
        assertNotNull(parsed)
        assertEquals("192.168.1.25", parsed!!.host)
        assertEquals(37421, parsed.port)
        assertEquals("My Mac", parsed.name)

        // Reject loopback and link-local senders
        assertNull(NearbySource.parse(packet, "127.0.0.1"))
        assertNull(NearbySource.parse(packet, "169.254.1.10"))
    }

    @Test
    fun connectAddressAndInvitation() {
        assertTrue(ConnectAddress("192.168.1.10", 37421).valid)
        assertTrue(ConnectAddress("10.0.0.2", 37421).valid)
        assertTrue(ConnectAddress("172.16.5.4", 37421).valid)
        assertTrue(ConnectAddress("fe80::1", 37421).valid)
        assertTrue(ConnectAddress("studio.local", 37421).valid)
        assertFalse(ConnectAddress("8.8.8.8", 37421).valid)
        assertFalse(ConnectAddress("example.com", 37421).valid)

        val link = "ypmconnect://v1?hosts=192.168.1.10,10.0.0.5&port=37421&fp=$validPin&code=123456&id=iphone-1&name=iPhone+18"
        val inv = ConnectInvitation.parse(link)
        assertEquals("iphone-1", inv.id)
        assertEquals("123456", inv.code)
        assertEquals("iPhone 18", inv.name)
        assertEquals(2, inv.addresses.size)
    }

    @Test
    fun directRouteBlocksUnsafeUrlsAndAllowsValidHttps() {
        assertNotNull(DirectRoute.parse(JSONObject().put("url", "https://cdn.example.com/audio.mp3").put("durationMs", 180000)))
        assertNotNull(DirectRoute.parse(JSONObject().put("url", "https://192.168.1.50:8443/song.flac")))
        assertNotNull(DirectRoute.parse(JSONObject().put("url", "https://nas.local/track.m4a")))

        val blocked = listOf(
            "http://cdn.example.com/audio.mp3",
            "file:///etc/passwd",
            "https://user:pass@cdn.example.com/audio.mp3",
            "https://localhost/audio.mp3",
            "https://sub.localhost/audio.mp3",
            "https://127.0.0.1/audio.mp3",
            "https://127.1/audio.mp3",
            "https://2130706433/audio.mp3",
            "https://169.254.169.254/latest/meta-data",
            "https://224.0.0.1/audio.mp3",
            "https://[::1]/audio.mp3",
            "https://[::ffff:127.0.0.1]/audio.mp3",
            "https://[fe80::1]/audio.mp3",
            "https://[ff02::1]/audio.mp3",
        )
        for (url in blocked) {
            assertNull("Expected blocked: $url", DirectRoute.parse(JSONObject().put("url", url)))
        }
    }

    @Test
    fun pluginPcmHeaderValidation() {
        val header = makeWavHeader(channels = 2, frames = 48_000)
        ConnectTrack.validatePluginPCM(header, 44L + 48_000L * 4L)

        // Wrong size should fail
        var failed = false
        try {
            ConnectTrack.validatePluginPCM(header, 44L + 100L)
        } catch (_: ConnectFailure) {
            failed = true
        }
        assertTrue(failed)
    }

    @Test
    fun relay415ErrorCategories() {
        val track = ConnectTrack.create(
            info = JSONObject().put("title", "Song").put("sourceId", "am").put("isLocal", false),
            l3 = JSONObject().put("streamPath", "/stream/abc_123"),
            direct = null,
            sessionId = UUID.randomUUID(),
        )!!
        val categories = listOf("source", "file", "unsupported", "container", "decoder", "pcm")
        val messages = categories.map { track.failure(415, it).message }.toSet()
        assertEquals(categories.size, messages.size)
        assertTrue(track.failure(415, "unknown").message.isNotEmpty())
    }

    @Test
    fun queueAcceptsOnlySyncedLocalPluginsAndRejectsPhoneRelay() {
        val sessionId = UUID.randomUUID()
        val payload = JSONObject()
            .put("handoffId", "h-1")
            .put(
                "snapshot",
                JSONObject()
                    .put("queueIndex", 0)
                    .put("playing", true)
                    .put("positionMs", 5000)
                    .put(
                        "queue",
                        JSONArray()
                            .put(JSONObject().put("title", "Track 1").put("sourceId", "p1").put("trackId", "t1").put("isLocal", false).put("durationMs", 120000))
                            .put(JSONObject().put("title", "Track 2").put("sourceId", "p2").put("trackId", "t2").put("isLocal", false).put("durationMs", 150000)),
                    ),
            )
            .put(
                "l3Tracks",
                JSONArray()
                    .put(JSONObject().put("queueIndex", 0).put("streamPath", "/stream/s0").put("lyricsPath", "/lyrics/s0"))
                    .put(JSONObject().put("queueIndex", 1).put("streamPath", "/stream/s1")),
            )

        // Without p1 synced locally, phone-relayed L3 tracks must be rejected.
        val rejected = runCatching {
            ConnectQueue.parse(payload, sessionId, supportsPluginRelay = true, localPluginIds = emptySet())
        }.isFailure
        assertTrue(rejected)

        // With p1 synced locally, only p1 is kept (and phone streamId is ignored).
        val queue = ConnectQueue.parse(
            payload,
            sessionId,
            supportsPluginRelay = true,
            localPluginIds = setOf("p1"),
        )
        assertEquals(1, queue.tracks.size)
        assertEquals("p1", queue.tracks[0].sourceId)
        assertEquals("t1", queue.tracks[0].trackId)
        assertNull(queue.tracks[0].streamId)
        assertNull(queue.tracks[0].direct)
        assertTrue(ConnectHello.CAPABILITIES.contains("tvPlugin"))
        assertTrue(ConnectHello.CAPABILITIES.contains("pluginDirect"))
        assertEquals(ConnectCommand.Seek(12.5), ConnectCommand.parse(JSONObject().put("action", "seek").put("value", 12.5)))
    }

    @Test
    fun pluginAudioExtensionAndZeroDurationStartPosition() {
        val sessionId = UUID.randomUUID()
        val track = ConnectTrack.create(
            info = JSONObject().put("title", "Stream").put("sourceId", "plugin").put("isLocal", false),
            l3 = JSONObject().put("streamPath", "/stream/p1"),
            direct = null,
            sessionId = sessionId,
        )!!
        assertEquals("mp3", track.audioExtension("audio/mpeg"))
        assertEquals("flac", track.audioExtension("audio/flac"))
        assertEquals("m4a", track.audioExtension("audio/mp4"))
        assertEquals("ogg", track.audioExtension("audio/ogg; codecs=opus"))
        assertEquals("webm", track.audioExtension("audio/webm"))
        assertEquals("wav", track.audioExtension("audio/wav"))

        var rejected = false
        try {
            track.audioExtension("text/html")
        } catch (_: ConnectFailure) {
            rejected = true
        }
        assertTrue(rejected)

        val queue = ConnectQueue(
            tracks = listOf(track),
            index = 0,
            position = 0.0,
            playing = true,
            id = "h-zero",
            sessionId = sessionId,
            omittedPlugins = 0,
            initialAge = 0.0,
        )
        assertEquals(0.0, queue.startPosition(0.0, 0.0), 1e-6)
    }

    companion object {
        fun makeWavHeader(channels: Int, frames: Int): ByteArray {
            val dataLen = frames * channels * 2
            val totalMinus8 = dataLen + 36
            val buf = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
            buf.put("RIFF".toByteArray(Charsets.US_ASCII))
            buf.putInt(totalMinus8)
            buf.put("WAVEfmt ".toByteArray(Charsets.US_ASCII))
            buf.putInt(16)
            buf.putShort(1)
            buf.putShort(channels.toShort())
            buf.putInt(48_000)
            buf.putInt(96_000 * channels)
            buf.putShort((2 * channels).toShort())
            buf.putShort(16)
            buf.put("data".toByteArray(Charsets.US_ASCII))
            buf.putInt(dataLen)
            return buf.array()
        }
    }
}
