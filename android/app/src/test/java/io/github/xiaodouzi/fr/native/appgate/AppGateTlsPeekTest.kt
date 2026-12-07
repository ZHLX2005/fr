package io.github.xiaodouzi.fr.native.appgate

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.PushbackInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppGateTlsPeekTest {
    private fun clientHello(host: String): ByteArray {
        val hostBytes = host.toByteArray(Charsets.US_ASCII)
        val serverNameList = byteArrayOf(
            ((hostBytes.size + 3) shr 8).toByte(), ((hostBytes.size + 3) and 0xFF).toByte(),
            0x00,
            (hostBytes.size shr 8).toByte(), (hostBytes.size and 0xFF).toByte(),
            *hostBytes,
        )
        val extensions = byteArrayOf(0x00, 0x00).let { type ->
            val extLength = serverNameList.size
            type + byteArrayOf(
                (extLength shr 8).toByte(), (extLength and 0xFF).toByte(),
                *serverNameList,
            )
        }
        val random = ByteArray(32)
        val ciphers = byteArrayOf(0x00, 0x02, 0x13, 0x01)
        val extensionsLength = byteArrayOf(
            (extensions.size shr 8).toByte(), (extensions.size and 0xFF).toByte(),
        )
        val body = byteArrayOf(0x03, 0x03) + random + byteArrayOf(0x00) + ciphers +
            byteArrayOf(0x01, 0x00) + extensionsLength + extensions
        val handshake = byteArrayOf(0x01) + byteArrayOf(
            (body.size shr 16).toByte(), (body.size shr 8).toByte(), (body.size and 0xFF).toByte(),
        ) + body
        return record(handshake)
    }

    private fun record(payload: ByteArray): ByteArray =
        byteArrayOf(0x16, 0x03, 0x01) + byteArrayOf(
            (payload.size shr 8).toByte(), (payload.size and 0xFF).toByte(),
        ) + payload

    /** 窥探后必须把全部字节回推到同一个流，否则后续 TLS 握手会丢 ClientHello。 */
    private fun assertPushBackIntact(stream: PushbackInputStream, expected: ByteArray) {
        val remaining = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (true) {
            val n = stream.read(buffer)
            if (n < 0) break
            remaining.write(buffer, 0, n)
        }
        assertArrayEquals(expected, remaining.toByteArray())
    }

    @Test
    fun `parses hostname from single record`() {
        val tls = clientHello("Example.COM")
        val stream = PushbackInputStream(ByteArrayInputStream(tls), AppGateTlsPeek.MAX_PEEK_BYTES)
        val peek = AppGateTlsPeek.read(stream)
        assertTrue(peek.isTls)
        assertEquals("example.com", peek.host)
        assertArrayEquals(tls, peek.consumed)
        assertPushBackIntact(stream, tls)
    }

    @Test
    fun `reassembles hostname across fragmented records`() {
        val handshake = clientHello("example.org").let { it.copyOfRange(5, it.size) }
        val split = 8
        val fragmented = record(handshake.copyOfRange(0, split)) +
            record(handshake.copyOfRange(split, handshake.size))
        val stream = PushbackInputStream(
            ByteArrayInputStream(fragmented),
            AppGateTlsPeek.MAX_PEEK_BYTES,
        )
        val peek = AppGateTlsPeek.read(stream)
        assertTrue(peek.isTls)
        assertEquals("example.org", peek.host)
        assertArrayEquals(fragmented, peek.consumed)
        assertPushBackIntact(stream, fragmented)
    }

    @Test
    fun `non tls bytes are returned untouched`() {
        assertNull(AppGateTlsPeek.parseClientHello(ByteArray(20)))
        val plain = "GET / HTTP/1.1\r\n\r\n".toByteArray()
        val stream = PushbackInputStream(ByteArrayInputStream(plain), AppGateTlsPeek.MAX_PEEK_BYTES)
        val peek = AppGateTlsPeek.read(stream)
        assertFalse(peek.isTls)
        assertNull(peek.host)
        // 非 TLS 只需读到记录头即可判定，consumed 只是被回推的前缀。
        assertArrayEquals(plain.copyOfRange(0, peek.consumed.size), peek.consumed)
        assertPushBackIntact(stream, plain)
    }

    @Test
    fun `truncated client hello is rejected`() {
        val tls = clientHello("example.net")
        val truncated = tls.copyOfRange(0, 20)
        val stream = PushbackInputStream(
            ByteArrayInputStream(truncated),
            AppGateTlsPeek.MAX_PEEK_BYTES,
        )
        val peek = AppGateTlsPeek.read(stream)
        assertNull(peek.host)
        assertPushBackIntact(stream, truncated)
    }

    @Test
    fun `hostname validator rejects path and malformed wildcard`() {
        // 通配符不入证书，由配置层剥离 "*." 后再校验，因此这里必须为 false。
        assertFalse(AppGateTlsPeek.isValidHostname("*.example.com"))
        assertFalse(AppGateTlsPeek.isValidHostname("example.com/path"))
        assertFalse(AppGateTlsPeek.isValidHostname("-example.com"))
        assertFalse(AppGateTlsPeek.isValidHostname("example.com."))
        assertFalse(AppGateTlsPeek.isValidHostname(""))
        assertTrue(AppGateTlsPeek.isValidHostname("api.example.com"))
        assertTrue(AppGateTlsPeek.isValidHostname("192.168.1.10"))
        assertTrue(AppGateTlsPeek.isValidHostname("::1"))
    }
}
