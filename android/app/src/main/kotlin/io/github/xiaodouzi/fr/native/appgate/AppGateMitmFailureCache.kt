package io.github.xiaodouzi.fr.native.appgate

/**
 * 握手失败主机缓存（反馈第 2 轮）。
 *
 * 按应用解密时无法预知哪些连接做了证书固定（SSL Pinning）或不信任用户 CA：
 * 客户端拒绝自签叶子证书的那一条连接必然失败，但**不能让该应用持续断网**。
 * 因此记录「应用 + 主机」失败键，同一键的后续连接直接原始透传——首次失败，
 * 之后自动恢复；用户重新安装 CA 后可调用 [clear] 复位。
 *
 * 键按应用隔离：同一主机在浏览器里可解密、在固定证书的 App 里不可解密，
 * 互不影响。容量有界，按最近写入淘汰最旧条目。
 */
class AppGateMitmFailureCache(private val capacity: Int = 64) {
    private val lock = Any()
    private val failed = LinkedHashMap<String, Long>()

    fun isFailed(key: String): Boolean = synchronized(lock) { failed.containsKey(key) }

    fun markFailed(key: String) {
        synchronized(lock) {
            // 先删后写：LinkedHashMap 的插入序即淘汰序，重复标记应刷新位置。
            failed.remove(key)
            failed[key] = System.currentTimeMillis()
            while (failed.size > capacity) {
                val oldest = failed.keys.first()
                failed.remove(oldest)
            }
        }
    }

    fun clear() {
        synchronized(lock) { failed.clear() }
    }

    val size: Int get() = synchronized(lock) { failed.size }

    companion object {
        /**
         * 进程级共享实例：失败键要跨 VPN 重启存活（同一 App 的固定证书不会变），
         * 且「安装 CA / 修改配置」后 Channel 需要复位，代理与桥接层共用它。
         */
        val shared = AppGateMitmFailureCache()

        /** 失败键：应用未知（uid 解析失败）时用 `*` 占位，退化为按主机全局回退。 */
        fun keyOf(host: String, packageName: String?): String =
            "${packageName ?: "*"}|${host.lowercase().removeSuffix(".")}"
    }
}
