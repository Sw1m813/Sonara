// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv.player

import android.content.Context
import android.net.Uri
import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.RawResourceDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.sw1m813.sonara.tv.R
import com.sw1m813.sonara.tv.audio.RoomEqAudioProcessor
import com.sw1m813.sonara.tv.audio.RoomPlan
import com.sw1m813.sonara.tv.connect.ConnectFailure
import com.sw1m813.sonara.tv.connect.RelayAsset
import kotlinx.coroutines.CompletableDeferred
import java.io.File
import kotlin.math.max

/**
 * Unified Media3 (ExoPlayer) engine powering:
 * - Built-in demo track (res/raw/after_the_tide.mp3)
 * - Complete local relay files (MP3/M4A/FLAC/WAV)
 * - Progressive streaming WAV (L3 plugin relay)
 * - Direct HTTPS audio URLs (L1 pluginDirect)
 *
 * Every path routes decoded PCM through [RoomEqAudioProcessor] so toggling
 * Room Acoustics, placement, tone, or strength takes effect immediately.
 */
@OptIn(UnstableApi::class)
class Media3PlayerEngine private constructor(
    context: Context,
    private val mediaSourceFactory: () -> androidx.media3.exoplayer.source.MediaSource,
    private val durationHintSeconds: Double,
    val isDirect: Boolean,
    val isStreaming: Boolean,
    initialPlan: RoomPlan,
    initialBypass: Boolean,
) {
    private val eqProcessor = RoomEqAudioProcessor(initialPlan, initialBypass)
    private val player: ExoPlayer
    private var preparedDeferred: CompletableDeferred<Unit>? = null
    private var endedCallback: (() -> Unit)? = null
    private var released = false
    @Volatile
    private var failure: Throwable? = null
    private var prepared = false

    val streamFailure: Throwable? get() = failure

    val duration: Double
        get() {
            if (released) return durationHintSeconds
            val ms = player.duration
            return if (ms != C.TIME_UNSET && ms > 0L) ms / 1000.0 else durationHintSeconds
        }

    val position: Double
        get() {
            if (released) return 0.0
            val ms = player.currentPosition
            if (ms <= 0L) return 0.0
            val sec = ms / 1000.0
            val d = duration
            return if (d > 0.0) sec.coerceIn(0.0, d) else sec
        }

    val isRunning: Boolean
        get() = !released && failure == null &&
            (player.playWhenReady || player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)

    val isBuffering: Boolean
        get() = !released && failure == null && player.playbackState == Player.STATE_BUFFERING

    val bufferedFraction: Double
        get() {
            if (released) return 0.0
            val d = player.duration
            return if (d != C.TIME_UNSET && d > 0L) {
                (player.bufferedPosition.toDouble() / d.toDouble()).coerceIn(0.0, 1.0)
            } else {
                0.0
            }
        }

    val secondsAhead: Double
        get() {
            if (released) return 0.0
            return max(0.0, (player.bufferedPosition - player.currentPosition) / 1000.0)
        }

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            when (playbackState) {
                Player.STATE_READY -> {
                    prepared = true
                    preparedDeferred?.complete(Unit)
                    preparedDeferred = null
                }
                Player.STATE_ENDED -> {
                    val cb = endedCallback
                    endedCallback = null
                    cb?.invoke()
                }
                else -> Unit
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            val wrapped = ConnectFailure(
                if (isDirect) "直连音频无法播放，请检查网络或链接是否有效。"
                else "无法解码这首音频文件。",
            )
            failure = wrapped
            preparedDeferred?.completeExceptionally(wrapped)
            preparedDeferred = null
        }
    }

    init {
        val renderersFactory = object : DefaultRenderersFactory(context.applicationContext) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioTrackPlaybackParams: Boolean,
            ): AudioSink = DefaultAudioSink.Builder(context)
                .setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioProcessors(arrayOf(eqProcessor))
                .build()
        }

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(
                /* minBufferMs = */ if (isDirect) 12_000 else 2_500,
                /* maxBufferMs = */ if (isDirect) 30_000 else 15_000,
                /* bufferForPlaybackMs = */ if (isDirect) 1_500 else 500,
                /* bufferForPlaybackAfterRebufferMs = */ if (isDirect) 2_500 else 750,
            )
            .build()

        val audioAttrs = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        player = ExoPlayer.Builder(context.applicationContext, renderersFactory)
            .setLoadControl(loadControl)
            .setAudioAttributes(audioAttrs, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .build()
        player.addListener(listener)
    }

    fun apply(plan: RoomPlan, bypass: Boolean) {
        eqProcessor.update(plan, bypass)
    }

    suspend fun prepare() {
        if (released) throw ConnectFailure("播放器已释放")
        if (prepared) return
        failure?.let { throw it }
        val deferred = preparedDeferred ?: CompletableDeferred<Unit>().also {
            preparedDeferred = it
            player.setMediaSource(mediaSourceFactory())
            player.playWhenReady = false
            player.prepare()
        }
        deferred.await()
    }

    fun playFrom(seconds: Double, onEnded: () -> Unit) {
        if (released) return
        if (!prepared) {
            player.setMediaSource(mediaSourceFactory())
            player.prepare()
            prepared = true
        }
        endedCallback = onEnded
        val targetMs = max(0L, (seconds * 1000.0).toLong())
        if (targetMs > 0L || player.currentPosition > 250L) {
            player.seekTo(targetMs)
        }
        player.playWhenReady = true
    }

    fun pause() {
        if (released) return
        endedCallback = null
        player.playWhenReady = false
        player.pause()
    }

    fun release() {
        if (released) return
        released = true
        endedCallback = null
        preparedDeferred?.cancel()
        preparedDeferred = null
        player.removeListener(listener)
        player.stop()
        player.release()
    }

    companion object {
        fun forDemo(context: Context, plan: RoomPlan, bypass: Boolean): Media3PlayerEngine {
            val appCtx = context.applicationContext
            val uri = RawResourceDataSource.buildRawResourceUri(R.raw.after_the_tide)
            return Media3PlayerEngine(
                context = appCtx,
                mediaSourceFactory = {
                    val factory = androidx.media3.datasource.DefaultDataSource.Factory(appCtx)
                    ProgressiveMediaSource.Factory(factory).createMediaSource(MediaItem.fromUri(uri))
                },
                durationHintSeconds = 48.0,
                isDirect = false,
                isStreaming = false,
                initialPlan = plan,
                initialBypass = bypass,
            )
        }

        fun forFile(context: Context, file: File, durationHint: Double, plan: RoomPlan, bypass: Boolean): Media3PlayerEngine {
            val appCtx = context.applicationContext
            val uri = Uri.fromFile(file)
            return Media3PlayerEngine(
                context = appCtx,
                mediaSourceFactory = {
                    val factory = androidx.media3.datasource.DefaultDataSource.Factory(appCtx)
                    ProgressiveMediaSource.Factory(factory).createMediaSource(MediaItem.fromUri(uri))
                },
                durationHintSeconds = durationHint,
                isDirect = false,
                isStreaming = false,
                initialPlan = plan,
                initialBypass = bypass,
            )
        }

        fun forProgressiveWav(context: Context, asset: RelayAsset, plan: RoomPlan, bypass: Boolean): Media3PlayerEngine {
            val appCtx = context.applicationContext
            val frames = asset.progress.totalFrames
            val durationHint = if (frames > 0) frames / 48_000.0 else asset.track.duration
            return Media3PlayerEngine(
                context = appCtx,
                mediaSourceFactory = {
                    ProgressiveMediaSource.Factory(ProgressiveWavDataSource.Factory(asset))
                        .createMediaSource(MediaItem.fromUri(Uri.parse("sonara://relay/${asset.track.id}.wav")))
                },
                durationHintSeconds = durationHint,
                isDirect = false,
                isStreaming = true,
                initialPlan = plan,
                initialBypass = bypass,
            )
        }

        fun forDirectUrl(
            context: Context,
            url: String,
            durationHint: Double,
            plan: RoomPlan,
            bypass: Boolean,
            headers: Map<String, String> = emptyMap(),
            mimeType: String = "",
        ): Media3PlayerEngine {
            val appCtx = context.applicationContext
            val cleanHeaders = LinkedHashMap<String, String>()
            var userAgent = "SonaraTV/0.1.5 (Android)"
            for ((k, v) in headers) {
                if (k.equals("user-agent", ignoreCase = true)) {
                    userAgent = v
                } else {
                    cleanHeaders[k] = v
                }
            }
            val httpFactory = DefaultHttpDataSource.Factory()
                .setConnectTimeoutMs(10_000)
                .setReadTimeoutMs(15_000)
                .setAllowCrossProtocolRedirects(url.startsWith("http://", ignoreCase = true))
                .setUserAgent(userAgent)
            if (cleanHeaders.isNotEmpty()) {
                httpFactory.setDefaultRequestProperties(cleanHeaders)
            }
            val mediaItemBuilder = MediaItem.Builder().setUri(Uri.parse(url))
            if (mimeType.isNotEmpty()) {
                mediaItemBuilder.setMimeType(mimeType)
            }
            val mediaItem = mediaItemBuilder.build()
            return Media3PlayerEngine(
                context = appCtx,
                mediaSourceFactory = {
                    DefaultMediaSourceFactory(httpFactory).createMediaSource(mediaItem)
                },
                durationHintSeconds = durationHint,
                isDirect = true,
                isStreaming = false,
                initialPlan = plan,
                initialBypass = bypass,
            )
        }
    }
}
