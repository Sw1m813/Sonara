// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ConnectDiscovery.swift.

package com.sw1m813.sonara.tv.connect

import android.content.Context
import android.net.wifi.WifiManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketTimeoutException

/**
 * Passive IPv4 UDP broadcast discovery on port 37422 while the add-device screen is visible.
 */
class ConnectDiscovery(context: Context) {
    private val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val _sources = MutableStateFlow<List<NearbySource>>(emptyList())
    val sources: StateFlow<List<NearbySource>> = _sources.asStateFlow()

    private var job: Job? = null
    private var socket: DatagramSocket? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    fun start() {
        if (job?.isActive == true) return
        val s = try {
            DatagramSocket(null).apply {
                reuseAddress = true
                broadcast = true
                soTimeout = 500
                bind(InetSocketAddress(DISCOVERY_PORT))
            }
        } catch (_: Exception) {
            return
        }
        socket = s
        multicastLock = try {
            wifiManager?.createMulticastLock("sonara-tv-discovery")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Exception) {
            null
        }
        job = scope.launch {
            val lastSeen = HashMap<String, Long>()
            var current = ArrayList<NearbySource>()
            val buffer = ByteArray(NearbySource.PACKET_LIMIT + 1)
            val packet = DatagramPacket(buffer, buffer.size)

            while (isActive) {
                val now = System.nanoTime()
                val expiry = 60_000_000_000L
                val iterator = lastSeen.entries.iterator()
                while (iterator.hasNext()) {
                    if (now - iterator.next().value >= expiry) iterator.remove()
                }
                val next = ArrayList<NearbySource>(current.filter { lastSeen.containsKey(it.id) })

                try {
                    s.receive(packet)
                    val len = packet.length
                    val sender = packet.address?.hostAddress
                    if (len in 1..NearbySource.PACKET_LIMIT && sender != null) {
                        val copy = buffer.copyOf(len)
                        val source = NearbySource.parse(copy, sender)
                        if (source != null && source.id != PROBE_ID) {
                            val existing = next.firstOrNull { it.id == source.id }
                            if (existing != null) {
                                if (existing == source) lastSeen[source.id] = now
                            } else if (next.size < 24) {
                                next.add(source)
                                lastSeen[source.id] = now
                            }
                        }
                    }
                } catch (_: SocketTimeoutException) {
                    // Normal periodic wake to expire stale beacons.
                } catch (_: Exception) {
                    break
                }

                if (next != current) {
                    current = next
                    _sources.value = next.toList()
                }
            }
        }
        sendProbe()
    }

    /** Broadcasts an active YPMC1 discovery probe so nearby Connect peers reply immediately. */
    fun sendProbe() {
        val activeSocket = socket ?: return
        scope.launch {
            val hosts = QRSource.lanIpv4Addresses()
            val primaryHost = hosts.firstOrNull().orEmpty()
            val json = JSONObject()
                .put("svc", "_ypmconnect._tcp")
                .put("pv", 1)
                .put("id", PROBE_ID)
                .put("name", "Sonara · Android TV")
                .put("host", primaryHost)
                .put("hosts", JSONArray(hosts))
                .put("port", 37421)
                .put("fp", "0".repeat(64))
                .put("probe", true)
            val payload = ("YPMC1:$json").toByteArray(Charsets.UTF_8)

            val targets = LinkedHashSet<String>()
            for (ip in hosts) {
                val parts = ip.split('.')
                if (parts.size == 4) {
                    targets.add("${parts[0]}.${parts[1]}.${parts[2]}.255")
                }
            }
            targets.add("255.255.255.255")
            targets.add("224.0.0.251")

            for (target in targets) {
                try {
                    val addr = InetAddress.getByName(target)
                    activeSocket.send(DatagramPacket(payload, payload.size, addr, DISCOVERY_PORT))
                } catch (_: Exception) {
                }
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        try {
            socket?.close()
        } catch (_: Exception) {
        } finally {
            socket = null
        }
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Exception) {
        } finally {
            multicastLock = null
        }
        if (_sources.value.isNotEmpty()) _sources.value = emptyList()
    }

    companion object {
        private const val DISCOVERY_PORT = 37422
        private const val PROBE_ID = "sonara-tv-probe"
    }
}
