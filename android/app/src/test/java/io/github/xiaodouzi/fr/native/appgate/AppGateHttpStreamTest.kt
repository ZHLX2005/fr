package io.github.xiaodouzi.fr.native.appgate

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AppGateHttpStreamTest {
    @Test
    fun `forwards request and captures headers`() {
        val raw = "POST /api HTTP/1.1\r\nHost: example.com\r\nContent-Length: 5\r\n\r\nhello".toByteArray()
        val out = ByteArrayOutputStream()
        val messages = mutableListOf<AppGateDecryptedMessage>()
        val keepAlive = AppGateHttpStream.exchange(
            ByteArrayInputStream(raw), out, "example.com", 443, true,
        ) { messages.add(it) }
        assertTrue(keepAlive)
        assertTrue(raw.contentEquals(out.toByteArray()))
        assertEquals(1, messages.size)
        assertEquals("POST", messages[0].method)
        assertEquals("/api", messages[0].path)
        assertEquals("hello", messages[0].body)
    }

    @Test
    fun `forwards chunked response without altering bytes`() {
        val raw = (
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n" +
                "5\r\nhello\r\n0\r\n\r\n"
            ).toByteArray()
        val out = ByteArrayOutputStream()
        val messages = mutableListOf<AppGateDecryptedMessage>()
        val keepAlive = AppGateHttpStream.exchange(
            ByteArrayInputStream(raw), out, "example.com", 443, false,
        ) { messages.add(it) }
        assertTrue(keepAlive)
        assertTrue(raw.contentEquals(out.toByteArray()))
        assertEquals(200, messages[0].statusCode)
        assertEquals("hello", messages[0].body)
    }

    @Test
    fun `ambiguous duplicate content length is rejected`() {
        val raw = (
            "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nabc"
            ).toByteArray()
        val out = ByteArrayOutputStream()
        assertThrows(IllegalArgumentException::class.java) {
            AppGateHttpStream.exchange(
                ByteArrayInputStream(raw), out, "example.com", 443, false,
            ) { }
        }
    }

    @Test
    fun `no body response with connection close ends stream`() {
        val raw = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".toByteArray()
        val out = ByteArrayOutputStream()
        val messages = mutableListOf<AppGateDecryptedMessage>()
        val keepAlive = AppGateHttpStream.exchange(
            ByteArrayInputStream(raw), out, "example.com", 443, false,
        ) { messages.add(it) }
        assertTrue(raw.contentEquals(out.toByteArray()))
        assertTrue(messages[0].body.isEmpty())
        assertTrue(!keepAlive)
    }
}
