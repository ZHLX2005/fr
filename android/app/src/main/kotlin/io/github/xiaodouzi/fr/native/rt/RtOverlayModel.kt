package io.github.xiaodouzi.fr.native.rt

import android.content.Context
import android.content.res.Configuration
import android.graphics.Color

/**
 * 远程输入悬浮窗的纯状态模型（原生视图只读这个）。
 *
 * connected / connecting / e2eOk 来自 Dart 的 RtSession 事件；targetLabel 是
 * 目标电脑的显示名（统一登录列表里的 label，拿不到时退回 clientId）。
 *
 * reconnecting / awaitingAck 用来把两种「没反应」分开显示：
 *   - reconnecting：WS 已断、会话正在自动重连（客户端彻底断连）；
 *   - awaitingAck：WS 仍在线，但发出去的文本迟迟没收到 PC 的 ACK（网络卡顿
 *     或电脑端被阻塞，不是断线）。
 */
data class RtOverlayState(
    val connected: Boolean = false,
    val e2eOk: Boolean = false,
    val connecting: Boolean = false,
    val targetLabel: String = "电脑",
    val reconnecting: Boolean = false,
    val awaitingAck: Boolean = false,
)

/** 悬浮窗配色：对齐 dsh-go phone-overlay 的「实心表面 + 发丝边 + 顶边高光」。 */
data class RtPalette(
    val surfaceTop: Int,
    val surfaceBottom: Int,
    val ink: Int,
    val muted: Int,
    val border: Int,
    val highlight: Int,
    val accent: Int,
    val onAccent: Int,
    val danger: Int,
    val pressed: Int,
    val warning: Int,
    val dark: Boolean,
)

object RtPalettes {
    fun of(context: Context): RtPalette {
        val night = (context.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        return if (night) {
            RtPalette(
                surfaceTop = Color.parseColor("#2C313C"),
                surfaceBottom = Color.parseColor("#262A34"),
                ink = Color.parseColor("#F2F5FB"),
                muted = Color.parseColor("#9AA3B5"),
                border = Color.parseColor("#1AFFFFFF"),
                highlight = Color.parseColor("#24FFFFFF"),
                accent = Color.parseColor("#7C9CFF"),
                onAccent = Color.parseColor("#10182B"),
                danger = Color.parseColor("#D9778A"),
                pressed = Color.parseColor("#363C49"),
                warning = Color.parseColor("#E0B45C"),
                dark = true,
            )
        } else {
            RtPalette(
                surfaceTop = Color.parseColor("#FDFDFF"),
                surfaceBottom = Color.parseColor("#F5F7FC"),
                ink = Color.parseColor("#172033"),
                muted = Color.parseColor("#6B7489"),
                border = Color.parseColor("#1A0B152D"),
                highlight = Color.parseColor("#E6FFFFFF"),
                accent = Color.parseColor("#3D6DFF"),
                onAccent = Color.parseColor("#FFFFFF"),
                danger = Color.parseColor("#B5485A"),
                pressed = Color.parseColor("#EEF1F7"),
                warning = Color.parseColor("#C08A2E"),
                dark = false,
            )
        }
    }
}

/** 几何常量与纯计算（不碰 View，方便单测 / 调参）。 */
object RtGeometry {
    /** 圆环可见直径（dp）；也是横条的高度——同一圆角 28 在两个形态间连续。 */
    const val BALL_VISUAL_DP = 56
    const val BALL_PAD_DP = 8
    const val BALL_WINDOW_DP = BALL_VISUAL_DP + BALL_PAD_DP * 2

    const val BAR_HEIGHT_DP = 56
    const val BAR_MAX_WIDTH_DP = 420
    const val BAR_SIDE_MARGIN_DP = 12
    const val TOP_GAP_DP = 6

    /**
     * 横条输入框最多显示的行数：文字到 2~3 行时横条随内容长高（单行仍是
     * 56dp 胶囊），超过 3 行后高度封顶、在输入框内部上下滚动。
     */
    const val BAR_MAX_LINES = 3

    /** 输入框上下留白（dp）：多行时避免文字贴边，也让 2 行开始就能撑高。 */
    const val BAR_INPUT_VERTICAL_PADDING_DP = 8

    /** 圆环窗口外沿距屏幕边（视觉圆实际离边 = 该值 + BALL_PAD_DP = 12dp）。 */
    const val BALL_EDGE_WINDOW_MARGIN_DP = 4

    fun clamp(v: Int, lo: Int, hi: Int): Int = if (lo > hi) lo else v.coerceIn(lo, hi)

    fun lerp(a: Int, b: Int, f: Float): Int = (a + (b - a) * f).toInt()

    /** 圆环停靠到较近一侧时的窗口左上角 x（px）。 */
    fun dockedBallX(screenW: Int, ballWindow: Int, margin: Int): Int {
        return clamp(margin, 0, (screenW - ballWindow).coerceAtLeast(0))
    }

    /** 横条展开后的目标宽度（px）。 */
    fun barWidth(screenW: Int, sideMargin: Int, maxWidth: Int): Int {
        return (screenW - sideMargin * 2).coerceAtMost(maxWidth).coerceAtLeast(1)
    }
}

/** 原生 EditText 的虚拟字符规则：与 Dart 侧 data/rt_input_text.dart 同源。 */
object RtTextRules {
    /** 头部零宽虚拟字符（U+200B）：空框退格也要产生可被 TextWatcher 观察到的文本变化。 */
    const val VIRTUAL_CHAR = "\u200B"

    fun visible(raw: String): String =
        if (raw.indexOf(VIRTUAL_CHAR) < 0) raw else raw.replace(VIRTUAL_CHAR, "")

    fun normalize(raw: String): String = VIRTUAL_CHAR + visible(raw)

    /** 是否含 CJK 统表汉字（语音识别中间结果；拼音拼写中间态只含 ASCII）。 */
    fun hasCjk(s: String): Boolean {
        for (ch in s) {
            val code = ch.code
            if ((code in 0x4E00..0x9FFF) || (code in 0x3400..0x4DBF)) return true
        }
        return false
    }
}
