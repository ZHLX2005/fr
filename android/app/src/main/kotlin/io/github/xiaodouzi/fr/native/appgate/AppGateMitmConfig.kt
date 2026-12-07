package io.github.xiaodouzi.fr.native.appgate

import android.content.Context

/**
 * HTTPS 解密配置：默认关闭；只有命中「域名白名单」或「目标应用」的连接才会被解密，
 * 其余连接始终原始透传。
 *
 * 反馈第 2 轮新增「目标应用」：很多 App 的域名无法预知（动态下发、SDK 域名池、
 * 私有协议），只能按应用选择——命中即解密该应用的**全部** TLS 连接，无需填写域名。
 * 两种条件是「或」关系，可只用其一，也可同时使用。
 */
class AppGateMitmConfig(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("appgate_mitm", Context.MODE_PRIVATE)

    var enabled: Boolean
        get() = prefs.getBoolean(KEY_ENABLED, false)
        set(value) = prefs.edit().putBoolean(KEY_ENABLED, value).apply()

    var hosts: Set<String>
        get() = prefs.getStringSet(KEY_HOSTS, DEFAULT_HOSTS).orEmpty().toSet()
        set(value) = prefs.edit().putStringSet(KEY_HOSTS, normalizeHosts(value)).apply()

    /** 解密目标应用（包名集合）。空集合表示不按应用解密。 */
    var packages: Set<String>
        get() = prefs.getStringSet(KEY_PACKAGES, emptySet()).orEmpty().toSet()
        set(value) = prefs.edit().putStringSet(KEY_PACKAGES, normalizePackages(value)).apply()

    /** 组合判定：域名白名单命中，或连接归属应用在目标应用集合内。 */
    fun shouldIntercept(host: String?, packageName: String?): Boolean =
        decide(enabled, hosts, packages, host, packageName)

    /** 仅按应用判定（用于「无 SNI 的直连 IP」这类没有主机名可匹配的场景）。 */
    fun shouldInterceptApp(packageName: String?): Boolean =
        enabled && matchesPackage(packages, packageName)

    companion object {
        private const val KEY_ENABLED = "enabled"
        private const val KEY_HOSTS = "hosts"
        private const val KEY_PACKAGES = "packages"
        private const val MAX_PACKAGES = 128
        val DEFAULT_HOSTS = setOf("example.com", "httpbin.org", "postman-echo.com")

        /** 纯函数判定，便于单测：任一条件命中即解密。 */
        fun decide(
            enabled: Boolean,
            hosts: Set<String>,
            packages: Set<String>,
            host: String?,
            packageName: String?,
        ): Boolean {
            if (!enabled) return false
            if (host != null && matchesHost(hosts, host)) return true
            return matchesPackage(packages, packageName)
        }

        fun matchesHost(hosts: Set<String>, host: String): Boolean {
            val normalized = host.lowercase().removeSuffix(".")
            return hosts.any { pattern ->
                when {
                    pattern.startsWith("*.") -> normalized.endsWith(pattern.substring(1)) &&
                        normalized.length > pattern.length - 1
                    else -> normalized == pattern
                }
            }
        }

        fun matchesPackage(packages: Set<String>, packageName: String?): Boolean =
            packageName != null && packages.contains(packageName)

        fun normalizeHosts(values: Set<String>): Set<String> = values.asSequence()
            .map { it.trim().lowercase().removeSuffix(".") }
            .filter { it.isNotEmpty() && !it.contains('/') && !it.contains(':') }
            .filter { AppGateTlsPeek.isValidHostname(it.removePrefix("*.")) }
            .take(64)
            .toSet()

        /** 包名规范化：Android 包名至少含一个点，只保留合法字符，避免把脏输入写进配置。 */
        fun normalizePackages(values: Set<String>): Set<String> = values.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() && it.matches(PACKAGE_PATTERN) }
            .take(MAX_PACKAGES)
            .toSet()

        private val PACKAGE_PATTERN = Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+")
    }
}
