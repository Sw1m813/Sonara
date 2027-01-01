// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later
// Kotlin port of SonaraTV's ConnectQR.swift compatible with CryptoKit AES-256-GCM (SonaraTV/1).

package com.sw1m813.sonara.tv.connect

import android.graphics.Bitmap
import android.graphics.Color
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.io.DataInputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.atomic.AtomicInteger
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

data class QRSource(
    val name: String,
    val address: ConnectAddress,
    val invitation: ConnectInvitation,
) {
    companion object {
        val AAD: ByteArray = "SonaraTV/1".toByteArray(Charsets.UTF_8)
        private const val NONCE_BYTES = 12
        private const val TAG_BITS = 128

        fun isLan(host: String): Boolean = NetValidation.isLanIpv4(host)

        /**
         * Decodes a CryptoKit AES.GCM.SealedBox.combined packet:
         * [12-byte nonce][ciphertext][16-byte tag] authenticated with AAD "SonaraTV/1".
         */
        fun decode(packet: ByteArray, fromHost: String, keyBytes: ByteArray): QRSource? {
            if (!isLan(fromHost) || packet.size !in 29..4124 || keyBytes.size != 32) return null
            val plaintext = try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                val spec = GCMParameterSpec(TAG_BITS, packet, 0, NONCE_BYTES)
                cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keyBytes, "AES"), spec)
                cipher.updateAAD(AAD)
                cipher.doFinal(packet, NONCE_BYTES, packet.size - NONCE_BYTES)
            } catch (_: Exception) {
                return null
            }
            val link = String(plaintext, Charsets.UTF_8)
            val parsed = try {
                ConnectInvitation.parse(link)
            } catch (_: Exception) {
                return null
            }
            // Never use a different host supplied inside the scan payload to contact a third party.
            val address = parsed.addresses.firstOrNull { it.host == fromHost } ?: return null
            return QRSource(name = parsed.name, address = address, invitation = parsed)
        }

        fun encodeForTest(link: String, keyBytes: ByteArray, nonce: ByteArray = ByteArray(NONCE_BYTES).also { SecureRandom().nextBytes(it) }): ByteArray {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(TAG_BITS, nonce))
            cipher.updateAAD(AAD)
            val ct = cipher.doFinal(link.toByteArray(Charsets.UTF_8))
            return nonce + ct
        }

        fun lanIpv4Addresses(): List<String> {
            val result = ArrayList<String>()
            try {
                val interfaces = NetworkInterface.getNetworkInterfaces() ?: return result
                while (interfaces.hasMoreElements()) {
                    val nif = interfaces.nextElement()
                    if (!nif.isUp || nif.isLoopback || nif.isVirtual) continue
                    val addrs = nif.inetAddresses
                    while (addrs.hasMoreElements()) {
                        val addr = addrs.nextElement()
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            val host = addr.hostAddress ?: continue
                            if (isLan(host) && !result.contains(host)) {
                                result.add(host)
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            }
            return result
        }
    }
}

data class ConnectQrState(
    val bitmap: Bitmap? = null,
    val source: QRSource? = null,
    val error: String? = null,
    val addresses: List<String> = emptyList(),
    val host: String = "",
)

class ConnectQR {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _state = MutableStateFlow(ConnectQrState())
    val state: StateFlow<ConnectQrState> = _state.asStateFlow()

    @Volatile
    private var serverSocket: ServerSocket? = null
    @Volatile
    private var keyBytes: ByteArray? = null
    @Volatile
    private var expiresAtNano: Long = 0L
    private var acceptJob: Job? = null
    private var timerJob: Job? = null
    private val activeConnections = AtomicInteger(0)

    fun start(preferredHost: String? = null) {
        stop()
        val addresses = QRSource.lanIpv4Addresses()
        val host = addresses.firstOrNull { it == preferredHost } ?: addresses.firstOrNull()
        if (host == null) {
            _state.value = ConnectQrState(error = "未找到局域网地址。请连接 Wi-Fi 或以太网后重试。")
            return
        }
        val server = try {
            ServerSocket(0, 4, InetAddress.getByName(host))
        } catch (_: Exception) {
            fail()
            return
        }
        val port = server.localPort
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val tokenHex = key.joinToString("") { "%02x".format(it) }
        val payload = "ypmconnect://tv1?host=$host&port=$port&key=$tokenHex"
        val bitmap = generateQrBitmap(payload, 480)
        if (bitmap == null) {
            try {
                server.close()
            } catch (_: Exception) {
            }
            fail()
            return
        }

        serverSocket = server
        keyBytes = key
        expiresAtNano = System.nanoTime() + 120_000_000_000L
        _state.value = ConnectQrState(
            bitmap = bitmap,
            addresses = addresses,
            host = host,
        )

        acceptJob = scope.launch {
            while (!server.isClosed) {
                val client = try {
                    server.accept()
                } catch (_: Exception) {
                    break
                }
                if (activeConnections.get() >= 4 || keyBytes == null || System.nanoTime() >= expiresAtNano) {
                    try {
                        client.close()
                    } catch (_: Exception) {
                    }
                    continue
                }
                activeConnections.incrementAndGet()
                scope.launch {
                    try {
                        handleClient(client, server)
                    } finally {
                        activeConnections.decrementAndGet()
                        try {
                            client.close()
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        }

        timerJob = scope.launch {
            delay(120_000L)
            if (serverSocket === server && _state.value.source == null) {
                start(host)
            }
        }
    }

    private fun handleClient(client: Socket, owner: ServerSocket) {
        client.soTimeout = 5000
        val sender = client.inetAddress?.hostAddress ?: return
        if (!QRSource.isLan(sender)) return
        val input = DataInputStream(client.getInputStream())
        val length = input.readUnsignedShort()
        if (length !in 29..4124) return
        val body = ByteArray(length)
        input.readFully(body)
        val currentKey = keyBytes ?: return
        if (serverSocket !== owner || System.nanoTime() >= expiresAtNano) return
        val offer = QRSource.decode(body, sender, currentKey) ?: return

        // Acknowledge receipt; user must still approve the source on the TV.
        try {
            client.getOutputStream().apply {
                write(byteArrayOf(1))
                flush()
            }
        } catch (_: Exception) {
        }

        val currentHost = _state.value.host
        val currentAddresses = _state.value.addresses
        stop()
        _state.value = ConnectQrState(
            source = offer,
            addresses = currentAddresses,
            host = currentHost,
        )
        timerJob = scope.launch {
            delay(90_000L)
            if (_state.value.source === offer) {
                stop()
                _state.value = ConnectQrState(
                    error = "确认已超时，请重新扫码。",
                    addresses = currentAddresses,
                    host = currentHost,
                )
            }
        }
    }

    private fun fail() {
        stop()
        _state.value = ConnectQrState(error = "无法显示配对码。请检查本地网络权限，或返回使用设备地址。")
    }

    fun stop() {
        timerJob?.cancel()
        timerJob = null
        acceptJob?.cancel()
        acceptJob = null
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        } finally {
            serverSocket = null
        }
        keyBytes = null
        _state.value = ConnectQrState()
    }

    private fun generateQrBitmap(content: String, sizePx: Int): Bitmap? {
        return try {
            val hints = mapOf(
                EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M,
                EncodeHintType.MARGIN to 0,
            )
            val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, hints)
            val width = matrix.width
            val height = matrix.height
            val pixels = IntArray(width * height)
            for (y in 0 until height) {
                val offset = y * width
                for (x in 0 until width) {
                    pixels[offset + x] = if (matrix[x, y]) Color.BLACK else Color.WHITE
                }
            }
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply {
                setPixels(pixels, 0, width, 0, 0, width, height)
            }
        } catch (_: Exception) {
            null
        }
    }
}
