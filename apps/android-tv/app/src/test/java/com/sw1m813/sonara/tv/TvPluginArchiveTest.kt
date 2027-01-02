// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.plugin.Base64Compat
import com.sw1m813.sonara.tv.plugin.TvArchive
import com.sw1m813.sonara.tv.plugin.TvArchiveTransfer
import com.sw1m813.sonara.tv.plugin.TvPlugin
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class TvPluginArchiveTest {

    private fun buildZip(entries: Map<String, String>): ByteArray {
        val bos = ByteArrayOutputStream()
        ZipOutputStream(bos).use { zos ->
            for ((name, content) in entries) {
                zos.putNextEntry(ZipEntry(name))
                zos.write(content.toByteArray(Charsets.UTF_8))
                zos.closeEntry()
            }
        }
        return bos.toByteArray()
    }

    @Test
    fun chunkedTransferVerifiesSha256AndParsesValidPlugin() {
        val manifest = """
            {"id":"demo.music","name":"Demo","version":"1.0.0","main":"index.js","permissions":{"network":["api.example.com"]}}
        """.trimIndent()
        val zipBytes = buildZip(
            mapOf(
                "pkg/plugin.json" to manifest,
                "pkg/index.js" to "import { helper } from './lib/helper.js'; export async function search(){return {tracks:[]}} export async function stream(){return {url:helper()}}",
                "pkg/lib/helper.js" to "export function helper(){return 'https://example.com/a.mp3'}",
            ),
        )
        val sha = TvArchiveTransfer.sha256Hex(zipBytes)
        val transfer = TvArchiveTransfer("msg-1", zipBytes.size)
        val chunk1 = zipBytes.copyOfRange(0, zipBytes.size / 2)
        val chunk2 = zipBytes.copyOfRange(zipBytes.size / 2, zipBytes.size)

        assertTrue(
            transfer.append(
                JSONObject()
                    .put("offset", 0)
                    .put("length", zipBytes.size)
                    .put("bytes", Base64Compat.encode(chunk1)),
            ),
        )
        assertTrue(
            transfer.append(
                JSONObject()
                    .put("offset", chunk1.size)
                    .put("length", zipBytes.size)
                    .put("bytes", Base64Compat.encode(chunk2)),
            ),
        )

        val offer = JSONObject()
            .put("id", "demo.music")
            .put("name", "Demo")
            .put("version", "1.0.0")
            .put("main", "index.js")
            .put("zipLength", zipBytes.size)
            .put("zipSHA256", sha)
            .put("storage", JSONObject().put("authToken", "secret-123"))

        assertTrue(transfer.verified(offer))
        val archive = TvArchive.parse(transfer.bytes(), offer)
        assertEquals("pkg/", archive.root)
        assertTrue(archive.modules.containsKey("index.js"))
        assertTrue(archive.modules.containsKey("lib/helper.js"))

        val tempRoot = File(System.getProperty("java.io.tmpdir"), "sonara-test-root-${System.nanoTime()}")
        val scratchRoot = File(System.getProperty("java.io.tmpdir"), "sonara-test-scratch-${System.nanoTime()}")
        val plugin = TvPlugin.fromOfferAndArchive(tempRoot, scratchRoot, offer, archive)
        assertNotNull(plugin)
        assertTrue(plugin!!.sessionOnly)
        assertTrue(plugin.hasLoginState)
        assertEquals(listOf("api.example.com"), plugin.networkHosts)
        assertTrue(plugin.files["index.js"]!!.contains("'lib/helper.js'"))
        plugin.revoke()
        tempRoot.deleteRecursively()
        scratchRoot.deleteRecursively()
    }

    @Test
    fun rejectsZipSlipAndMismatchedManifestId() {
        val evilZip = buildZip(
            mapOf(
                "plugin.json" to """{"id":"demo.evil","main":"index.js"}""",
                "../escape.js" to "export default 1;",
            ),
        )
        val offer = JSONObject().put("id", "demo.evil").put("main", "index.js")
        val failed = runCatching { TvArchive.parse(evilZip, offer) }.isFailure
        assertTrue(failed)

        val mismatchZip = buildZip(
            mapOf(
                "plugin.json" to """{"id":"other.id","main":"index.js"}""",
                "index.js" to "export async function search(){}",
            ),
        )
        val mismatchFailed = runCatching { TvArchive.parse(mismatchZip, offer) }.isFailure
        assertTrue(mismatchFailed)

        val badTransfer = TvArchiveTransfer("msg-2", 10)
        assertFalse(
            badTransfer.append(
                JSONObject()
                    .put("offset", 1)
                    .put("length", 10)
                    .put("bytes", Base64Compat.encode("abc".toByteArray())),
            ),
        )
    }

    @Test
    fun normalizesPluginLyricsShapes() {
        val lrcRes = JSONObject().put("lrc", "[00:01.00]Hi").put("translation", "[00:01.00]你好")
        val norm = TvPlugin.normalizePluginLyricsResponse(lrcRes)
        assertNotNull(norm)
        val parsed = com.sw1m813.sonara.tv.player.LrcParser.parse(norm)
        assertEquals(1, parsed.size)
        assertEquals("Hi", parsed[0].text)
        assertEquals("你好", parsed[0].translation)
    }

    @Test
    fun parsesDiscoverHomePlaylistsAlbumsAndDetails() {
        val homeJson = JSONObject(
            """
            {
              "sections": [
                {
                  "title": "Recommended",
                  "playlists": [
                    {"id": "pl-1", "name": "深夜歌单", "owner": "Sw1m", "trackCount": 12, "images": {"large": "https://cdn.example.com/pl1.jpg"}}
                  ],
                  "albums": [
                    {"id": "al-1", "name": "潮汐专辑", "artists": [{"name": "Sonara"}], "released": "2026-05-01", "cover": "https://cdn.example.com/al1.jpg"}
                  ],
                  "modes": [
                    {"title": "每日推荐", "subtitle": "每天更新", "playlist": "pl-daily", "imageUrl": "https://cdn.example.com/daily.jpg"}
                  ]
                }
              ]
            }
            """.trimIndent(),
        )
        val discover = TvPlugin.parseDiscoverFromHome(homeJson)
        assertEquals(2, discover.playlists.size)
        assertEquals("pl-1", discover.playlists[0].id)
        assertEquals("https://cdn.example.com/pl1.jpg", discover.playlists[0].coverUrl)
        assertEquals("pl-daily", discover.playlists[1].id)
        assertEquals(1, discover.albums.size)
        assertEquals("Sonara", discover.albums[0].artist)
        assertEquals("https://cdn.example.com/al1.jpg", discover.albums[0].coverUrl)

        val albumDetail = TvPlugin.parseAlbumDetail(
            JSONObject(
                """
                {
                  "album": {"id": "al-1", "name": "潮汐专辑", "artists": [{"name": "Sonara"}], "picUrl": "https://cdn.example.com/al1.jpg"},
                  "tracks": [{"id": "t-1", "name": "第一首", "duration": 180000}]
                }
                """.trimIndent(),
            ),
        )
        assertEquals("潮汐专辑", albumDetail.first?.name)
        assertEquals(1, albumDetail.second.size)
        assertEquals("https://cdn.example.com/al1.jpg", albumDetail.second[0].coverUrl)

        val plDetail = TvPlugin.parsePlaylistDetail(
            JSONObject(
                """
                {
                  "id": "pl-1",
                  "name": "深夜歌单",
                  "imageUrl": "https://cdn.example.com/pl1.jpg",
                  "tracks": [{"id": "t-2", "name": "第二首", "artist": "Artist"}]
                }
                """.trimIndent(),
            ),
        )
        assertEquals("深夜歌单", plDetail.first?.name)
        assertEquals(1, plDetail.second.size)
        assertEquals("t-2", plDetail.second[0].id)
    }

    @Test
    fun purgeDirsRemovesLegacyAndSessionData() {
        val pluginRoot = File(System.getProperty("java.io.tmpdir"), "sonara-purge-root-${System.nanoTime()}")
        val scratchRoot = File(System.getProperty("java.io.tmpdir"), "sonara-purge-scratch-${System.nanoTime()}")
        File(pluginRoot, "data/demo").mkdirs()
        File(pluginRoot, "plugins.json").writeText("[]")
        File(scratchRoot, "sess-1").mkdirs()
        File(scratchRoot, "sess-1/storage.json").writeText("""{"token":"secret"}""")

        TvPlugin.purgeDirs(pluginRoot, scratchRoot)
        assertFalse(pluginRoot.exists())
        assertFalse(scratchRoot.exists())
    }
}
