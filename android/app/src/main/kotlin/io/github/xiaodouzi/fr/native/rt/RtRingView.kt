package io.github.xiaodouzi.fr.native.rt

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.View
import android.view.ViewOutlineProvider
import android.view.animation.LinearInterpolator
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/**
 * 圆环形态的悬浮球（收起态）。
 *
 * 视觉对齐 dsh-go phone-overlay 的「小球」：实心渐变表面 + 发丝描边 + 顶边高光，
 * 外面一圈状态圆环——已连接为呼吸主色环，连接中为旋转警示环，未连接为断口警示环；
 * 端到端未确认时右上角一枚警示小点；同步成功时来一圈扩散脉冲 + 中心检查勾。
 *
 * 所有动画都尊重系统「移除动画」（animator duration scale = 0）。
 */
class RtRingView(
    context: Context,
    private val palette: RtPalette,
) : View(context) {

    private var state = RtOverlayState()
    private var breath = 1f
    private var flash = 0f
    private var rotation = 0f

    private val density = resources.displayMetrics.density
    private fun dp(v: Float): Float = v * density

    private val surfacePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1f)
        color = palette.border
    }
    private val highlightPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.2f)
        color = palette.highlight
        strokeCap = Paint.Cap.ROUND
    }
    private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(2.4f)
        strokeCap = Paint.Cap.ROUND
    }
    private val pulsePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(2f)
        strokeCap = Paint.Cap.ROUND
    }
    private val glyphPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.8f)
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val circlePath = Path()
    private val ringRect = RectF()

    private val handler = Handler(Looper.getMainLooper())
    private var breathAnimator: ValueAnimator? = null
    private var rotationAnimator: ValueAnimator? = null
    private var flashAnimator: ValueAnimator? = null

    init {
        setLayerType(LAYER_TYPE_HARDWARE, null)
        elevation = dp(6f)
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                val pad = dp(RtGeometry.BALL_PAD_DP.toFloat())
                outline.setOval(
                    pad.toInt(),
                    pad.toInt(),
                    (view.width - pad).toInt(),
                    (view.height - pad).toInt(),
                )
            }
        }
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
        contentDescription = "远程输入悬浮球"
    }

    fun setState(next: RtOverlayState) {
        if (next == state) return
        val prev = state
        state = next
        contentDescription = when {
            next.reconnecting -> "远程输入连接断开，正在重连 ${next.targetLabel}"
            next.connected && next.awaitingAck ->
                "远程输入已连接 ${next.targetLabel}，电脑端暂未确认（网络或电脑端可能卡顿）"
            next.connected && next.e2eOk -> "远程输入已连接 ${next.targetLabel}"
            next.connected -> "远程输入已连接 ${next.targetLabel}，端到端待确认"
            next.connecting -> "远程输入连接中"
            else -> "远程输入未连接"
        }
        if (next.connected && !prev.connected) {
            startBreath()
            stopRotation()
            if (!animationsEnabled()) breath = 0.85f
        } else if (next.connected && prev.connected) {
            startBreath()
        } else if (next.connecting || next.reconnecting) {
            // 连接中 / 断连自动重连中：转圈警示环（与「在线但电脑端没 ACK」
            // 的静止呼吸环区分开）。
            stopBreathLoop()
            startRotation()
            if (!animationsEnabled()) rotation = -90f
        } else {
            stopBreathLoop()
            stopRotation()
            breath = 1f
        }
        invalidate()
    }

    /** 同步成功：中心图标切成对勾 + 外圈扩散脉冲（650ms）。 */
    fun playSyncFlash() {
        flashAnimator?.cancel()
        flashAnimator = null
        if (!animationsEnabled()) {
            flash = 0f
            invalidate()
            return
        }
        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 650
            interpolator = LinearInterpolator()
            addUpdateListener {
                flash = it.animatedValue as Float
                invalidate()
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    flash = 0f
                    flashAnimator = null
                    invalidate()
                }
            })
        }
        flashAnimator = animator
        animator.start()
    }

    private fun animationsEnabled(): Boolean = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ValueAnimator.areAnimatorsEnabled()
        } else {
            Settings.Global.getFloat(
                context.contentResolver,
                Settings.Global.ANIMATOR_DURATION_SCALE,
                1f,
            ) > 0f
        }
    } catch (_: Throwable) {
        true
    }

    private fun startBreath() {
        if (!animationsEnabled()) {
            breath = 0.85f
            return
        }
        if (breathAnimator?.isRunning == true) return
        breathAnimator = ValueAnimator.ofFloat(0.35f, 1f).apply {
            duration = 2400
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
            interpolator = LinearInterpolator()
            addUpdateListener {
                breath = it.animatedValue as Float
                invalidate()
            }
        }.also { it.start() }
    }

    private fun stopBreathLoop() {
        breathAnimator?.cancel()
        breathAnimator = null
    }

    private fun stopRotation() {
        rotationAnimator?.cancel()
        rotationAnimator = null
    }

    private fun startRotation() {
        if (!animationsEnabled()) {
            rotation = -90f
            return
        }
        if (rotationAnimator?.isRunning == true) return
        rotationAnimator = ValueAnimator.ofFloat(0f, 360f).apply {
            duration = 950
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener {
                rotation = it.animatedValue as Float
                invalidate()
            }
        }.also { it.start() }
    }

    override fun onDetachedFromWindow() {
        stopBreathLoop()
        stopRotation()
        flashAnimator?.cancel()
        flashAnimator = null
        handler.removeCallbacksAndMessages(null)
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val pad = dp(RtGeometry.BALL_PAD_DP.toFloat())
        val cx = width / 2f
        val cy = height / 2f
        val radius = min(width, height) / 2f - pad
        if (radius <= 0f) return

        // 表面：上浅下深的实心渐变
        surfacePaint.shader = LinearGradient(
            cx, cy - radius, cx, cy + radius,
            palette.surfaceTop, palette.surfaceBottom, Shader.TileMode.CLAMP,
        )
        canvas.drawCircle(cx, cy, radius, surfacePaint)

        circlePath.reset()
        circlePath.addCircle(cx, cy, radius, Path.Direction.CW)
        canvas.save()
        canvas.clipPath(circlePath)
        val hiRect = RectF(cx - radius * 0.72f, cy - radius * 0.82f, cx + radius * 0.72f, cy + radius * 0.1f)
        canvas.drawArc(hiRect, 200f, 140f, false, highlightPaint)
        canvas.restore()

        canvas.drawCircle(cx, cy, radius - dp(0.5f), borderPaint)

        // 状态环
        val ringInset = dp(3.4f)
        ringRect.set(cx - radius + ringInset, cy - radius + ringInset,
            cx + radius - ringInset, cy + radius - ringInset)
        when {
            flash > 0f -> {
                ringPaint.color = palette.accent
                ringPaint.alpha = 255
                canvas.drawArc(ringRect, -90f, 360f, false, ringPaint)
                val progress = flash
                pulsePaint.color = palette.accent
                pulsePaint.alpha = ((1f - progress) * 150f).toInt().coerceIn(0, 255)
                val grow = dp(2f) + dp(7f) * progress
                canvas.drawCircle(cx, cy, radius + grow, pulsePaint)
            }
            state.connected -> {
                ringPaint.color = palette.accent
                ringPaint.alpha = (0.55f + 0.45f * breath).coerceIn(0f, 1f).let { (it * 255).toInt() }
                canvas.drawArc(ringRect, -90f, 360f, false, ringPaint)
            }
            state.connecting || state.reconnecting -> {
                ringPaint.color = palette.warning
                ringPaint.alpha = 235
                canvas.drawArc(ringRect, rotation, 250f, false, ringPaint)
            }
            else -> {
                ringPaint.color = palette.danger
                ringPaint.alpha = 205
                canvas.drawArc(ringRect, -60f, 300f, false, ringPaint)
            }
        }

        // 端到端未确认 / 已连接但电脑端暂未 ACK：右上角警示点
        if (state.connected && (!state.e2eOk || state.awaitingAck) && flash <= 0f) {
            val angle = Math.toRadians(-42.0)
            val dotR = dp(3.2f)
            val dx = cx + (radius - dp(1f)) * cos(angle).toFloat()
            val dy = cy + (radius - dp(1f)) * sin(angle).toFloat()
            fillPaint.color = palette.surfaceTop
            canvas.drawCircle(dx, dy, dotR + dp(1.4f), fillPaint)
            fillPaint.color = palette.warning
            canvas.drawCircle(dx, dy, dotR, fillPaint)
        }

        // 中心图标：检查勾（同步闪）或键盘图标
        if (flash > 0f) {
            glyphPaint.color = palette.accent
            glyphPaint.strokeWidth = dp(2.3f)
            val check = Path().apply {
                moveTo(cx - dp(5.2f), cy + dp(0.3f))
                lineTo(cx - dp(1.4f), cy + dp(4f))
                lineTo(cx + dp(5.8f), cy - dp(4f))
            }
            canvas.drawPath(check, glyphPaint)
        } else {
            val glyphColor = when {
                state.connected -> palette.accent
                state.connecting || state.reconnecting -> palette.warning
                else -> palette.muted
            }
            glyphPaint.color = glyphColor
            glyphPaint.strokeWidth = dp(1.7f)
            val kw = dp(9f)
            val kh = dp(6f)
            val kRect = RectF(cx - kw, cy - kh, cx + kw, cy + kh)
            canvas.drawRoundRect(kRect, dp(2.6f), dp(2.6f), glyphPaint)
            // 按键：两排小点 / 短横
            val topY = cy - dp(2.1f)
            val botY = cy + dp(2.6f)
            for (i in -1..1) {
                val x = cx + i * dp(3.6f)
                canvas.drawPoint(x, topY, glyphPaint)
            }
            canvas.drawLine(cx - dp(4.2f), botY, cx + dp(4.2f), botY, glyphPaint)
        }
    }
}
