package io.github.xiaodouzi.fr.native.appgate

import android.content.Context
import android.content.SharedPreferences

/**
 * APPGate 规则存储。
 *
 * 用 SharedPreferences 持久化「每个应用的 WiFi / 移动数据联网开关」。
 * 规则以 uid 为键（VPN 层拿到的是 uid，包名用于 UI 展示）。
 * 默认放行：未显式设置的应用一律允许，符合 NetGuard 的黑名单默认模式，
 * 避免用户首次启用时所有应用断网。
 */
class AppGateStore(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    /** 三态：null=默认放行, true=允许, false=拦截。 */
    fun getRule(uid: Int, network: NetworkType): Boolean? {
        val key = ruleKey(uid, network)
        return if (prefs.contains(key)) prefs.getBoolean(key, true) else null
    }

    fun setRule(uid: Int, network: NetworkType, allow: Boolean) {
        prefs.edit().putBoolean(ruleKey(uid, network), allow).apply()
    }

    /** 清除某 uid 的两条规则，恢复默认放行。 */
    fun clearRules(uid: Int) {
        prefs.edit()
            .remove(ruleKey(uid, NetworkType.WIFI))
            .remove(ruleKey(uid, NetworkType.MOBILE))
            .apply()
    }

    fun allRules(): Map<String, *> = prefs.all

    /** 判断某 uid 在给定网络下是否允许联网（默认放行）。 */
    fun isAllowed(uid: Int, network: NetworkType): Boolean =
        getRule(uid, network) != false

    /** 是否处于「全局拦截」模式（默认黑名单=false）。 */
    var blockByDefault: Boolean
        get() = prefs.getBoolean(KEY_BLOCK_DEFAULT, false)
        set(value) = prefs.edit().putBoolean(KEY_BLOCK_DEFAULT, value).apply()

    fun isAllowedWithDefault(uid: Int, network: NetworkType): Boolean {
        val rule = getRule(uid, network)
        return rule ?: !blockByDefault
    }

    private fun ruleKey(uid: Int, network: NetworkType) =
        "${KEY_RULE_PREFIX}${uid}_${network.name}"

    enum class NetworkType { WIFI, MOBILE }

    companion object {
        private const val PREFS_NAME = "appgate_rules"
        private const val KEY_RULE_PREFIX = "rule_"
        private const val KEY_BLOCK_DEFAULT = "block_by_default"
    }
}
