// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

package com.sw1m813.sonara.tv

import com.sw1m813.sonara.tv.connect.QRSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.security.SecureRandom

class ConnectQRTest {
    @Test
    fun aesGcmRoundtripAndSecurityChecks() {
        val key = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val pin = "b".repeat(64)
        val link = "ypmconnect://v1?hosts=192.168.10.22&port=37421&fp=$pin&code=654321&id=phone-1&name=iPhone"
        val packet = QRSource.encodeForTest(link, key)

        val decoded = QRSource.decode(packet, "192.168.10.22", key)
        assertNotNull(decoded)
        assertEquals("iPhone", decoded!!.name)
        assertEquals("192.168.10.22", decoded.address.host)
        assertEquals("654321", decoded.invitation.code)

        // Mismatched sender IP must be rejected
        assertNull(QRSource.decode(packet, "192.168.10.99", key))

        // Tampered packet must fail GCM authentication
        val tampered = packet.copyOf()
        tampered[tampered.size - 1] = (tampered.last().toInt() xor 0xFF).toByte()
        assertNull(QRSource.decode(tampered, "192.168.10.22", key))

        // Wrong key must fail
        val wrongKey = ByteArray(32).also { SecureRandom().nextBytes(it) }
        assertNull(QRSource.decode(packet, "192.168.10.22", wrongKey))

        // LAN check
        assertTrue(QRSource.isLan("10.0.0.5"))
        assertTrue(QRSource.isLan("172.20.1.3"))
        assertTrue(QRSource.isLan("192.168.31.8"))
        assertFalse(QRSource.isLan("127.0.0.1"))
        assertFalse(QRSource.isLan("8.8.8.8"))
    }
}
