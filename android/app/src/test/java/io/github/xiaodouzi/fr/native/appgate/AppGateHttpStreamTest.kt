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

    // ---------------- toPlainText（反馈第 3 轮：明文查看入口） ----------------

    private fun message(
        request: Boolean = true,
        startLine: String = "POST /api HTTP/1.1",
        headers: Map<String, String> = linkedMapOf("host" to "example.com", "content-type" to "application/json"),
        body: String = "{\"ok\":true}",
        truncated: Boolean = false,
    ) = AppGateDecryptedMessage(
        host = "example.com", port = 443, request = request,
        startLine = startLine, method = if (request) "POST" else "", path = if (request) "/api" else "",
        statusCode = if (request) 0 else 200,
        headers = headers, body = body, bytes = body.length, truncated = truncated,
    )

    @Test
    fun `plaintext keeps start line headers and body in sections`() {
        val text = AppGateHttpStream.toPlainText(message())
        val lines = text.split("\n")
        assertEquals("POST /api HTTP/1.1", lines[0])
        assertEquals("host: example.com", lines[1])
        assertEquals("content-type: application/json", lines[2])
        // 空行分隔头部与正文，正文保持原样
        assertEquals("", lines[3])
        assertEquals("{\"ok\":true}", lines[4])
        assertTrue(!text.contains(AppGateHttpStream.TRUNCATED_BODY_MARKER))
    }

    @Test
    fun `truncated body appends visible marker`() {
        val text = AppGateHttpStream.toPlainText(message(truncated = true))
        assertTrue(text.endsWith(AppGateHttpStream.TRUNCATED_BODY_MARKER.trimStart()))
    }

    @Test
    fun `oversized plaintext export is capped with marker`() {
        val big = "x".repeat(AppGateHttpStream.MAX_PLAINTEXT_CHARS + 100)
        val text = AppGateHttpStream.toPlainText(message(body = big))
        assertTrue(text.length <= AppGateHttpStream.MAX_PLAINTEXT_CHARS + AppGateHttpStream.TRUNCATED_EXPORT_MARKER.length)
        assertTrue(text.endsWith(AppGateHttpStream.TRUNCATED_EXPORT_MARKER.trimStart()))
    }
}
