// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.player

import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import com.sw1m813.sonara.tv.connect.RelayAsset
import java.io.IOException
import java.io.RandomAccessFile

/**
 * Media3 DataSource backed by a growing RelayAsset file on disk.
 * Reports exact expected remaining length so ExoPlayer can compute duration
 * and seek cleanly, while blocking read() until new bytes arrive or close()
 * interrupts it.
 */
@UnstableApi
class ProgressiveWavDataSource(
    private val asset: RelayAsset,
) : BaseDataSource(/* isNetwork = */ true) {

    class Factory(private val asset: RelayAsset) : DataSource.Factory {
        override fun createDataSource(): DataSource = ProgressiveWavDataSource(asset)
    }

    private var uri: Uri? = null
    private var file: RandomAccessFile? = null
    private var position: Long = 0L
    private var bytesRemaining: Long = C.LENGTH_UNSET.toLong()
    private var opened = false
    @Volatile
    private var closed = false

    override fun open(dataSpec: DataSpec): Long {
        closed = false
        uri = dataSpec.uri
        transferInitializing(dataSpec)

        var progress = asset.progress
        while (progress.file == null && progress.failure == null && !progress.complete && !closed) {
            asset.waitForUpdate(progress.receivedBytes, 200L)
            progress = asset.progress
        }
        if (closed) throw IOException("DataSource closed")
        progress.failure?.let { throw IOException(it.message ?: "Stream failed", it) }
        val target = progress.file ?: throw IOException("Audio file unavailable")

        val raf = RandomAccessFile(target, "r")
        file = raf
        position = dataSpec.position

        // If seeking beyond what has been written so far, wait for enough bytes.
        while (position > asset.progress.receivedBytes &&
            !asset.progress.complete &&
            asset.progress.failure == null &&
            !closed
        ) {
            asset.waitForUpdate(asset.progress.receivedBytes, 200L)
        }
        if (closed) {
            close()
            throw IOException("DataSource closed")
        }
        asset.progress.failure?.let {
            close()
            throw IOException(it.message ?: "Stream failed", it)
        }

        val current = asset.progress
        val total = current.expectedBytes
            ?: if (current.complete) current.receivedBytes else null
        if (total != null && position > total) {
            close()
            throw IOException("Seek position beyond end of stream")
        }
        raf.seek(position)

        bytesRemaining = when {
            dataSpec.length != C.LENGTH_UNSET.toLong() -> dataSpec.length
            total != null -> total - position
            else -> C.LENGTH_UNSET.toLong()
        }
        opened = true
        transferStarted(dataSpec)
        return bytesRemaining
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (bytesRemaining == 0L) return C.RESULT_END_OF_INPUT
        val raf = file ?: return C.RESULT_END_OF_INPUT

        val toRead = if (bytesRemaining == C.LENGTH_UNSET.toLong()) {
            length
        } else {
            minOf(length.toLong(), bytesRemaining).toInt()
        }

        while (!closed) {
            val state = asset.progress
            if (state.failure != null) {
                throw IOException(state.failure.message ?: "Stream interrupted", state.failure)
            }
            val available = state.receivedBytes - position
            if (available > 0L) {
                val readSize = minOf(toRead.toLong(), available).toInt()
                val read = raf.read(buffer, offset, readSize)
                if (read > 0) {
                    position += read
                    if (bytesRemaining != C.LENGTH_UNSET.toLong()) {
                        bytesRemaining -= read
                    }
                    bytesTransferred(read)
                    return read
                }
            }
            if (state.complete) {
                return C.RESULT_END_OF_INPUT
            }
            asset.waitForUpdate(state.receivedBytes, 200L)
        }
        return C.RESULT_END_OF_INPUT
    }

    override fun getUri(): Uri? = uri

    override fun close() {
        closed = true
        uri = null
        try {
            file?.close()
        } catch (_: IOException) {
        } finally {
            file = null
        }
        if (opened) {
            opened = false
            transferEnded()
        }
    }
}
