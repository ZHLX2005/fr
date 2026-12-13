package io.github.xiaodouzi.fr.native.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetPlugin
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * 日历族桌面小组件的自定义背景（第 7 轮反馈「需要支持自定义背景」）。
 *
 * 配置由 Dart 端（CalendarWidgetBackground）写进 home_widget 的全局 KV：
 * - `calendar_widget_bg_mode`：`theme`（跟随主题，根上自有底板）/ `image`
 * - `calendar_widget_bg_image`：图片模式下的内部存储绝对路径
 *
 * 图片由应用自己拷贝进私有目录，AppWidgetProvider 与应用同进程，直接
 * 按路径解码。RemoteViews 只能传 Bitmap，而跨进程单次事务上限 1MB，
 * 所以这里按小组件尺寸缩放并把总像素压到 [MAX_PIXELS] 以内，避免
 * TransactionTooLargeException（渲染失败会整块白屏）。
 *
 * 圆角沿图片边缘做透明裁切，露出根上的暖米底板（视觉上仍是圆角卡片）。
 */
internal object WidgetBackground {

    private const val KEY_MODE = "calendar_widget_bg_mode"
    private const val KEY_IMAGE = "calendar_widget_bg_image"

    private const val MODE_IMAGE = "image"

    /** 圆角半径（dp），与 calendar_widget_background.xml 的 20dp 对齐。 */
    private const val CORNER_DP = 20f

    /** Bitmap 总像素上限：ARGB_8888 下约 600KB，给 1MB 的 binder 事务留余量。 */
    private const val MAX_PIXELS = 150_000

    /**
     * 把自定义背景落到 [views] 上。[imageViewId] / [scrimViewId] 是布局里
     * 叠在根容器下的图片层与主题色薄纱层；跟随主题时两层都 GONE。
     */
    fun apply(
        context: Context,
        views: RemoteViews,
        appWidgetId: Int,
        imageViewId: Int,
        scrimViewId: Int,
    ) {
        val prefs = HomeWidgetPlugin.getData(context)
        val mode = prefs.getString(KEY_MODE, null)
        val bitmap = if (mode == MODE_IMAGE) {
            decode(context, appWidgetId, prefs.getString(KEY_IMAGE, null))
        } else {
            null
        }

        if (bitmap == null) {
            views.setViewVisibility(imageViewId, View.GONE)
            views.setViewVisibility(scrimViewId, View.GONE)
            return
        }

        views.setImageViewBitmap(imageViewId, bitmap)
        views.setViewVisibility(imageViewId, View.VISIBLE)
        views.setViewVisibility(scrimViewId, View.VISIBLE)
    }

    private fun decode(context: Context, appWidgetId: Int, path: String?): Bitmap? {
        if (path.isNullOrBlank()) return null
        return try {
            val file = File(path)
            if (!file.exists() || file.length() == 0L) return null
            val (targetW, targetH) = targetSize(context, appWidgetId)

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sample = 1
            while (bounds.outWidth / (sample * 2) >= targetW &&
                bounds.outHeight / (sample * 2) >= targetH
            ) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            val source = BitmapFactory.decodeFile(path, opts) ?: return null

            val cropped = centerCrop(source, targetW, targetH)
            if (cropped !== source) source.recycle()

            val rounded = roundCorners(cropped, dp(context, CORNER_DP))
            if (rounded !== cropped) cropped.recycle()
            rounded
        } catch (_: Throwable) {
            // 坏图片按跟随主题渲染，不让小组件白屏。
            null
        }
    }

    /** 目标位图尺寸（px）：取小组件外框 dp × 密度，再压到 [MAX_PIXELS] 内。 */
    private fun targetSize(context: Context, appWidgetId: Int): Pair<Int, Int> {
        val manager = AppWidgetManager.getInstance(context)
        val options = manager.getAppWidgetOptions(appWidgetId)
        val minW = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
        val minH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110)
        val maxW = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, minW)
        val maxH = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, minH)
        val density = context.resources.displayMetrics.density

        var width = (max(minW, maxW) * density).roundToInt().coerceAtLeast(1)
        var height = (max(minH, maxH) * density).roundToInt().coerceAtLeast(1)
        val pixels = width.toLong() * height.toLong()
        if (pixels > MAX_PIXELS) {
            val scale = sqrt(MAX_PIXELS.toDouble() / pixels.toDouble())
            width = (width * scale).roundToInt().coerceAtLeast(1)
            height = (height * scale).roundToInt().coerceAtLeast(1)
        }
        return width to height
    }

    /** 等比放大铺满目标尺寸后居中裁切（等价 ImageView centerCrop）。 */
    private fun centerCrop(source: Bitmap, targetW: Int, targetH: Int): Bitmap {
        val scale = max(
            targetW.toFloat() / source.width.toFloat(),
            targetH.toFloat() / source.height.toFloat(),
        )
        val scaledW = max(targetW, (source.width * scale).roundToInt())
        val scaledH = max(targetH, (source.height * scale).roundToInt())
        val scaled = if (scaledW == source.width && scaledH == source.height) {
            source
        } else {
            Bitmap.createScaledBitmap(source, scaledW, scaledH, true)
        }
        if (scaled === source) return source
        val x = (scaled.width - targetW) / 2
        val y = (scaled.height - targetH) / 2
        if (scaled.width == targetW && scaled.height == targetH) return scaled
        return Bitmap.createBitmap(scaled, x, y, targetW, targetH)
    }

    /** 圆角裁切：四角透明，露出小组件根上的自有底板。 */
    private fun roundCorners(source: Bitmap, radius: Float): Bitmap {
        val width = source.width
        val height = source.height
        val output = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val path = Path().apply {
            addRoundRect(
                RectF(0f, 0f, width.toFloat(), height.toFloat()),
                radius,
                radius,
                Path.Direction.CW,
            )
        }
        canvas.drawPath(path, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        canvas.drawBitmap(source, 0f, 0f, paint)
        return output
    }

    private fun dp(context: Context, value: Float): Float {
        return value * context.resources.displayMetrics.density
    }
}