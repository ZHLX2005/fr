package io.github.xiaodouzi.fr.native.appgate

import android.content.Context

/** HTTPS 解密配置：默认关闭，仅匹配明确域名，其余连接始终原始透传。 */
class AppGateMitmConfig(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("appgate_mitm", Context.MODE_PRIVATE)

    var enabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

    var hosts: Set<String>
        get() = prefs.getStringSet(KEY_HOSTS, DEFAULT_HOSTS).orEmpty().toSet()
        set(value) = prefs.edit().putStringSet(KEY_HOSTS, normalize(value)).apply()

    fun shouldIntercept(host: String): Boolean {
        if (!enabled) return false
        val normalized = host.lowercase().removeSuffix(".")
        return hosts.any { pattern ->
            when {
                pattern.startsWith("*.") -> normalized.endsWith(pattern.substring(1)) &&
                    normalized.length > pattern.length - 1
                else -> normalized == pattern
            }
        }
    }

    companion object {
        private const val KEY_ENABLED = "enabled"
        private const val KEY_HOSTS = "hosts"
        val DEFAULT_HOSTS = setOf("example.com", "httpbin.org", "postman-echo.com")

        fun normalize(values: Set<String>): Set<String> = values.asSequence()
            .map { it.trim().lowercase().removeSuffix(".") }
            .filter { it.isNotEmpty() && !it.contains('/') && !it.contains(':') }
            .filter { AppGateTlsPeek.isValidHostname(it.removePrefix("*.")) }
            .map { if (it.startsWith("*.")) it else it }
            .take(64)
            .toSet()
    }
}
