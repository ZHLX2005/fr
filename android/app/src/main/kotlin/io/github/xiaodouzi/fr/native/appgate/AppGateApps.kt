package io.github.xiaodouzi.fr.native.appgate

import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.drawable.Drawable

/**
 * 已安装应用列表提供者。
 *
 * 为 UI 提供「应用名 / 包名 / uid / 是否系统应用 / 图标」列表。
 * VPN 层按 uid 归属应用，因此 uid 是规则键；这里负责 uid <-> 包名的双向查询。
 */
class AppGateApps(private val context: Context) {
    private val pm: PackageManager = context.packageManager

    /** uid -> 应用信息 缓存，避免抓包热路径反复遍历 PackageManager。 */
    private val byUid: Map<Int, AppInfo> by lazy {
        listInstalled(includeSystem = true).associateBy { it.uid }
    }

    data class AppInfo(
        val uid: Int,
        val packageName: String,
        val appName: String,
        val system: Boolean,
    )

    /** 所有已安装应用（含系统应用），按名称排序。 */
    @SuppressLint("QueryPermissionsNeeded")
    fun listInstalled(includeSystem: Boolean = false): List<AppInfo> {
        val packages = pm.getInstalledPackages(0)
        return packages.mapNotNull { info ->
            val appInfo: ApplicationInfo = info.applicationInfo ?: return@mapNotNull null
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0 ||
                (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
            if (!includeSystem && isSystem) return@mapNotNull null
            AppInfo(
                uid = appInfo.uid,
                packageName = info.packageName,
                appName = appInfo.loadLabel(pm).toString(),
                system = isSystem,
            )
        }.sortedBy { it.appName.lowercase() }
    }

    fun uidToPackage(uid: Int): String? = byUid[uid]?.packageName

    fun uidToAppName(uid: Int): String? = byUid[uid]?.appName

    fun packageNameToUid(packageName: String): Int? = try {
        pm.getApplicationUid(packageName)
    } catch (e: Exception) {
        null
    }

    /** 应用图标（按需加载，供 UI 可选展示）。 */
    fun icon(packageName: String): Drawable? = try {
        pm.getApplicationIcon(packageName)
    } catch (e: Exception) {
        null
    }

    private fun PackageManager.getApplicationUid(packageName: String): Int = try {
        getApplicationInfo(packageName, 0).uid
    } catch (e: PackageManager.NameNotFoundException) {
        throw e
    }
}
