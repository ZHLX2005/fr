package io.github.xiaodouzi.fr.native.appgate

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.VpnService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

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
                    ),
                )
            }
            "setMitmEnabled" -> {
                AppGateMitmConfig(activity).enabled = call.argument<Boolean>("value") ?: false
                result.success(true)
            }
            "setMitmHosts" -> {
                val raw = call.argument<List<*>>("hosts") ?: emptyList<Any>()
                val hosts = raw.mapNotNull { item -> item?.toString() }
                AppGateMitmConfig(activity).hosts = hosts.toSet()
                result.success(AppGateMitmConfig(activity).hosts.toList().sorted())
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

    /** 导出 Root CA PEM，并通过系统安装/分享入口交给用户。 */
    private fun exportCa(): Map<String, Any> {
        val ca = AppGateCertificateAuthority.get(activity)
        ca.ensureCreated()
        val file = java.io.File(activity.filesDir, "appgate_root_ca.pem")
        file.writeText(ca.rootPem())
        val uri = androidx.core.content.FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.fileprovider",
            file,
        )
        val flags = android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION
        // 部分 ROM 没有直接处理 x509 的入口，按 VIEW → SEND 降级；都失败时仅返回路径。
        val launched = runCatching {
            activity.startActivity(
                android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/x-x509-ca-cert")
                    addFlags(flags)
                },
            )
        }.isSuccess || runCatching {
            activity.startActivity(
                android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                    type = "application/x-x509-ca-cert"
                    putExtra(android.content.Intent.EXTRA_STREAM, uri)
                    addFlags(flags)
                },
            )
        }.isSuccess
        return mapOf(
            "path" to file.absolutePath,
            "fingerprint" to ca.fingerprintSha256(),
            "launched" to launched,
        )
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
