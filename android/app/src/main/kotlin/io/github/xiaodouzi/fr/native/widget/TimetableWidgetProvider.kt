package io.github.xiaodouzi.fr.native.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetPlugin
import io.github.xiaodouzi.fr.MainActivity
import io.github.xiaodouzi.fr.R
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * 课表桌面小组件
 *
 * 渲染策略（XML 化版）：
 * - 扔掉 Canvas+Bitmap，直接用 XML 布局（LinearLayout + TextView + weight）
 * - 字号 / 单元格比例硬编码在 res/values/styles.xml 的 TimetableCell 样式中
 *   - 单元格宽 ≈ 38dp（5×4 widget），课程 textSize = 28sp → 单字宽 ≈ 28dp → 比例 0.74 ≈ 0.75
 * - 课程数据按"当前周"在 Dart 端预过滤后写入 SharedPreferences，Kotlin 仅做渲染
 * - 主 app 进程被杀后 widget 仍能显示：系统 30 分钟周期 + 用户点标题触发 ACTION_REFRESH
 */
class TimetableWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) updateAppWidget(context, appWidgetManager, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(
                ComponentName(context, TimetableWidgetProvider::class.java)
            )
            for (id in ids) updateAppWidget(context, mgr, id)
        }
    }

    companion object {
        const val ACTION_REFRESH = "io.github.xiaodouzi.fr.action.TIMETABLE_WIDGET_REFRESH"

        private const val MAX_DAYS = 7
        private const val MAX_SLOTS = 5

        // 莫兰迪色（与 Flutter 端 timetable_widget_colors.dart 保持一致）
        private val COURSE_PALETTE = intArrayOf(
            0xFF8B9DC3.toInt(), // 灰蓝
            0xFF9E8FA8.toInt(), // 灰紫
            0xFFB58AA5.toInt(), // 灰粉
            0xFFC49A8B.toInt(), // 灰橘
            0xFFA8C4A2.toInt(), // 灰绿
            0xFF7FAAAA.toInt(), // 灰青
            0xFFA5B5C4.toInt(), // 雾蓝
            0xFFC4B5A0.toInt()  // 灰棕
        )

        // 8 课程色 tinted 底 drawable（顺序与 COURSE_PALETTE 对应）
        // 用 setBackgroundResource 走 RemoteViews 白名单，比 setColorFilter 安全。
        // tinted 底（课程色 22% alpha）+ 深色字，替代旧版「实心色块 + 白字」。
        private val COURSE_PALETTE_DRAWABLES = intArrayOf(
            R.drawable.w_cell_0,
            R.drawable.w_cell_1,
            R.drawable.w_cell_2,
            R.drawable.w_cell_3,
            R.drawable.w_cell_4,
            R.drawable.w_cell_5,
            R.drawable.w_cell_6,
            R.drawable.w_cell_7
        )

        /**
         * 把 cell 颜色映射到对应 tinted 圆角 drawable 资源 id。
         * 找不到匹配（如 Dart 端传了未知色）时回退到透明空格，文字仍可读。
         */
        private fun cellColorToDrawableRes(color: Int): Int {
            val idx = COURSE_PALETTE.indexOf(color)
            return if (idx >= 0) COURSE_PALETTE_DRAWABLES[idx]
            else R.drawable.w_cell_empty
        }

        // 单元格资源 ID 表（35 个 cell_0_0 .. cell_4_6）
        private val CELL_IDS: Array<IntArray> = arrayOf(
            intArrayOf(
                R.id.cell_0_0, R.id.cell_0_1, R.id.cell_0_2, R.id.cell_0_3,
                R.id.cell_0_4, R.id.cell_0_5, R.id.cell_0_6
            ),
            intArrayOf(
                R.id.cell_1_0, R.id.cell_1_1, R.id.cell_1_2, R.id.cell_1_3,
                R.id.cell_1_4, R.id.cell_1_5, R.id.cell_1_6
            ),
            intArrayOf(
                R.id.cell_2_0, R.id.cell_2_1, R.id.cell_2_2, R.id.cell_2_3,
                R.id.cell_2_4, R.id.cell_2_5, R.id.cell_2_6
            ),
            intArrayOf(
                R.id.cell_3_0, R.id.cell_3_1, R.id.cell_3_2, R.id.cell_3_3,
                R.id.cell_3_4, R.id.cell_3_5, R.id.cell_3_6
            ),
            intArrayOf(
                R.id.cell_4_0, R.id.cell_4_1, R.id.cell_4_2, R.id.cell_4_3,
                R.id.cell_4_4, R.id.cell_4_5, R.id.cell_4_6
            )
        )

        private val DAY_IDS = intArrayOf(
            R.id.day_0, R.id.day_1, R.id.day_2, R.id.day_3,
            R.id.day_4, R.id.day_5, R.id.day_6
        )

        private val SLOT_IDS = intArrayOf(
            R.id.slot_0, R.id.slot_1, R.id.slot_2, R.id.slot_3, R.id.slot_4
        )

        // 颜色全部读资源（深浅色自动切换），不再硬编码 ARGB
        private const val KEY_JSON = "timetable_widget_json"

        internal fun updateAppWidget(
            context: Context,
            mgr: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = HomeWidgetPlugin.getData(context)
            val jsonStr = prefs.getString(KEY_JSON, null)

            val parsed = parseData(jsonStr)
            val todayDayOfCycle = computeTodayDayOfCycle(
                startDateIso = parsed.startDateIso,
                daysPerCycle = parsed.daysPerCycle
            )
            val weekNumber = computeCurrentWeekNumber(
                startDateIso = parsed.startDateIso,
                daysPerCycle = parsed.daysPerCycle
            )

            val colorSecondary = ContextCompat.getColor(context, R.color.w_text_secondary)
            val colorTertiary = ContextCompat.getColor(context, R.color.w_text_tertiary)
            val colorAccent = ContextCompat.getColor(context, R.color.w_accent)

            val views = RemoteViews(context.packageName, R.layout.timetable_widget).apply {
                // 标题左对齐固定「课程表」，周次退到右侧弱级 —— 标题不再抢内容
                setTextViewText(R.id.timetable_title, "课程表")
                setTextViewText(
                    R.id.timetable_week,
                    if (weekNumber > 0) "第 $weekNumber 周" else ""
                )

                // 1) 课程格子
                for (s in 0 until MAX_SLOTS) {
                    for (d in 0 until MAX_DAYS) {
                        val cellId = CELL_IDS[s][d]
                        val outOfRange = d >= parsed.daysPerCycle || s >= parsed.slotsPerDay
                        val cell = if (outOfRange) null
                        else parsed.cells.getOrNull(d * MAX_SLOTS + s)

                        if (cell == null) {
                            setTextViewText(cellId, "")
                            // 无课：全透明（今日列极淡强调底）—— 空就是空，不铺灰块
                            val emptyDrawable = if (d == todayDayOfCycle)
                                R.drawable.w_cell_today
                            else
                                R.drawable.w_cell_empty
                            setInt(cellId, "setBackgroundResource", emptyDrawable)
                        } else {
                            // 三行排版：课程名(2 行 × 4 字) + 地点(1 行)
                            val displayText = cell.displayText
                            setTextViewText(cellId, displayText)
                            // 用预制 tinted 圆角 drawable（RemoteViews 白名单内）
                            setInt(cellId, "setBackgroundResource", cellColorToDrawableRes(cell.color))
                        }
                    }
                }

                // 2) 左侧节数（slotsPerDay 之外的再弱一级）
                for (s in 0 until MAX_SLOTS) {
                    val outOfRange = s >= parsed.slotsPerDay
                    setTextColor(SLOT_IDS[s], if (outOfRange) colorTertiary else colorSecondary)
                }

                // 3) 顶部星期：今天用强调色文字标记，不再整列蓝底白字
                for (d in 0 until MAX_DAYS) {
                    setTextColor(DAY_IDS[d], if (d == todayDayOfCycle) colorAccent else colorTertiary)
                }

                // 4) 标题栏：可点击触发 ACTION_REFRESH（兜底：app 进程被杀后仍能刷新）
                val refreshIntent = Intent(context, TimetableWidgetProvider::class.java).apply {
                    action = ACTION_REFRESH
                }
                val refreshPi = PendingIntent.getBroadcast(
                    context,
                    appWidgetId,
                    refreshIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                setOnClickPendingIntent(R.id.timetable_title, refreshPi)

                // 5) 主体点击：打开 app 到课表页
                val openIntent = Intent(context, MainActivity::class.java).apply {
                    action = Intent.ACTION_VIEW
                    data = android.net.Uri.parse("fr://timetable")
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                }
                val openPi = PendingIntent.getActivity(
                    context,
                    appWidgetId,
                    openIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                setOnClickPendingIntent(R.id.timetable_container, openPi)
            }

            mgr.updateAppWidget(appWidgetId, views)
        }

        // ──────────────────── 数据解析 ────────────────────

        private data class Cell(
            val title: String,
            val location: String,
            val color: Int
        ) {
            /// 三行排版文本：课程名(2 行 × 4 字) + 地点(1 行)
            /// 标题 > 8 字时第 8 位变 …，与 app 端 core/timetable _splitEvenly 思路一致
            /// 无地点则只显示标题两行
            val displayText: String
                get() {
                    val titleLines = formatTitleTwoLines(title)
                    val titleText = if (titleLines.isEmpty()) "" else titleLines.joinToString("\n")
                    val loc = location.trim()
                    return if (loc.isEmpty()) titleText else "$titleText\n$loc"
                }
        }

        /**
         * 把标题切成 2 行，每行最多 4 字。
         *
         * - 长度 <= 4：1 行返回
         * - 长度 5~8：2 行均分（5->"AB"/"CDE"，6->"ABC"/"DEF"，7->"ABCD"/"EFG"，8->"ABCD"/"EFGH"）
         * - 长度 > 8：截到 7 字 + …，再切成 2 行（如 "ABCD" + "EFG…"）
         */
        private fun formatTitleTwoLines(title: String): List<String> {
            if (title.isEmpty()) return emptyList()

            val maxChars = 8
            val display = if (title.length > maxChars) {
                title.substring(0, maxChars - 1) + "…"
            } else {
                title
            }

            val len = display.length
            if (len <= 4) return listOf(display)

            val lineCount = 2
            val base = len / lineCount
            val extra = len % lineCount
            val lines = mutableListOf<String>()
            var start = 0
            for (i in 0 until lineCount) {
                val count = base + (if (i < extra) 1 else 0)
                lines.add(display.substring(start, start + count))
                start += count
            }
            return lines
        }

        private data class Parsed(
            val startDateIso: String,
            val daysPerCycle: Int,
            val slotsPerDay: Int,
            val cells: List<Cell?>
        )

        private fun parseData(jsonStr: String?): Parsed {
            val emptyCells = List<Cell?>(MAX_DAYS * MAX_SLOTS) { null }
            if (jsonStr.isNullOrBlank()) {
                return Parsed("1970-01-01", 0, 0, emptyCells)
            }
            return try {
                val obj = JSONObject(jsonStr)
                val startIso = obj.optString("startDateIso", "1970-01-01")
                val days = obj.optInt("daysPerCycle", 0).coerceIn(0, MAX_DAYS)
                val slots = obj.optInt("slotsPerDay", 0).coerceIn(0, MAX_SLOTS)
                val arr = obj.optJSONArray("cells") ?: org.json.JSONArray()

                val cells = mutableListOf<Cell?>()
                for (i in 0 until MAX_DAYS * MAX_SLOTS) {
                    if (i >= arr.length()) {
                        cells.add(null)
                        continue
                    }
                    val c = arr.optJSONObject(i) ?: continue
                    val title = c.optString("title", "")
                    if (title.isEmpty()) {
                        cells.add(null)
                        continue
                    }
                    val location = c.optString("location", "")
                    val colorHex = c.optString("color", "")
                    val colorInt = parseHexColor(colorHex) ?: 0xFF9E9E9E.toInt()
                    cells.add(Cell(title = title, location = location, color = colorInt))
                }

                Parsed(startIso, days, slots, cells)
            } catch (e: Throwable) {
                Parsed("1970-01-01", 0, 0, emptyCells)
            }
        }

        private fun parseHexColor(hex: String?): Int? {
            if (hex.isNullOrBlank()) return null
            val s = if (hex.startsWith("#")) hex else "#$hex"
            return try {
                android.graphics.Color.parseColor(s)
            } catch (_: Throwable) {
                null
            }
        }

        /**
         * 根据 startDateIso + daysPerCycle 计算今天在周期中的 dayOfCycle。
         * 超出 [startDate, ...) 返回 -1；daysPerCycle == 0 时返回 -1。
         */
        private fun computeTodayDayOfCycle(startDateIso: String, daysPerCycle: Int): Int {
            if (daysPerCycle <= 0) return -1
            val dayOffset = dayOffsetFromStart(startDateIso) ?: return -1
            if (dayOffset < 0) return -1
            return dayOffset % daysPerCycle
        }

        /**
         * 计算当前周次（1-based）。1 周 = 7 自然日，与 daysPerCycle 解耦，
         * 方便用户按"教学周"理解。
         */
        private fun computeCurrentWeekNumber(
            startDateIso: String,
            daysPerCycle: Int
        ): Int {
            if (daysPerCycle <= 0) return -1
            val dayOffset = dayOffsetFromStart(startDateIso) ?: return -1
            if (dayOffset < 0) return -1
            return (dayOffset / 7) + 1
        }

        private fun dayOffsetFromStart(startDateIso: String): Int? {
            return try {
                val sdf = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
                    timeZone = TimeZone.getDefault()
                    isLenient = false
                }
                val start = sdf.parse(startDateIso) ?: return null
                val today = java.util.Calendar.getInstance().apply {
                    time = Date()
                    set(java.util.Calendar.HOUR_OF_DAY, 0)
                    set(java.util.Calendar.MINUTE, 0)
                    set(java.util.Calendar.SECOND, 0)
                    set(java.util.Calendar.MILLISECOND, 0)
                }.time
                val startCal = java.util.Calendar.getInstance().apply {
                    time = start
                    set(java.util.Calendar.HOUR_OF_DAY, 0)
                    set(java.util.Calendar.MINUTE, 0)
                    set(java.util.Calendar.SECOND, 0)
                    set(java.util.Calendar.MILLISECOND, 0)
                }.time
                ((today.time - startCal.time) / (1000L * 60 * 60 * 24)).toInt()
            } catch (_: Throwable) {
                null
            }
        }
    }
}
