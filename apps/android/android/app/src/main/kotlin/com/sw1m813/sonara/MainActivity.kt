package com.sw1m813.sonara

import android.Manifest
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.view.MotionEvent
import android.window.OnBackInvokedDispatcher
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Bridges two things to Dart: the permissions and media index local music scanning needs,
 * and the playback MediaSession (foreground service, notification, lock screen).
 */
class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var pendingNotification: MethodChannel.Result? = null
    private var backChannel: MethodChannel? = null
    private var mediaChannel: MethodChannel? = null
    private var handlingBack = false
    private var pendingAllFiles: MethodChannel.Result? = null
    private var pendingOverlayPermission: MethodChannel.Result? = null
    private var pendingMicPermission: MethodChannel.Result? = null
    private var desktopLyricsChannel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private val audioPermission: String
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private fun granted(): Boolean =
        checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED

    /**
     * Apps targeting SDK 35 and up get predictive back by default, and from
     * Android 15 on the system never calls onBackPressed() for those apps: the
     * gesture is delivered to the back-invoked dispatcher instead. Without a
     * callback here the swipe fell through to the system default, which sent the
     * whole task to the background with Now Playing still open.
     */
    @Suppress("DEPRECATION")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            // Let adaptive displays boost touches even without discrete rate options.
            window.setFrameRateBoostOnTouchEnabled(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
            ) { onBackPressed() }
        }
    }

    // Cover the fling or page animation after a gesture. One pending callback
    // also bounds the request if a gesture never delivers UP or CANCEL.
    private val touchBoostMs = 900L
    private var boostUntil = 0L
    private var requestedHz = 0f
    private val power by lazy { getSystemService(PowerManager::class.java) }
    private val expireBoost = object : Runnable {
        override fun run() {
            val remaining = boostUntil - SystemClock.uptimeMillis()
            if (remaining > 0 && power?.isPowerSaveMode == false) {
                window.decorView.postDelayed(this, remaining)
            } else {
                releaseTouchBoost()
            }
        }
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && isActivityForeground) {
            when (event.actionMasked) {
                MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_OUTSIDE -> releaseTouchBoost()
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE, MotionEvent.ACTION_UP -> {
                    // MOVE only extends the deadline while the current boost is active.
                    val start = event.actionMasked == MotionEvent.ACTION_DOWN || event.eventTime >= boostUntil
                    boostUntil = event.eventTime + touchBoostMs
                    if (start && requestedHz == 0f) requestTouchBoost()
                }
            }
        }
        return super.dispatchTouchEvent(event)
    }

    private fun requestTouchBoost() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            !hasWindowFocus() || power?.isPowerSaveMode != false
        ) return
        val params = window.attributes
        if (params.preferredDisplayModeId != 0 || params.preferredRefreshRate != 0f) return
        val display = window.decorView.display ?: return
        val mode = display.mode
        val current = maxOf(display.refreshRate, mode.refreshRate)
        // Only switch within the active mode's seamless set. Leave higher rates
        // alone, and keep Android in charge of resolution and the final choice.
        val target = mode.alternativeRefreshRates
            .filter { it > current + 0.5f && it <= 120.5f }
            .maxOrNull() ?: return
        requestedHz = target
        params.preferredRefreshRate = target
        window.attributes = params
        window.decorView.postDelayed(expireBoost, touchBoostMs)
    }

    private fun releaseTouchBoost() {
        boostUntil = 0L
        if (requestedHz == 0f) return
        window.decorView.removeCallbacks(expireBoost)
        val params = window.attributes
        if (params.preferredRefreshRate == requestedHz) {
            params.preferredRefreshRate = 0f
            window.attributes = params
        }
        requestedHz = 0f
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) releaseTouchBoost()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestAudioPermission" -> {
                        if (granted()) {
                            result.success(true)
                        } else {
                            pending?.success(false)
                            pending = result
                            requestPermissions(permissionsToRequest(), 7301)
                        }
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                            PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else {
                            pendingNotification = result
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                7302,
                            )
                        }
                    }
                    "hasAllFiles" -> result.success(allFilesGranted())
                    "requestAllFiles" -> requestAllFiles(result)
                    else -> result.notImplemented()
                }
            }

        // Android's media index: sees audio files even where folder listings are restricted
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/library")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "queryAudio" -> {
                        val folders = ((call.arguments as? Map<*, *>)?.get("folders") as? List<*>)
                            ?.mapNotNull { it as? String }
                            ?: emptyList()
                        // Querying the media index touches disk, so never block the UI thread
                        Thread {
                            val rows = try {
                                queryAudio(folders)
                            } catch (_: Exception) {
                                null // No permission or a broken provider: Dart walks the folders instead
                            }
                            runOnUiThread { result.success(rows) }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }

        // Back at the root of the stack: keep the process alive in the background
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/window")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setAppIcon" -> {
                        val id = call.arguments as? Int
                        if (id == null || id !in 1..12) {
                            result.error("invalid_icon", null, null)
                            return@setMethodCallHandler
                        }
                        try {
                            // Enable first so the launcher always has a valid entry.
                            for (i in listOf(id) + (1..12).filter { it != id }) {
                                val component = ComponentName(packageName, "$packageName.Icon$i")
                                val current = packageManager.getComponentEnabledSetting(component)
                                val enabled = current == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                                    (current == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && i == 3)
                                if (enabled == (i == id)) continue
                                packageManager.setComponentEnabledSetting(
                                    component,
                                    if (i == id) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                                    else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                            }
                            result.success(null)
                        } catch (e: RuntimeException) {
                            result.error("launcher_icon", e.message, null)
                        }
                    }
                    "moveToBack" -> {
                        moveTaskToBack(true)
                        result.success(null)
                    }
                    // Project links (GitHub, the website) go to the system browser
                    "openUrl" -> {
                        val url = call.arguments as? String
                        if (url == null) {
                            result.success(false)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        val version = call.argument<String>("version")
                        if (path == null || version == null || pendingInstall != null) {
                            result.success("invalid")
                        } else {
                            prepareInstall(File(path), version, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // The app keeps its own page stack instead of Flutter routes, so the back
        // gesture is decided in Dart; see handleBack() in lib/main.dart.
        backChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/back")

        val media = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/media")
        mediaChannel = media
        PlaybackService.channel = media
        media.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val state = call.arguments as? Map<*, *>
                    if (state != null) {
                        @Suppress("UNCHECKED_CAST")
                        PlaybackService.update(state as Map<String, Any?>)
                        if (PlaybackService.needsService) ensureService()
                    }
                    result.success(null)
                }
                "artwork" -> {
                    (call.arguments as? ByteArray)?.let { PlaybackService.artwork(it) }
                    result.success(null)
                }
                "clear" -> {
                    PlaybackService.clear()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val connect = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yesplaymusic/connect")
        PlaybackService.connectChannel = connect
        connect.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    try {
                        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        if (multicastLock == null && wm != null) {
                            multicastLock = wm.createMulticastLock("SonaraConnect").apply {
                                setReferenceCounted(false)
                            }
                        }
                        if (multicastLock?.isHeld == false) {
                            multicastLock?.acquire()
                        }
                        result.success(multicastLock?.isHeld == true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "releaseMulticastLock" -> {
                    try {
                        if (multicastLock?.isHeld == true) {
                            multicastLock?.release()
                        }
                    } catch (_: Exception) {}
                    result.success(null)
                }
                "setRemoteVolumeMode" -> {
                    val args = call.arguments as? Map<*, *>
                    val enabled = args?.get("enabled") as? Boolean ?: false
                    val volume = (args?.get("volume") as? Number)?.toInt() ?: 50
                    val maxVolume = (args?.get("maxVolume") as? Number)?.toInt() ?: 100
                    val muted = args?.get("muted") as? Boolean ?: false
                    val peerId = args?.get("peerId") as? String
                    PlaybackService.setRemoteVolumeMode(enabled, volume, maxVolume, muted, peerId)
                    if (enabled && isActivityForeground && PlaybackService.needsService) {
                        ensureService()
                    }
                    result.success(null)
                }
                "ensureForeground" -> {
                    ensureService()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        val lyricsOverlay = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sonara/desktop_lyrics",
        )
        desktopLyricsChannel = lyricsOverlay
        DesktopLyricsOverlay.channel = lyricsOverlay
        lyricsOverlay.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(DesktopLyricsOverlay.hasPermission(this))
                "requestPermission" -> requestOverlayPermission(result)
                "getOrientation" -> result.success(DesktopLyricsOverlay.isLandscape(this))
                "setVisible" -> {
                    val show = (call.arguments as? Map<*, *>)?.get("visible") as? Boolean
                        ?: (call.arguments as? Boolean)
                        ?: false
                    result.success(DesktopLyricsOverlay.setVisible(this, show))
                }
                "updateStyle" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) DesktopLyricsOverlay.updateStyle(this, args)
                    result.success(null)
                }
                "updateLyric" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) DesktopLyricsOverlay.updateLyric(this, args)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "sonara/room_capture",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "probe" -> result.success(RawAudioCapture.probe(this))
                "hasPermission" -> result.success(
                    checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED
                )
                "requestPermission" -> {
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else {
                        pendingMicPermission?.success(false)
                        pendingMicPermission = result
                        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 7305)
                    }
                }
                "isHeadphoneConnected" -> result.success(
                    RawAudioCapture.isHeadphoneConnected(this)
                )
                "cancel" -> {
                    RawAudioCapture.cancel()
                    result.success(null)
                }
                "recordRawPcm" -> {
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(mapOf("ok" to false, "error" to "permission_denied"))
                        return@setMethodCallHandler
                    }
                    val durationMs = ((call.arguments as? Map<*, *>)?.get("durationMs") as? Number)
                        ?.toInt() ?: 6800
                    RawAudioCapture.recordRawPcm(this, durationMs) { payload ->
                        result.success(payload)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The media notification needs its own permission on Android 13+. */
    private fun permissionsToRequest(): Array<String> {
        val out = mutableListOf(audioPermission)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            out.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        return out.toTypedArray()
    }

    /**
     * Never finish the activity on the back gesture: ask Dart to close Now Playing or
     * walk its page stack, and background the task when the stack is already at the root.
     */
    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        val channel = backChannel
        if (channel == null) {
            moveTaskToBack(true)
            return
        }
        if (handlingBack) return
        handlingBack = true
        channel.invokeMethod("back", null, object : MethodChannel.Result {
            override fun success(result: Any?) {
                handlingBack = false
                if (result != true) moveTaskToBack(true)
            }

            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                handlingBack = false
                moveTaskToBack(true)
            }

            override fun notImplemented() {
                handlingBack = false
                moveTaskToBack(true)
            }
        })
    }

    private fun ensureService() {
        if (PlaybackService.isRunning) return
        val intent = Intent(this, PlaybackService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent)
            } else {
                startService(intent)
            }
        } catch (_: Exception) {
            // Android 12+ may disallow starting a foreground service while backgrounded.
        }
    }

    /** "All files access" exists from Android 11; before that the read permission is enough. */
    private fun allFilesGranted(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R || Environment.isExternalStorageManager()

    private fun requestAllFiles(result: MethodChannel.Result) {
        if (allFilesGranted()) {
            result.success(true)
            return
        }
        pendingAllFiles = result
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.fromParts("package", packageName, null),
                )
            )
        } catch (_: Exception) {
            // Some OEM builds only have the global page
            startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
        }
    }

    private fun requestOverlayPermission(result: MethodChannel.Result) {
        if (DesktopLyricsOverlay.hasPermission(this)) {
            result.success(true)
            return
        }
        pendingOverlayPermission?.success(false)
        pendingOverlayPermission = result
        try {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:$packageName"),
                )
            )
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
            } catch (_: Exception) {
                pendingOverlayPermission = null
                result.success(false)
            }
        }
    }

    private var pendingInstall: Pair<File, MethodChannel.Result>? = null

    // Requesting GET_SIGNATURES on newer releases returns the original signer
    // for a valid key rotation. Android also enforces signing lineage at install.
    @Suppress("DEPRECATION")
    private fun validUpdate(file: File, version: String): Boolean {
        val dir = file.canonicalFile.parentFile ?: return false
        if (dir.parentFile != File(cacheDir, "updates").canonicalFile ||
            !dir.name.startsWith("sonara-update-") || !file.isFile || file.extension != "apk"
        ) return false
        val flags = PackageManager.GET_SIGNATURES
        val installed = packageManager.getPackageInfo(packageName, flags)
        val candidate = packageManager.getPackageArchiveInfo(file.path, flags) ?: return false
        val signers = installed.signatures?.toSet().orEmpty()
        val newer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            candidate.longVersionCode > installed.longVersionCode
        } else {
            candidate.versionCode > installed.versionCode
        }
        return candidate.packageName == packageName && candidate.versionName == version &&
            newer && signers.isNotEmpty() && candidate.signatures?.toSet() == signers
    }

    private fun prepareInstall(file: File, version: String, result: MethodChannel.Result) {
        Thread {
            val valid = runCatching { validUpdate(file, version) }.getOrDefault(false)
            runOnUiThread {
                if (!valid || isFinishing || isDestroyed) {
                    result.success("invalid")
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                    !packageManager.canRequestPackageInstalls()
                ) {
                    pendingInstall = file to result
                    try {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.fromParts("package", packageName, null),
                            )
                        )
                    } catch (_: Exception) {
                        pendingInstall = null
                        result.success("permission")
                    }
                } else {
                    openInstaller(file, result)
                }
            }
        }.start()
    }

    private fun openInstaller(file: File, result: MethodChannel.Result) {
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            result.success("opened")
        } catch (_: Exception) {
            result.success("failed")
        }
    }

    override fun onDestroy() {
        releaseTouchBoost()
        pendingInstall?.second?.success("failed")
        pendingInstall = null
        pendingOverlayPermission?.success(false)
        pendingOverlayPermission = null
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
        if (PlaybackService.channel === mediaChannel) {
            PlaybackService.channel = null
            PlaybackService.connectChannel = null
        }
        if (DesktopLyricsOverlay.channel === desktopLyricsChannel) {
            DesktopLyricsOverlay.channel = null
        }
        super.onDestroy()
    }

    private var isActivityForeground = false
    // Let Android dispatch volume keys exactly once, including auto-repeat and in-call overrides.
    private val updateVolumeRoute: () -> Unit = {
        val controller = PlaybackService.remoteController
        mediaController = controller
        volumeControlStream = if (controller == null) {
            AudioManager.STREAM_MUSIC
        } else {
            AudioManager.USE_DEFAULT_STREAM_TYPE
        }
    }

    /** Answers a pending [requestAllFiles] once the user comes back from the system screen. */
    override fun onResume() {
        super.onResume()
        isActivityForeground = true
        PlaybackService.onVolumeRouteChanged = updateVolumeRoute
        updateVolumeRoute()
        // A first state update in the background may have been denied a service start.
        if (PlaybackService.needsService) ensureService()
        pendingInstall?.let { (file, result) ->
            pendingInstall = null
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                result.success("permission")
            } else {
                openInstaller(file, result)
            }
        }
        pendingOverlayPermission?.let { overlayResult ->
            pendingOverlayPermission = null
            overlayResult.success(DesktopLyricsOverlay.hasPermission(this))
        }
        val pendingResult = pendingAllFiles ?: return
        pendingAllFiles = null
        pendingResult.success(allFilesGranted())
    }

    override fun onPause() {
        isActivityForeground = false
        releaseTouchBoost()
        if (PlaybackService.onVolumeRouteChanged === updateVolumeRoute) {
            PlaybackService.onVolumeRouteChanged = null
        }
        mediaController = null
        super.onPause()
    }

    /**
     * Audio files the system media index knows about, limited to [folders]. Metadata comes
     * from the index, so unreadable folder listings don't matter here.
     */
    private fun queryAudio(folders: List<String>): List<Map<String, Any?>> {
        val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        }
        val columns = mutableListOf(
            MediaStore.Audio.Media.DATA,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.YEAR,
            MediaStore.Audio.Media.DATE_MODIFIED,
            MediaStore.Audio.Media.SIZE,
        )
        // Per-track album artist (and a real disc number) only exist from Android 11
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            columns.add(MediaStore.Audio.AudioColumns.ALBUM_ARTIST)
        }
        val selection = StringBuilder()
        val args = mutableListOf<String>()
        val roots = folders.map { it.trimEnd('/') }.filter { it.isNotEmpty() }
        // Only the folders the user picked: an empty list must not mean "the whole device"
        if (roots.isEmpty()) return emptyList()
        roots.forEachIndexed { i, root ->
            if (i > 0) selection.append(" OR ")
            selection.append("${MediaStore.Audio.Media.DATA} LIKE ? ESCAPE '\\'")
            args.add(escapeLike(root) + "/%")
        }

        val out = mutableListOf<Map<String, Any?>>()
        val cursor = contentResolver.query(
            uri,
            columns.toTypedArray(),
            selection.toString(),
            args.toTypedArray(),
            "${MediaStore.Audio.Media.DATA} ASC",
        ) ?: return out
        cursor.use { c ->
            val data = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
            val title = c.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
            val artist = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
            val album = c.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
            val duration = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
            val track = c.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
            val year = c.getColumnIndexOrThrow(MediaStore.Audio.Media.YEAR)
            val modified = c.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_MODIFIED)
            val size = c.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
            val albumArtist = c.getColumnIndex(MediaStore.Audio.AudioColumns.ALBUM_ARTIST)
            while (c.moveToNext()) {
                val path = c.getString(data)
                if (path.isNullOrEmpty()) continue
                // Multi-disc albums encode the disc number as track / 1000
                val trackNo = c.getInt(track)
                out.add(
                    mapOf(
                        "path" to path,
                        "title" to (c.getString(title) ?: ""),
                        "artist" to (c.getString(artist) ?: ""),
                        "album" to (c.getString(album) ?: ""),
                        "albumArtist" to
                            (if (albumArtist >= 0) c.getString(albumArtist) else null).orEmpty(),
                        "duration" to c.getLong(duration),
                        "disc" to trackNo / 1000,
                        "number" to trackNo % 1000,
                        "year" to c.getInt(year),
                        // DATE_MODIFIED is in seconds
                        "modified" to c.getLong(modified) * 1000L,
                        "size" to c.getLong(size),
                    )
                )
            }
        }
        return out
    }

    /** Escapes LIKE wildcards so a folder name with %, _ or \ still matches literally. */
    private fun escapeLike(s: String): String =
        s.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7305) {
            pendingMicPermission?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            pendingMicPermission = null
            return
        }
        if (requestCode == 7302) {
            pendingNotification?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
            )
            pendingNotification = null
            return
        }
        if (requestCode != 7301) return
        // Only the audio permission decides whether scanning may proceed
        pending?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
        pending = null
    }
}
