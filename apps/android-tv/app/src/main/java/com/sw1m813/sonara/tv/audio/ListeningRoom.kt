// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ListeningRoom.swift using Android AudioManager routing.

package com.sw1m813.sonara.tv.audio

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class AudioOutputRoute(
    val id: String,
    val name: String,
    val isSpeaker: Boolean,
)

data class ListeningRoomState(
    val routeId: String = "",
    val output: String = "系统输出",
    val bypass: Boolean = true,
    val settings: RoomSettings = RoomSettings(),
    val plan: RoomPlan = RoomPlan.EMPTY,
) {
    val active: Boolean get() = !bypass && plan.isActive
    val summary: String
        get() = when {
            bypass -> "当前输出已旁路"
            !active -> "已关闭"
            else -> (if (settings.measurement == null) settings.placement.title else "听音位置校准") +
                " · " + settings.tone.title
        }
}

class ListeningRoom(context: Context) {
    private val appContext = context.applicationContext
    private val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val prefs = appContext.getSharedPreferences("sonara_tv_room", Context.MODE_PRIVATE)
    private val mainHandler = Handler(Looper.getMainLooper())

    private val _state = MutableStateFlow(ListeningRoomState())
    val state: StateFlow<ListeningRoomState> = _state.asStateFlow()

    var onApply: ((RoomPlan, Boolean) -> Unit)? = null
    var onRouteChanged: ((String) -> Unit)? = null

    private var registered = false
    private val callback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
            refresh()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
            refresh()
        }
    }

    init {
        refresh()
    }

    fun startMonitoring() {
        if (registered) return
        audioManager.registerAudioDeviceCallback(callback, mainHandler)
        registered = true
        refresh()
    }

    fun stopMonitoring() {
        if (!registered) return
        audioManager.unregisterAudioDeviceCallback(callback)
        registered = false
    }

    fun refresh() {
        val route = detectActiveRoute()
        val current = _state.value
        val outputName = route?.name ?: "系统输出"
        val nextId = route?.id ?: ""
        val bypass = route?.isSpeaker != true

        if (nextId != current.routeId) {
            val loaded = if (nextId.isNotEmpty()) {
                RoomSettings.fromJson(prefs.getString(prefKey(nextId), null)) ?: RoomSettings()
            } else {
                RoomSettings()
            }
            val plan = loaded.plan
            _state.value = ListeningRoomState(
                routeId = nextId,
                output = outputName,
                bypass = bypass,
                settings = loaded,
                plan = plan,
            )
            onApply?.invoke(plan, bypass)
            onRouteChanged?.invoke(nextId)
        } else if (outputName != current.output || bypass != current.bypass) {
            _state.value = current.copy(output = outputName, bypass = bypass)
            onApply?.invoke(current.plan, bypass)
        } else {
            onApply?.invoke(current.plan, bypass)
        }
    }

    fun updateSettings(transform: (RoomSettings) -> RoomSettings) {
        val current = _state.value
        val updated = transform(current.settings)
        if (updated == current.settings) return
        if (current.routeId.isNotEmpty()) {
            prefs.edit().putString(prefKey(current.routeId), updated.toJson()).apply()
        }
        val plan = updated.plan
        _state.value = current.copy(settings = updated, plan = plan)
        onApply?.invoke(plan, current.bypass)
    }

    fun toggle() {
        if (_state.value.bypass) return
        updateSettings { s ->
            val enabled = !s.enabled
            s.copy(enabled = enabled, strength = if (enabled && s.strength == 0.0) 0.85 else s.strength)
        }
    }

    private fun prefKey(routeId: String): String = "room.v1.$routeId"

    private fun detectActiveRoute(): AudioOutputRoute? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build()
            val routed = try {
                audioManager.getAudioDevicesForAttributes(attrs)
            } catch (_: Exception) {
                emptyList()
            }
            if (routed.isNotEmpty()) {
                if (routed.size > 1) {
                    val combinedName = routed.joinToString(" + ") { friendlyName(it) }
                    return AudioOutputRoute(id = "", name = combinedName, isSpeaker = false)
                }
                return toRoute(routed[0])
            }
        }

        // API 24–32 fallback: bypass if any headphone / headset / BT / hearing aid is attached.
        val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        if (outputs.isEmpty()) return null
        val bypassDevice = outputs.firstOrNull { isBypassType(it.type) }
        if (bypassDevice != null) {
            return toRoute(bypassDevice)
        }
        val speaker = outputs
            .filter { speakerPriority(it.type) > 0 }
            .maxByOrNull { speakerPriority(it.type) }
        return speaker?.let { toRoute(it) } ?: toRoute(outputs.first())
    }

    private fun toRoute(device: AudioDeviceInfo): AudioOutputRoute {
        val type = device.type
        val speaker = isSpeakerType(type)
        val id = if (speaker) "$type.${device.id}" else ""
        return AudioOutputRoute(id = id, name = friendlyName(device), isSpeaker = speaker)
    }

    private fun isSpeakerType(type: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && type == AudioDeviceInfo.TYPE_HDMI_EARC) {
            return true
        }
        return when (type) {
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_HDMI_ARC,
            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_LINE_DIGITAL,
            AudioDeviceInfo.TYPE_AUX_LINE,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            -> true
            else -> false
        }
    }

    private fun isBypassType(type: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            (type == AudioDeviceInfo.TYPE_BLE_HEADSET || type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
        ) {
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && type == AudioDeviceInfo.TYPE_HEARING_AID) {
            return true
        }
        return when (type) {
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            -> true
            else -> false
        }
    }

    private fun speakerPriority(type: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && type == AudioDeviceInfo.TYPE_HDMI_EARC) {
            return 7
        }
        return when (type) {
            AudioDeviceInfo.TYPE_HDMI_ARC -> 6
            AudioDeviceInfo.TYPE_HDMI -> 5
            AudioDeviceInfo.TYPE_LINE_DIGITAL -> 4
            AudioDeviceInfo.TYPE_LINE_ANALOG -> 3
            AudioDeviceInfo.TYPE_AUX_LINE -> 2
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> 1
            else -> 0
        }
    }

    private fun friendlyName(device: AudioDeviceInfo): String {
        val product = device.productName?.toString()?.trim().orEmpty()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            when (device.type) {
                AudioDeviceInfo.TYPE_HDMI_EARC -> return product.ifEmpty { "HDMI eARC" }
                AudioDeviceInfo.TYPE_BLE_HEADSET,
                AudioDeviceInfo.TYPE_BLE_SPEAKER,
                -> return product.ifEmpty { "蓝牙音频" }
            }
        }
        return when (device.type) {
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "扬声器"
            AudioDeviceInfo.TYPE_HDMI_ARC -> product.ifEmpty { "HDMI ARC" }
            AudioDeviceInfo.TYPE_HDMI -> product.ifEmpty { "HDMI" }
            AudioDeviceInfo.TYPE_LINE_DIGITAL -> product.ifEmpty { "光纤 / 数字输出" }
            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_AUX_LINE,
            -> product.ifEmpty { "线路输出" }
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            -> product.ifEmpty { "蓝牙音频" }
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            -> product.ifEmpty { "耳机" }
            else -> product.ifEmpty { "系统输出" }
        }
    }
}
