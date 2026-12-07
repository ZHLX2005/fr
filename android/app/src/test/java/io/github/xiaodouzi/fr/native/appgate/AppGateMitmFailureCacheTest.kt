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
}
