package io.github.xiaodouzi.fr.native.rt

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 远程输入悬浮窗的 MethodChannel（`io.github.xiaodouzi.fr/rt_floating`）。
 *
 * 与截屏悬浮窗的 `.../floating` 通道分开：两套服务的「是否显示 / 权限 / 状态」
 * 语义不同，共用会互相污染。本通道只做转发——权限检查 / 系统设置跳转 / 启停
 * 服务 / 状态与文本镜像；真正的加密与 WS 同步在 Dart 的 RtSession。
 */
class RtFloatingChannel(
    messenger: BinaryMessenger,
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val NAME = "io.github.xiaodouzi.fr/rt_floating"
        private const val TAG = "RtFloatingChannel"

        private var dartChannel: MethodChannel? = null

        /** 原生 → Dart 事件（统一在主线程调用）。 */
        fun notifyDart(method: String, args: Any? = null) {
            val channel = dartChannel ?: return
            try {
                channel.invokeMethod(method, args)
            } catch (e: Throwable) {
                Log.w(TAG, "notifyDart($method) 失败: ${e.message}")
            }
        }
    }

    private val methodChannel = MethodChannel(messenger, NAME)

    init {
        dartChannel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "checkPermission" -> result.success(Settings.canDrawOverlays(context))

                "requestPermission" -> {
                    result.success(openOverlaySettings())
                }

                "showOverlay" -> {
                    if (!Settings.canDrawOverlays(context)) {
                        result.success(false)
                        return
                    }
                    val state = RtOverlayState(
                        connected = call.argument<Boolean>("connected") == true,
                        e2eOk = call.argument<Boolean>("e2eOk") == true,
                        connecting = call.argument<Boolean>("connecting") == true,
                        targetLabel = call.argument<String>("targetLabel") ?: "电脑",
                        reconnecting = call.argument<Boolean>("reconnecting") == true,
                        awaitingAck = call.argument<Boolean>("awaitingAck") == true,
                    )
                    val text = call.argument<String>("text") ?: ""
                    val ok = RtFloatingService.show(context, state, text)
                    result.success(ok)
                }

                "hideOverlay" -> {
                    RtFloatingService.hideWindow()
                    result.success(true)
                }

                "stopService" -> {
                    RtFloatingService.stop(context)
                    result.success(true)
                }

                "isOverlayVisible" -> {
                    result.success(RtFloatingService.getInstance()?.isOverlayVisible() ?: false)
                }

                "isServiceRunning" -> {
                    result.success(RtFloatingService.getInstance() != null)
                }

                "updateState" -> {
                    val state = RtOverlayState(
                        connected = call.argument<Boolean>("connected") == true,
                        e2eOk = call.argument<Boolean>("e2eOk") == true,
                        connecting = call.argument<Boolean>("connecting") == true,
                        targetLabel = call.argument<String>("targetLabel") ?: "电脑",
                        reconnecting = call.argument<Boolean>("reconnecting") == true,
                        awaitingAck = call.argument<Boolean>("awaitingAck") == true,
                    )
                    RtFloatingService.getInstance()?.updateState(state)
                    result.success(true)
                }

                "updateText" -> {
                    val text = call.argument<String>("text") ?: ""
                    RtFloatingService.getInstance()?.updateText(text)
                    result.success(true)
                }

                "flashSynced" -> {
                    RtFloatingService.getInstance()?.flashSynced()
                    result.success(true)
                }

                "showNotice" -> {
                    val text = call.argument<String>("text") ?: ""
                    val error = call.argument<Boolean>("error") == true
                    RtFloatingService.getInstance()?.showNotice(text, error)
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            Log.w(TAG, "处理 ${call.method} 失败: ${e.message}")
            result.error("rt_floating_error", e.message ?: e.toString(), null)
        }
    }

    private fun openOverlaySettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}"),
            ).apply {
                if (context !is android.app.Activity) {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            context.startActivity(intent)
            true
        } catch (e: Throwable) {
            Log.w(TAG, "打开悬浮窗授权页失败: ${e.message}")
            false
        }
    }
}
