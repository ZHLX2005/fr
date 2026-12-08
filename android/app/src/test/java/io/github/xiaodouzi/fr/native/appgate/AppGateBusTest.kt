package io.github.xiaodouzi.fr.native.appgate

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AppGateBusTest {

    private fun event(ts: Long, summary: String) = CaptureEvent(
        id = ts, tsMillis = ts, protocol = "HTTPS",
        srcIp = "local", dstIp = "example.com", srcPort = 0, dstPort = 443,
        uid = 1, packageName = "p", appName = "a",
        bytes = 10, flags = 0, summary = summary, rawHex = "", blocked = false,
        plaintext = "GET / HTTP/1.1\n\n$summary",
    )

    @Test
    fun `emit assigns unique ids to same-millisecond events`() {
        AppGateBus.clear()
        val received = mutableListOf<CaptureEvent>()
        val listener: (CaptureEvent) -> Unit = { received.add(it) }
        AppGateBus.onCapture(listener)
        try {
            // 调用方传的 id 相同（同毫秒），emit 必须重编为互异且单调的 id
            val ts = 1_765_149_600_000L
            AppGateBus.emit(event(ts, "first"))
            AppGateBus.emit(event(ts, "second"))
            assertEquals(2, received.size)
            assertTrue(received[0].id != received[1].id)
            assertTrue(received[1].id > received[0].id)
            // 其余字段原样保留
            assertEquals("first", received[0].summary)
            assertEquals("second", received[1].summary)
            assertEquals(ts, received[0].tsMillis)
        } finally {
            AppGateBus.offCapture(listener)
        }
    }

    @Test
    fun `ids stay exactly representable in double for flutter codec`() {
        AppGateBus.clear()
        val received = mutableListOf<CaptureEvent>()
        val listener: (CaptureEvent) -> Unit = { received.add(it) }
        AppGateBus.onCapture(listener)
        try {
            AppGateBus.emit(event(System.currentTimeMillis(), "x"))
            val id = received.single().id
            // Flutter StandardMessageCodec 把 Long 转 double 传输，>2^53 会失真
            assertTrue("id must fit in double exact range", id < (1L shl 53))
            assertEquals(id.toDouble().toLong(), id)
        } finally {
            AppGateBus.offCapture(listener)
        }
    }
}
