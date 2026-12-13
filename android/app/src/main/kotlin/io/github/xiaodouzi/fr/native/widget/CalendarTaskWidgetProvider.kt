package io.github.xiaodouzi.fr.native.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import io.github.xiaodouzi.fr.MainActivity
import io.github.xiaodouzi.fr.R
import org.json.JSONObject

/**
 * 单任务桌面小组件
 *
 * 绑定模型（home_widget 的数据是全局 SharedPreferences，只能按 key 区分实例）：
 * - Dart 端在「添加到桌面」时先写 calendar_task_widget_pending，再调
 *   requestPinWidget；pin 完成后枚举已安装的实例（getInstalledWidgets），
 *   给尚未绑定的实例写 calendar_task_widget_<appWidgetId>（JSON）
 * - onUpdate 按「实例 key → pending → 空态」逐级取数渲染；点整体打开日历页
 */
class CalendarTaskWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) updateAppWidget(context, appWidgetManager, id)
    }

    companion object {
        private fun perInstanceKey(appWidgetId: Int) = "calendar_task_widget_$appWidgetId"
        private const val KEY_PENDING = "calendar_task_widget_pending"

        internal fun updateAppWidget(
            context: Context,
            mgr: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = HomeWidgetPlugin.getData(context)
            val jsonStr = prefs.getString(perInstanceKey(appWidgetId), null)
                ?: prefs.getString(KEY_PENDING, null)

            var title = ""
            var time = ""
            var done = false
            if (!jsonStr.isNullOrBlank()) {
                try {
                    val obj = JSONObject(jsonStr)
                    title = obj.optString("title", "")
                    time = obj.optString("time", "")
                    done = obj.optBoolean("done", false)
                } catch (_: Throwable) {
                    // 坏数据按空态渲染。
                }
            }

            val colorPrimary = androidx.core.content.ContextCompat.getColor(context, R.color.w_text_primary)
            val colorTertiary = androidx.core.content.ContextCompat.getColor(context, R.color.w_text_tertiary)
            val colorAccent = androidx.core.content.ContextCompat.getColor(context, R.color.w_accent)

            val views = RemoteViews(context.packageName, R.layout.task_widget).apply {
                setViewVisibility(
                    R.id.task_widget_body,
                    if (title.isEmpty()) View.GONE else View.VISIBLE
                )
                setViewVisibility(
                    R.id.task_widget_empty,
                    if (title.isEmpty()) View.VISIBLE else View.GONE
                )
                if (title.isNotEmpty()) {
                    setTextViewText(R.id.task_widget_title, title)
                    setTextViewText(R.id.task_widget_time, time)
                    setTextViewText(
                        R.id.task_widget_state,
                        if (done) "已完成" else "未完成"
                    )
                    setTextColor(
                        R.id.task_widget_state,
                        if (done) colorTertiary else colorAccent
                    )
                }

                val openIntent = Intent(context, MainActivity::class.java).apply {
                    action = Intent.ACTION_VIEW
                    data = android.net.Uri.parse("fr://calendar")
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val openPi = PendingIntent.getActivity(
                    context,
                    appWidgetId,
                    openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                setOnClickPendingIntent(R.id.task_widget_container, openPi)
            }

            // 自定义背景（第 7 轮反馈）：与「今日日程」共用同一份设置。
            WidgetBackground.apply(
                context,
                views,
                appWidgetId,
                R.id.task_widget_bg,
                R.id.task_widget_scrim,
            )

            mgr.updateAppWidget(appWidgetId, views)
        }
    }
}
