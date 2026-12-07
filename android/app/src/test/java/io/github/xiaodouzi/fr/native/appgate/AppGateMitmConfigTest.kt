package io.github.xiaodouzi.fr.native.appgate

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppGateMitmConfigTest {
    @Test
    fun `disabled config never intercepts`() {
        assertFalse(
            AppGateMitmConfig.decide(
                enabled = false,
                hosts = setOf("example.com"),
                packages = setOf("com.example.app"),
                host = "example.com",
                packageName = "com.example.app",
            ),
        )
    }

    @Test
    fun `domain whitelist matches exact and wildcard`() {
        val hosts = setOf("example.com", "*.api.com")
        assertTrue(AppGateMitmConfig.matchesHost(hosts, "example.com"))
        assertTrue(AppGateMitmConfig.matchesHost(hosts, "v1.api.com"))
        assertTrue(AppGateMitmConfig.matchesHost(hosts, "EXAMPLE.com."))
        assertFalse(AppGateMitmConfig.matchesHost(hosts, "api.com"))
        assertFalse(AppGateMitmConfig.matchesHost(hosts, "notexample.com"))
        assertFalse(AppGateMitmConfig.matchesHost(hosts, "api.com.evil.io"))
    }

    @Test
    fun `package match does not need host`() {
        // 按应用解密：无 SNI（host=null）也应命中
        assertTrue(
            AppGateMitmConfig.decide(
                enabled = true,
                hosts = emptySet(),
                packages = setOf("com.target.app"),
                host = null,
                packageName = "com.target.app",
            ),
        )
    }

    @Test
    fun `host hit takes priority over unknown package`() {
        assertTrue(
            AppGateMitmConfig.decide(
                enabled = true,
                hosts = setOf("example.com"),
                packages = emptySet(),
                host = "example.com",
                packageName = null,
            ),
        )
    }

    @Test
    fun `package miss with unknown host relays`() {
        assertFalse(
            AppGateMitmConfig.decide(
                enabled = true,
                hosts = emptySet(),
                packages = setOf("com.target.app"),
                host = "somewhere.io",
                packageName = "com.other.app",
            ),
        )
    }

    @Test
    fun `unknown uid falls back to global pass-through`() {
        assertFalse(
            AppGateMitmConfig.decide(
                enabled = true,
                hosts = emptySet(),
                packages = setOf("com.target.app"),
                host = "example.com",
                packageName = null,
            ),
        )
    }

    @Test
    fun `normalizePackages keeps only valid package names`() {
        val normalized = AppGateMitmConfig.normalizePackages(
            setOf("com.target.app", " Target.APP ", "", "nodot", "1abc.def", "com.app/sub"),
        )
        assertEquals(setOf("com.target.app", "Target.APP"), normalized)
    }

    @Test
    fun `normalizePackages trims and preserves case`() {
        assertEquals(
            setOf("COM.a", "com.b"),
            AppGateMitmConfig.normalizePackages(setOf(" COM.a ", "com.b")),
        )
    }

    @Test
    fun `normalizePackages caps at 128 entries`() {
        val oversized = (1..130).map { "com.test.app$it" }.toSet()
        val normalized = AppGateMitmConfig.normalizePackages(oversized)
        assertEquals(128, normalized.size)
        assertTrue(normalized.all { it in oversized })
    }
}
