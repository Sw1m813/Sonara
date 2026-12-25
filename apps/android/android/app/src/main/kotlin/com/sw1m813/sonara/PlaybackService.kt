package com.sw1m813.sonara

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.VolumeProvider
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import io.flutter.plugin.common.MethodChannel

/**
 * Foreground service that keeps playback alive in the background and publishes a
 * MediaSession, so the system shows the current song (with play/pause, previous
 * and next) in the notification shade, on the lock screen and in the media
 * carousel. All commands are forwarded to Dart over `yesplaymusic/media`.
 */
class PlaybackService : Service() {
    companion object {
        const val ACTION_PLAY = "com.sw1m813.sonara.PLAY"
        const val ACTION_PAUSE = "com.sw1m813.sonara.PAUSE"
        const val ACTION_NEXT = "com.sw1m813.sonara.NEXT"
        const val ACTION_PREVIOUS = "com.sw1m813.sonara.PREVIOUS"

        private const val CHANNEL_ID = "com.sw1m813.sonara.playback"
        private const val NOTIFICATION_ID = 4711

        /// Set by MainActivity; commands from the notification go back through it.
        var channel: MethodChannel? = null

        /// Set by MainActivity; remote Connect volume key events go back through it.
        var connectChannel: MethodChannel? = null

        private var remoteVolumeEnabled = false
        private var remoteVolumeCurrent = 50
        private var remoteVolumeMax = 100

        fun setRemoteVolumeMode(enabled: Boolean, current: Int, max: Int) {
            val clampedMax = if (max > 0) max else 100
            val clampedCurrent = current.coerceIn(0, clampedMax)
            remoteVolumeEnabled = enabled
            remoteVolumeMax = clampedMax
            remoteVolumeCurrent = clampedCurrent
            instance?.applyVolumeMode()
        }

        private var instance: PlaybackService? = null

        /// State that arrived before the service was created.
        private var pending: Map<String, Any?>? = null
        private var pendingArt: ByteArray? = null

        fun update(state: Map<String, Any?>) {
            pending = state
            instance?.applyState(state)
        }

        fun artwork(bytes: ByteArray) {
            pendingArt = bytes
            instance?.applyArtwork(bytes)
        }

        fun clear() {
            pending = null
            pendingArt = null
            instance?.stopPlayback()
        }
    }

    private lateinit var session: MediaSession
    private lateinit var audioManager: AudioManager
    private var focusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var pausedByTransientFocus = false
    private var noisyReceiverRegistered = false
    private var title = ""
    private var artist = ""
    private var album = ""
    private var playing = false
    private var durationMs = 0L
    private var positionMs = 0L
    private var art: Bitmap? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private val focusChangeListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasAudioFocus = false
                pausedByTransientFocus = false
                if (playing) send("pause")
                send("audioDuck", 1.0)
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                if (playing) {
                    pausedByTransientFocus = true
                    send("pause")
                }
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                if (playing) send("audioDuck", 0.25)
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                send("audioDuck", 1.0)
                if (pausedByTransientFocus) {
                    pausedByTransientFocus = false
                    send("play")
                }
            }
        }
    }

    private val becomingNoisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY && playing) {
                pausedByTransientFocus = false
                send("pause")
            }
        }
    }

    private fun requestFocusIfNeeded() {
        if (remoteVolumeEnabled || hasAudioFocus) return
        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val req = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attrs)
                .setOnAudioFocusChangeListener(focusChangeListener)
                .setAcceptsDelayedFocusGain(false)
                .setWillPauseWhenDucked(false)
                .build()
                .also { focusRequest = it }
            audioManager.requestAudioFocus(req)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                focusChangeListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN
            )
        }
        hasAudioFocus = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonFocus() {
        if (!hasAudioFocus && focusRequest == null) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(focusChangeListener)
        }
        hasAudioFocus = false
    }

    private fun setNoisyReceiverRegistered(register: Boolean) {
        if (register == noisyReceiverRegistered) return
        if (register) {
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(becomingNoisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(becomingNoisyReceiver, filter)
            }
            noisyReceiverRegistered = true
        } else {
            try {
                unregisterReceiver(becomingNoisyReceiver)
            } catch (_: IllegalArgumentException) {
            }
            noisyReceiverRegistered = false
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        createChannel()
        session = MediaSession(this, "Sonara")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = send("play")
            override fun onPause() {
                pausedByTransientFocus = false
                send("pause")
            }
            override fun onStop() = send("stop")
            override fun onSkipToNext() = send("next")
            override fun onSkipToPrevious() = send("previous")
            override fun onSeekTo(pos: Long) = send("seek", pos / 1000.0)
        })
        session.setFlags(
            MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS
        )
        session.setSessionActivity(openAppIntent())
        session.isActive = true
        applyVolumeMode()

        pendingArt?.let { applyArtwork(it) }
        pending?.let { applyState(it) }
        // startForegroundService demands a foreground state within seconds, even
        // if the first state update hasn't arrived yet
        if (pending == null) startForegroundCompat(buildNotification())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PLAY -> send("play")
            ACTION_PAUSE -> {
                pausedByTransientFocus = false
                send("pause")
            }
            ACTION_NEXT -> send("next")
            ACTION_PREVIOUS -> send("previous")
        }
        return START_STICKY
    }

    override fun onDestroy() {
        setNoisyReceiverRegistered(false)
        abandonFocus()
        session.isActive = false
        session.release()
        instance = null
        super.onDestroy()
    }

    private fun send(method: String, arg: Any? = null) {
        channel?.invokeMethod(method, arg)
    }

    private fun applyVolumeMode() {
        if (remoteVolumeEnabled) {
            val provider = object : VolumeProvider(
                VOLUME_CONTROL_ABSOLUTE,
                remoteVolumeMax,
                remoteVolumeCurrent
            ) {
                override fun onSetVolumeTo(volume: Int) {
                    if (!remoteVolumeEnabled) return
                    val clamped = volume.coerceIn(0, remoteVolumeMax)
                    remoteVolumeCurrent = clamped
                    currentVolume = clamped
                    connectChannel?.invokeMethod("onRemoteVolumeChanged", clamped)
                }

                override fun onAdjustVolume(direction: Int) {
                    if (!remoteVolumeEnabled || direction == 0) return
                    val step = (remoteVolumeMax / 20).coerceAtLeast(1)
                    val next = (remoteVolumeCurrent + direction * step).coerceIn(0, remoteVolumeMax)
                    remoteVolumeCurrent = next
                    currentVolume = next
                    connectChannel?.invokeMethod("onRemoteVolumeChanged", next)
                }
            }
            session.setPlaybackToRemote(provider)
        } else {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            session.setPlaybackToLocal(attrs)
        }
    }

    private fun applyArtwork(bytes: ByteArray) {
        art = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        pending?.let { applyState(it) }
    }

    private fun applyState(state: Map<String, Any?>) {
        title = state["title"] as? String ?: ""
        artist = state["artist"] as? String ?: ""
        album = state["album"] as? String ?: ""
        playing = state["playing"] as? Boolean ?: false
        durationMs = ((state["duration"] as? Number)?.toDouble() ?: 0.0).toLong() * 1000
        positionMs = ((state["position"] as? Number)?.toDouble() ?: 0.0).toLong() * 1000

        if (title.isEmpty()) {
            stopPlayback()
            return
        }
        if (playing && !remoteVolumeEnabled) {
            requestFocusIfNeeded()
            setNoisyReceiverRegistered(true)
        } else {
            setNoisyReceiverRegistered(false)
            if (remoteVolumeEnabled) {
                abandonFocus()
            }
        }
        val metadata = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, album)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, durationMs)
            .apply { art?.let { putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, it) } }
            .build()
        session.setMetadata(metadata)
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or
                        PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or
                        PlaybackState.ACTION_SKIP_TO_NEXT or
                        PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                        PlaybackState.ACTION_SEEK_TO or
                        PlaybackState.ACTION_STOP
                )
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    positionMs,
                    if (playing) 1f else 0f
                )
                .build()
        )
        startForegroundCompat(buildNotification())
    }

    private fun stopPlayback() {
        setNoisyReceiverRegistered(false)
        pausedByTransientFocus = false
        abandonFocus()
        send("audioDuck", 1.0)
        session.setPlaybackState(
            PlaybackState.Builder().setState(PlaybackState.STATE_STOPPED, 0, 0f).build()
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Playback",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            setShowBadge(false)
            description = "Now playing controls"
        }
        manager.createNotificationChannel(channel)
    }

    private fun actionIntent(action: String): PendingIntent {
        val intent = Intent(this, PlaybackService::class.java).setAction(action)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }
        return PendingIntent.getService(this, action.hashCode(), intent, flags)
    }

    private fun openAppIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java)
            .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }
        return PendingIntent.getActivity(this, 0, intent, flags)
    }

    private fun action(
        icon: Int,
        title: String,
        action: String
    ): Notification.Action =
        Notification.Action.Builder(icon, title, actionIntent(action)).build()

    private fun buildNotification(): Notification {
        val playPause = if (playing) {
            action(android.R.drawable.ic_media_pause, "Pause", ACTION_PAUSE)
        } else {
            action(android.R.drawable.ic_media_play, "Play", ACTION_PLAY)
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_music)
            .setContentTitle(title)
            .setContentText(if (artist.isEmpty()) album else artist)
            .setLargeIcon(art)
            .setContentIntent(openAppIntent())
            .setOngoing(playing)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .addAction(action(android.R.drawable.ic_media_previous, "Previous", ACTION_PREVIOUS))
            .addAction(playPause)
            .addAction(action(android.R.drawable.ic_media_next, "Next", ACTION_NEXT))
            .setStyle(
                Notification.MediaStyle()
                    .setMediaSession(session.sessionToken)
                    .setShowActionsInCompactView(0, 1, 2)
            )
            .build()
    }
}
