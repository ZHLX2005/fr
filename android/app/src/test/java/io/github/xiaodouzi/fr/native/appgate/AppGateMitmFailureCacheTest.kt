package io.github.xiaodouzi.fr.native.appgate

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppGateMitmFailureCacheTest {
    @Test
    fun `marked key is failed and unknown key is not`() {
        val cache = AppGateMitmFailureCache()
        assertFalse(cache.isFailed(AppGateMitmFailureCache.keyOf("api.example.com", "com.app")))
        cache.markFailed(AppGateMitmFailureCache.keyOf("api.example.com", "com.app"))
        assertTrue(cache.isFailed(AppGateMitmFailureCache.keyOf("api.example.com", "com.app")))
        assertFalse(cache.isFailed(AppGateMitmFailureCache.keyOf("api.example.com", "com.other")))
    }

    @Test
    fun `failure key is host case and trailing dot insensitive`() {
        val cache = AppGateMitmFailureCache()
        cache.markFailed(AppGateMitmFailureCache.keyOf("API.Example.com.", "com.app"))
        assertTrue(cache.isFailed(AppGateMitmFailureCache.keyOf("api.example.com", "com.app")))
    }

    @Test
    fun `null package degrades to global key`() {
        assertEquals("*|a.b.c", AppGateMitmFailureCache.keyOf("A.B.C", null))
    }

    @Test
    fun `capacity bound evicts oldest`() {
        val cache = AppGateMitmFailureCache(capacity = 2)
        cache.markFailed("k1")
        cache.markFailed("k2")
        cache.markFailed("k3")
        assertEquals(2, cache.size)
        assertFalse(cache.isFailed("k1"))
        assertTrue(cache.isFailed("k2"))
        assertTrue(cache.isFailed("k3"))
    }

    @Test
    fun `re-marking refreshes recency`() {
        val cache = AppGateMitmFailureCache(capacity = 2)
        cache.markFailed("k1")
        cache.markFailed("k2")
        cache.markFailed("k1") // 刷新 k1 位置 → k2 变成最旧
        cache.markFailed("k3")
        assertEquals(2, cache.size)
        assertTrue(cache.isFailed("k1"))
        assertFalse(cache.isFailed("k2"))
        assertTrue(cache.isFailed("k3"))
    }

    @Test
    fun `clear resets everything`() {
        val cache = AppGateMitmFailureCache()
        cache.markFailed("k1")
        cache.clear()
        assertEquals(0, cache.size)
        assertFalse(cache.isFailed("k1"))
    }

    // ---- isRejection：握手失败是否等于「对端拒绝我们的证书」 ----

    @Test
    fun `ssl exception is always a rejection`() {
        assertTrue(
            AppGateMitmFailureCache.isRejection(
                javax.net.ssl.SSLHandshakeException("Received fatal alert: bad_certificate"),
                serverHandshakeSent = false,
            ),
        )
        assertTrue(
            AppGateMitmFailureCache.isRejection(
                javax.net.ssl.SSLException("connection closed during handshake"),
                serverHandshakeSent = true,
            ),
        )
        // 刻意的宽语义：协议版本 / cipher 不匹配的 alert 也以 SSLException 形态到达
        // （此时可能尚未发出我方任何字节）。这类主机同样无法被终结，按拒绝回退
        // 透传方向安全（应用不断网），故不区分 serverHandshakeSent——此测试锁住
        // 该边界，改动前请三思回退语义。
        assertTrue(
            AppGateMitmFailureCache.isRejection(
                javax.net.ssl.SSLException("Received fatal alert: protocol_version"),
                serverHandshakeSent = false,
            ),
        )
    }

    @Test
    fun `io exception counts only after server bytes were sent`() {
        // 客户端看到了证书才断 TCP：精简实现不回 alert 的拒绝形态
        assertTrue(
            AppGateMitmFailureCache.isRejection(
                java.io.IOException("Connection reset by peer"),
                serverHandshakeSent = true,
            ),
        )
        // 一条字节都没发出去就断开：客户端正常取消，不能误标
        assertFalse(
            AppGateMitmFailureCache.isRejection(
                java.io.IOException("Connection reset by peer"),
                serverHandshakeSent = false,
            ),
        )
        // 客户端连上后停滞超时：可能是慢/挂起，不标（保守不误伤可解密主机）
        assertFalse(
            AppGateMitmFailureCache.isRejection(
                java.net.SocketTimeoutException("handshake timed out"),
                serverHandshakeSent = true,
            ),
        )
    }

    @Test
    fun `other exceptions are never rejections`() {
        assertFalse(
            AppGateMitmFailureCache.isRejection(IllegalStateException("无法保护上游连接"), true),
        )
    }
}
