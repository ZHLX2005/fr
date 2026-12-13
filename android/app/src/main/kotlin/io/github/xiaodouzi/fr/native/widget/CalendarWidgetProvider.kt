package io.github.xiaodouzi.fr.native.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import io.github.xiaodouzi.fr.MainActivity
import io.github.xiaodouzi.fr.R
import org.json.JSONObject

/**
 * 日历桌面小组件（今日日程）
 *
 * - 数据由 Dart 端（CalendarWidgetService）在日历页每次刷新后写入
 *   SharedPreferences（key: calendar_widget_json），Kotlin 仅做渲染
 * - 系统每 30 分钟周期性 onUpdate：跨零点重渲染日期行，不需要额外闹钟
 * - 点击整体打开日历页（fr://calendar）
 */
class CalendarWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) updateAppWidget(context, appWidgetManager, id)
    }

    companion object {
        private const val KEY_JSON = "calendar_widget_json"

        /// 最多渲染 6 条（布局里固定 6 行）。
        private const val MAX_ROWS = 6

        private val ROW_IDS = intArrayOf(
            R.id.calendar_row_0, R.id.calendar_row_1, R.id.calendar_row_2,
            R.id.calendar_row_3, R.id.calendar_row_4, R.id.calendar_row_5
        )
        private val TIME_IDS = intArrayOf(
            R.id.calendar_time_0, R.id.calendar_time_1, R.id.calendar_time_2,
            R.id.calendar_time_3, R.id.calendar_time_4, R.id.calendar_time_5
        )
        private val TITLE_IDS = intArrayOf(
            R.id.calendar_title_0, R.id.calendar_title_1, R.id.calendar_title_2,
            R.id.calendar_title_3, R.id.calendar_title_4, R.id.calendar_title_5
        )

        internal fun updateAppWidget(
            context: Context,
            mgr: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = es.antonborri.home_widget.HomeWidgetPlugin.getData(context)
            val jsonStr = prefs.getString(KEY_JSON, null)

            var dateText = ""
            val rows = mutableListOf<Triple<String, String, Boolean>>() // time, title, done
            if (!jsonStr.isNullOrBlank()) {
                try {
                    val obj = JSONObject(jsonStr)
                    dateText = obj.optString("date", "")
                    val arr = obj.optJSONArray("tasks")
                    if (arr != null) {
                        for (i in 0 until minOf(arr.length(), MAX_ROWS)) {
                            val t = arr.optJSONObject(i) ?: continue
                            val title = t.optString("title", "")
                            if (title.isEmpty()) continue
                            rows.add(
                                Triple(
                                    t.optString("time", ""),
                                    title,
                                    t.optBoolean("done", false)
                                )
                            )
                        }
                    }
                } catch (_: Throwable) {
                    // 坏数据按空渲染，不让 widget 白屏。
                }
            }

            val colorTertiary = androidx.core.content.ContextCompat.getColor(context, R.color.w_text_tertiary)
            val colorPrimary = androidx.core.content.ContextCompat.getColor(context, R.color.w_text_primary)

            val views = RemoteViews(context.packageName, R.layout.calendar_widget).apply {
                setTextViewText(R.id.calendar_date, dateText)

                setViewVisibility(
                    R.id.calendar_empty,
                    if (rows.isEmpty()) View.VISIBLE else View.GONE
                )
                for (i in 0 until MAX_ROWS) {
                    val row = rows.getOrNull(i)
                    setViewVisibility(ROW_IDS[i], if (row != null) View.VISIBLE else View.GONE)
                    if (row != null) {
                        setTextViewText(TIME_IDS[i], row.first)
                        // 已完成：前缀 ✓（RemoteViews 下 span 不稳定，用符号 + 弱色）。
                        setTextViewText(TITLE_IDS[i], if (row.third) "✓ ${row.second}" else row.second)
                        setTextColor(TITLE_IDS[i], if (row.third) colorTertiary else colorPrimary)
                    }
                }

                // 整体点击：打开日历页。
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
                setOnClickPendingIntent(R.id.calendar_container, openPi)
            }

            // 自定义背景（第 7 轮反馈）：跟随主题时两层 GONE，露出根上底板。
            WidgetBackground.apply(
                context,
                views,
                appWidgetId,
                R.id.calendar_widget_bg,
                R.id.calendar_widget_scrim,
            )

            mgr.updateAppWidget(appWidgetId, views)
        }
    }
}
