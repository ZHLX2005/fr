package io.github.xiaodouzi.fr.native.appgate

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.security.KeyChain
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * APPGate 与 Flutter 的桥接层。
 *
 * - MethodChannel `io.github.xiaodouzi.fr/appgate`：命令式调用
 *   （准备/启动/停止 VPN、查询应用、读写规则、抓包控制）。
 * - EventChannel `io.github.xiaodouzi.fr/appgate/captures`：抓包流 + 状态流。
 *
 * 参考现有 SystemChannel / FloatingChannel 的写法：在 MainActivity 构造并
 * setMethodCallHandler，与 Activity 生命周期对齐。
 */
class AppGateChannel(
    private val messenger: BinaryMessenger,
    private val activity: Activity,
) {
    companion object {
        const val NAME = "io.github.xiaodouzi.fr/appgate"
        const val EVENT_CAPTURES = "io.github.xiaodouzi.fr/appgate/captures"
        const val EVENT_STATE = "io.github.xiaodouzi.fr/appgate/state"
        const val REQ_PREPARE_VPN = 7331
        private const val CA_PEM_FILE = "appgate_root_ca.pem"
    }

    private val methodChannel = MethodChannel(messenger, NAME)
    private val store = AppGateStore(activity)
    private val apps = AppGateApps(activity)

    private val captureSink = object : EventChannel.StreamHandler {
        private var sink: EventChannel.EventSink? = null
        private val listener: (CaptureEvent) -> Unit = { ev ->
            activity.runOnUiThread { sink?.success(ev.toMap()) }
        }

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            // 幂等注册：broadcast 流的 onCancel 只在最后一个订阅者取消时触发
            // （Flutter 侧有常驻订阅者时页面反复进出不会 onCancel），
            // 直接 add 会累积重复 listener，同一条事件被发 N 次。
            AppGateBus.offCapture(listener)
            sink = events
            AppGateBus.onCapture(listener)
            // 补发最近抓包
            AppGateBus.recent(100).forEach { events.success(it.toMap()) }
        }

        override fun onCancel(arguments: Any?) {
            AppGateBus.offCapture(listener)
            sink = null
        }
    }

    private val stateSink = object : EventChannel.StreamHandler {
        private var sink: EventChannel.EventSink? = null
        private val listener: (VpnState, String) -> Unit = { state, err ->
            activity.runOnUiThread {
                sink?.success(mapOf("state" to state.name, "error" to err))
            }
        }

        override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
            // 幂等注册，理由同 captureSink（防常驻订阅者导致 listener 累积）
            AppGateBus.offState(listener)
            sink = events
            AppGateBus.onState(listener)
            events.success(mapOf("state" to AppGateBus.state.name, "error" to AppGateBus.lastError))
        }

        override fun onCancel(arguments: Any?) {
            AppGateBus.offState(listener)
            sink = null
        }
    }

    fun setMethodCallHandler() {
        methodChannel.setMethodCallHandler { call, result -> handle(call, result) }
        EventChannel(messenger, EVENT_CAPTURES).setStreamHandler(captureSink)
        EventChannel(messenger, EVENT_STATE).setStreamHandler(stateSink)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "prepare" -> {
                val intent = VpnService.prepare(activity)
                if (intent == null) {
                    result.success(true)
                } else {
                    activity.startActivityForResult(intent, REQ_PREPARE_VPN)
                    result.success(false) // 等 onActivityResult 后再启动
                }
            }
            "start" -> {
                if (VpnService.prepare(activity) == null) {
                    AppGateVpnService.start(activity)
                    result.success(true)
                } else {
                    result.success(false)
                }
            }
            "stop" -> {
                AppGateVpnService.stop(activity)
                result.success(true)
            }
            "getState" -> result.success(AppGateBus.stats())
            "listApps" -> {
                val includeSystem = call.argument<Boolean>("includeSystem") ?: false
                result.success(apps.listInstalled(includeSystem).map {
                    mapOf(
                        "uid" to it.uid,
                        "packageName" to it.packageName,
                        "appName" to it.appName,
                        "system" to it.system,
                    )
                })
            }
            "getRule" -> {
                val uid = call.argument<Int>("uid") ?: -1
                val net = call.argument<String>("network") ?: "WIFI"
                val type = parseNetwork(net)
                result.success(store.getRule(uid, type))
            }
            "setRule" -> {
                val uid = call.argument<Int>("uid") ?: -1
                val net = call.argument<String>("network") ?: "WIFI"
                val allow = call.argument<Boolean>("allow") ?: true
                store.setRule(uid, parseNetwork(net), allow)
                result.success(true)
            }
            "clearRules" -> {
                val uid = call.argument<Int>("uid") ?: -1
                store.clearRules(uid)
                result.success(true)
            }
            "getBlockByDefault" -> result.success(store.blockByDefault)
            "setBlockByDefault" -> {
                store.blockByDefault = call.argument<Boolean>("value") ?: false
                result.success(true)
            }
            "registerUid" -> {
                // 预置 5 元组 -> uid（demo 中 Flutter 可以针对规则应用登记）
                val key = call.argument<String>("key") ?: ""
                val uid = call.argument<Int>("uid") ?: -1
                AppGateBus.putUid(key, uid)
                result.success(true)
            }
            "clearCaptures" -> {
                AppGateBus.clear()
                result.success(true)
            }
            "setRecordRaw" -> {
                AppGateBus.recordRaw = call.argument<Boolean>("value") ?: true
                result.success(true)
            }
            "getMitmStatus" -> {
                val config = AppGateMitmConfig(activity)
                result.success(
                    mapOf(
                        "enabled" to config.enabled,
                        "hosts" to config.hosts.toList().sorted(),
                        "packages" to config.packages.toList().sorted(),
                    ),
                )
            }
            "setMitmEnabled" -> {
                val config = AppGateMitmConfig(activity)
                config.enabled = call.argument<Boolean>("value") ?: false
                // 配置变化后旧失败键不再可信（用户可能已装 CA），让失败主机重试。
                AppGateMitmFailureCache.shared.clear()
                result.success(true)
            }
            "setMitmHosts" -> {
                val raw = call.argument<List<*>>("hosts") ?: emptyList<Any>()
                val hosts = raw.mapNotNull { item -> item?.toString() }
                val config = AppGateMitmConfig(activity)
                config.hosts = hosts.toSet()
                AppGateMitmFailureCache.shared.clear()
                result.success(config.hosts.toList().sorted())
            }
            "setMitmPackages" -> {
                val raw = call.argument<List<*>>("packages") ?: emptyList<Any>()
                val packages = raw.mapNotNull { item -> item?.toString() }
                val config = AppGateMitmConfig(activity)
                config.packages = packages.toSet()
                AppGateMitmFailureCache.shared.clear()
                result.success(config.packages.toList().sorted())
            }
            "clearMitmFailures" -> {
                AppGateMitmFailureCache.shared.clear()
                result.success(true)
            }
            "getCaFingerprint" -> {
                val ca = AppGateCertificateAuthority.get(activity)
                ca.ensureCreated()
                result.success(
                    mapOf(
                        "pem" to ca.rootPem(),
                        "fingerprint" to ca.fingerprintSha256(),
                    ),
                )
            }
            "exportCa" -> {
                result.success(exportCa())
            }
            "installCa" -> {
                val ca = AppGateCertificateAuthority.get(activity)
                ca.ensureCreated()
                // KeyChain 安装意图：直接唤起系统「安装证书」页并预填证书内容，
                // 用户只需确认命名即可装进用户凭据库（比导出文件再手动导入少两步）。
                val intent = KeyChain.createInstallIntent().apply {
                    putExtra(KeyChain.EXTRA_NAME, "APPGate Local Root CA")
                    putExtra(KeyChain.EXTRA_CERTIFICATE, ca.rootDer())
                }
                val launched = runCatching {
                    activity.startActivity(intent)
                    true
                }.getOrElse { false }
                if (launched) {
                    // 典型时序「先选应用开解密 → 抓不到 → 装 CA → 再试」：装 CA 前
                    // 目标主机多半已被标失败键透传，装完必须复位，否则「装了还是抓不到」。
                    AppGateMitmFailureCache.shared.clear()
                }
                result.success(
                    mapOf(
                        "launched" to launched,
                        "fingerprint" to ca.fingerprintSha256(),
                    ),
                )
            }
            "shareCa" -> {
                val ca = AppGateCertificateAuthority.get(activity)
                ca.ensureCreated()
                val launched = runCatching {
                    val uri = androidx.core.content.FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.fileprovider",
                        caPemFile(ca),
                    )
                    activity.startActivity(
                        Intent.createChooser(
                            Intent(Intent.ACTION_SEND).apply {
                                type = "application/x-x509-ca-cert"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            },
                            "分享 APPGate Root CA",
                        ),
                    )
                    true
                }.getOrElse { false }
                result.success(mapOf("launched" to launched))
            }
            "recentCaptures" -> {
                val limit = call.argument<Int>("limit") ?: 100
                result.success(AppGateBus.recent(limit).map { it.toMap() })
            }
            "capturesForUid" -> {
                // 按应用入口查看该应用的抓包：uid 优先，兼容 packageName 匹配
                val uid = call.argument<Int>("uid") ?: -1
                val packageName = call.argument<String>("packageName") ?: ""
                val limit = call.argument<Int>("limit") ?: 200
                val matched = AppGateBus.recent(500).asSequence()
                    .filter { ev ->
                        (uid >= 0 && ev.uid == uid) ||
                            (packageName.isNotEmpty() && ev.packageName == packageName)
                    }
                    .toList()
                    .takeLast(limit.coerceIn(0, 500))
                result.success(matched.map { it.toMap() })
            }
            else -> result.notImplemented()
        }
    }

    /**
     * 导出 Root CA PEM 到**用户可见**的位置（下载/APPGate），并返回展示路径。
     *
     * 反馈第 2 轮重做：旧实现只写应用私有 filesDir（文件管理器看不到、用户拿不到），
     * 再尝试 ACTION_VIEW 启动外部查看器（绝大多数 ROM 没有注册 x509 处理入口，
     * 静默失败）——表现为「导出无作用、也没有导出路径」。现在：
     * - API 29+：走 MediaStore.Downloads 落到 `Download/APPGate/appgate_root_ca.pem`；
     * - API < 29：有存储权限时写公共 Downloads，无权限时退回应用外部专属目录；
     * - 展示路径直接回传 Flutter 呈现，配合 installCa / shareCa 完成安装链路。
     */
    private fun exportCa(): Map<String, Any> {
        val ca = AppGateCertificateAuthority.get(activity)
        ca.ensureCreated()
        val path = saveCaToDownloads(ca.rootPem())
        return mapOf(
            "path" to path,
            "fingerprint" to ca.fingerprintSha256(),
        )
    }

    private fun caPemFile(ca: AppGateCertificateAuthority): File =
        File(activity.filesDir, CA_PEM_FILE).apply { writeText(ca.rootPem()) }

    /** 把 PEM 写入用户可见的下载目录，返回展示路径（相对公共存储的描述）。 */
    private fun saveCaToDownloads(pem: String): String {
        val name = "appgate_root_ca.pem"
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = activity.contentResolver
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val relativePath = "${Environment.DIRECTORY_DOWNLOADS}/APPGate"
            // 同名旧导出先删：MediaStore 对重名文件自动改名（xxx (1).pem），
            // 固定名 + 先删保证「导出路径」在 UI 上可预期。
            runCatching {
                resolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns._ID),
                    "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND ${MediaStore.MediaColumns.RELATIVE_PATH}=?",
                    arrayOf(name, relativePath),
                    null,
                )?.use { cursor ->
                    val idColumn = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                    while (cursor.moveToNext()) {
                        val fileUri = android.content.ContentUris.withAppendedId(
                            collection,
                            cursor.getLong(idColumn),
                        )
                        resolver.delete(fileUri, null, null)
                    }
                }
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/x-x509-ca-cert")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            }
            val uri = resolver.insert(collection, values)
                ?: throw IllegalStateException("无法写入下载目录（Download/APPGate）")
            resolver.openOutputStream(uri)?.use { it.write(pem.toByteArray(Charsets.UTF_8)) }
                ?: throw IllegalStateException("无法打开导出文件写入流")
            "$relativePath/$name"
        } else {
            // API < 29 无 MediaStore.Downloads：公共 Downloads 需要运行时存储权限；
            // 未授权时退回应用外部专属目录（文件管理器仍可在 Android/data/ 下访问）。
            // 注意：目录只拼一层 APPGate，且必须与下方回显 base 一致。
            val granted = androidx.core.content.ContextCompat.checkSelfPermission(
                activity,
                android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
            val baseDir: File? = if (granted) {
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            } else {
                // getExternalFilesDir(Download) = Android/data/<pkg>/files/Download/
                activity.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            }
            val dir: File? = baseDir?.let { File(it, "APPGate").apply { mkdirs() } }
            val file = File(dir ?: File(activity.filesDir, "APPGate"), name)
            file.writeText(pem)
            val base = when {
                granted -> "Download/APPGate"
                dir != null -> "Android/data/${activity.packageName}/files/Download/APPGate"
                else -> "${activity.filesDir.absolutePath}/APPGate"
            }
            "$base/$name"
        }
    }

    /** Activity 收到 VPN 授权结果后调用。 */
    fun onPrepareResult(granted: Boolean) {
        if (granted) {
            AppGateVpnService.start(activity)
        } else {
            AppGateBus.setState(VpnState.ERROR, "VPN 权限被拒绝")
        }
    }

    private fun parseNetwork(s: String): AppGateStore.NetworkType =
        if (s.equals("MOBILE", ignoreCase = true)) {
            AppGateStore.NetworkType.MOBILE
        } else {
            AppGateStore.NetworkType.WIFI
        }
}
