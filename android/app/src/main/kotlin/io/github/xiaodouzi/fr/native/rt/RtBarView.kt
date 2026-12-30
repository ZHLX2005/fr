package io.github.xiaodouzi.fr.native.rt

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewOutlineProvider
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 展开态：横条输入框（圆环拉长成胶囊）。
 *
 * 与圆环同一份表面语言：实心渐变 + 发丝边 + 顶边高光、同一 28dp 圆角——展开 / 收起
 * 由服务做窗口矩形变形，视觉上是同一个物体在变（对齐 dsh-go phone-overlay）。
 *
 * 文本双向绑定：
 *   · 原生 EditText 里输入 → TextWatcher 维护头部虚拟字符（U+200B）、composing 挂起 /
 *     1.5s CJK 兜底、空框退格事件，再把可见文本发回 Dart；
 *   · Dart 共享控制器变化 → setExternalText（同文本直接跳过，避免回显环）。
 *
 * 交互：
 *   · 高度随内容自适应：单行保持 56dp 胶囊；文字换到 2~3 行时横条长高，
 *     最多 3 行（RtGeometry.BAR_MAX_LINES），超过 3 行后高度封顶并在输入框
 *     内部上下滚动；高度变化经 onBarHeightChanged 通知服务重新避让键盘/底边；
 *   · 输入法发送键 / 回车 → onSubmit（Dart 补换行，enterMode=enter 时发送并清空）；
 *   · ⌫ 空框退格 → onEmptyBackspace（Dart 补一次 PC backspace 热键）；
 *   · 清空键 → onClear；收起键 → onCollapse（横条收回圆环的唯一入口）；
 *   · 关闭键 → onClose（隐藏悬浮窗，连接保持）；左侧状态圆环只负责拖动整条
 *     （未连接时点按重连）。点窗口外 / 返回键不再自动收回——只让显式按钮
 *     控制展开与收回，碰其他位置不把输入条收掉。
 */
class RtBarView(
    context: Context,
    private val palette: RtPalette,
    initialText: String,
    initialE2eOk: Boolean,
    initialState: RtOverlayState,
    private val listener: Listener,
) : LinearLayout(context) {

    interface Listener {
        fun onTextChanged(text: String)
        fun onEmptyBackspace()
        fun onSubmit()
        fun onClear()
        fun onCollapse()
        fun onClose()
        fun onReconnect()
        fun onIme(imeBottomPx: Int, visible: Boolean)

        /** 横条自身高度变化（多行长高 / 回落 / 提示条出现）：服务据此重新避让。 */
        fun onBarHeightChanged(heightPx: Int)
    }

    private val density = resources.displayMetrics.density
    private fun dp(v: Float): Int = (v * density + 0.5f).toInt()
    private fun dpf(v: Float): Float = v * density

    private val handler = Handler(Looper.getMainLooper())

    private var state = initialState
    private var e2eOk = initialE2eOk
    // 最近一次观测到的 EditText 可见文本（合成中间态也会推进它）
    private var lastVisible = RtTextRules.visible(initialText)
    private var lastRaw = RtTextRules.VIRTUAL_CHAR + lastVisible
    // 最近一次真正上报给 Dart 的可见文本。必须与 lastVisible 分开：合成期
    // 文本变化只推进 lastVisible、不立刻上报，若二者共用一个字段，语音听写
    // 清合成区（不改文本）后就再也判不出「这段还没上报」。
    private var lastNotifiedVisible = lastVisible
    private var settingText = false
    private var attached = false
    private var composingRunnable: Runnable? = null
    private var noticeRunnable: Runnable? = null

    // 周期对账监控：TextWatcher 只在文本内容变化时回调，部分输入法（自带语音
    // 听写）结束合成只清合成区、不改文本内容，afterTextChanged 不会触发；
    // 定时按「最后已上报文本」对账，把漏报的文本补发出去。合成区里的文本则
    // 等到静默满 COMPOSING_FALLBACK_MS 再发（等价于无 watcher 也生效的看门狗）。
    private var monitorLastRaw = ""
    private var monitorIdleAt = 0L
    private val monitorRunnable = object : Runnable {
        override fun run() {
            if (!attached) return
            val raw = edit.text?.toString() ?: ""
            val now = android.os.SystemClock.uptimeMillis()
            if (raw != monitorLastRaw) {
                monitorLastRaw = raw
                monitorIdleAt = now
            }
            val idle = now - monitorIdleAt
            flushPendingText(allowComposing = idle >= COMPOSING_FALLBACK_MS)
            handler.postDelayed(this, MONITOR_INTERVAL_MS)
        }
    }

    private val surface = RtSurfaceLayout(context, palette)
    private val row: LinearLayout
    private val statusHandle: RtStatusHandleView
    private val edit: EditText
    private val noticeView: TextView
    private var noticeShown = false

    init {
        orientation = VERTICAL
        clipChildren = false
        clipToPadding = false

        surface.layoutParams = LayoutParams(
            LayoutParams.MATCH_PARENT,
            LayoutParams.WRAP_CONTENT,
        )
        surface.minimumHeight = dp(RtGeometry.BAR_HEIGHT_DP.toFloat())
        surface.orientation = HORIZONTAL
        surface.gravity = Gravity.CENTER_VERTICAL
        surface.setPadding(dp(6f), 0, dp(6f), 0)

        statusHandle = RtStatusHandleView(context, palette).apply {
            layoutParams = LinearLayout.LayoutParams(dp(40f), dp(RtGeometry.BAR_HEIGHT_DP.toFloat()))
            isFocusable = false
            isClickable = false
            contentDescription = "拖动横条 / 连接状态"
        }

        edit = EditText(context).apply {
            // 高度随文本行数自适应：单行时被 minHeight 撑成 56dp 胶囊；换行到
            // 2~3 行时随内容长高，封顶 3 行（maxLines）后在框内上下滚动。
            layoutParams = LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f,
            )
            minimumHeight = dp(RtGeometry.BAR_HEIGHT_DP.toFloat())
            background = null
            val padV = dp(RtGeometry.BAR_INPUT_VERTICAL_PADDING_DP.toFloat())
            setPadding(dpf(2f).toInt(), padV, dpf(4f).toInt(), padV)
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            setSingleLine(false)
            maxLines = RtGeometry.BAR_MAX_LINES
            inputType = InputType.TYPE_CLASS_TEXT or
                InputType.TYPE_TEXT_FLAG_CAP_SENTENCES or
                InputType.TYPE_TEXT_FLAG_MULTI_LINE
            imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setHorizontallyScrolling(false)
            setLineSpacing(dpf(2f), 1f)
            isVerticalScrollBarEnabled = true
            scrollBarStyle = View.SCROLLBARS_INSIDE_INSET
            overScrollMode = View.OVER_SCROLL_NEVER
            isFocusable = true
            isFocusableInTouchMode = true
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            includeFontPadding = false
            filters = arrayOf(InputFilter.LengthFilter(MAX_VISIBLE + 1))
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEND) {
                    submit()
                    true
                } else {
                    false
                }
            }
            // 多行输入框里部分输入法 / 外接键盘会把回车当按键事件发来：
            // 统一走 submit（由 Dart 决定发送还是补换行），不直接插 \n。
            setOnKeyListener { _, keyCode, event ->
                val isEnter = keyCode == KeyEvent.KEYCODE_ENTER ||
                    keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER
                if (!isEnter) return@setOnKeyListener false
                if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    submit()
                }
                // DOWN/UP 都消费，避免 TextView 在多行模式下再补一个换行。
                true
            }
        }

        row = LinearLayout(context).apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.WRAP_CONTENT,
            )
            alpha = 0f
        }
        row.addView(statusHandle)
        row.addView(edit)
        row.addView(makeGlyphButton(RtGlyphButton.Kind.CLEAR) { listener.onClear() })
        row.addView(makeGlyphButton(RtGlyphButton.Kind.COLLAPSE) { listener.onCollapse() })
        row.addView(makeGlyphButton(RtGlyphButton.Kind.CLOSE) { listener.onClose() })
        surface.addView(row)

        addView(surface)

        noticeView = TextView(context).apply {
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(6f)
            }
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setPadding(dp(12f), dp(6f), dp(12f), dp(6f))
            maxLines = 2
            gravity = Gravity.CENTER_VERTICAL
            visibility = GONE
            isClickable = false
        }
        addView(noticeView)

        isFocusable = true
        isFocusableInTouchMode = true
        setOnApplyWindowInsetsListener { _, insets ->
            val ime = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                insets.getInsets(android.view.WindowInsets.Type.ime()).bottom
            } else {
                insets.systemWindowInsetBottom
            }
            listener.onIme(ime, ime > 0)
            insets
        }

        applyStateToViews()
        setExternalText(initialText, force = true)
    }

    private fun makeGlyphButton(kind: RtGlyphButton.Kind, onClick: () -> Unit): RtGlyphButton {
        return RtGlyphButton(context, palette, kind).apply {
            layoutParams = LinearLayout.LayoutParams(dp(36f), dp(40f)).apply {
                gravity = Gravity.CENTER_VERTICAL
            }
            contentDescription = when (kind) {
                RtGlyphButton.Kind.CLEAR -> "清空输入"
                RtGlyphButton.Kind.COLLAPSE -> "收起为圆环"
                RtGlyphButton.Kind.CLOSE -> "关闭悬浮窗"
            }
            setOnClickListener { onClick() }
        }
    }

    /** 拖动整条横条时用的抓手（服务给它挂触摸监听）。 */
    val dragHandle: View get() = statusHandle

    /** 状态是否已连接（服务点按抓手时判断走重连还是收起）。 */
    val connected: Boolean get() = state.connected

    /** 展开动画期间先隐藏内容，收尾再淡入。 */
    fun setContentVisible(visible: Boolean, animate: Boolean = true) {
        if (!animate) {
            row.alpha = if (visible) 1f else 0f
            return
        }
        row.animate().cancel()
        row.animate().alpha(if (visible) 1f else 0f).setDuration(160).start()
    }

    fun setState(next: RtOverlayState, nextE2eOk: Boolean) {
        val changed = next != state || nextE2eOk != e2eOk
        state = next
        e2eOk = nextE2eOk
        if (changed) applyStateToViews()
    }

    private fun applyStateToViews() {
        statusHandle.setState(state, e2eOk)
        edit.hint = when {
            state.reconnecting -> "连接断开，正在重连…"
            state.connected && state.awaitingAck ->
                "输入并同步到 ${state.targetLabel}…（电脑端暂未确认）"
            state.connected -> "输入并同步到 ${state.targetLabel}…"
            state.connecting -> "连接中…"
            else -> "未连接电脑 · 点左侧圆环重试"
        }
        edit.setHintTextColor(palette.muted)
        edit.setTextColor(palette.ink)
    }

    fun focusInput() {
        edit.requestFocus()
        edit.post {
            try {
                edit.setSelection(edit.text?.length ?: 0)
                val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showSoftInput(edit, InputMethodManager.SHOW_IMPLICIT)
            } catch (_: Throwable) {
            }
        }
    }

    fun blurAndHideIme() {
        // 收起 / 失焦前把还没上报的文本补发，别让语音听写内容跟着横条一起藏起来。
        flushPendingText(allowComposing = true)
        try {
            edit.clearFocus()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.hideSoftInputFromWindow(edit.windowToken, 0)
        } catch (_: Throwable) {
        }
    }

    /** 提交（输入法发送键 / 回车）：先把挂起的文本补发，Dart 再在最新文本后补换行。 */
    private fun submit() {
        flushPendingText(allowComposing = true)
        listener.onSubmit()
    }

    /** 窗口即将移除（隐藏 / 收起 / 服务停止）前，把还没上报的文本补发一次。 */
    fun flushPendingTextNow() {
        flushPendingText(allowComposing = true)
    }

    /** Dart 共享控制器 → 原生输入框：可见文本镜像。同文本跳过，避免回显。 */
    fun setExternalText(text: String, force: Boolean = false) {
        val clamped = if (text.length > MAX_VISIBLE) text.substring(0, MAX_VISIBLE) else text
        val currentEditable = edit.text
        val currentVisible = RtTextRules.visible(currentEditable?.toString() ?: "")
        if (!force && currentVisible == clamped) {
            // 文本本来就一致（Dart 已知这份内容）：同步记账，避免监控把它回声回去。
            lastNotifiedVisible = clamped
            return
        }
        settingText = true
        try {
            changeEditText(RtTextRules.VIRTUAL_CHAR + clamped)
            edit.setSelection((edit.text?.length ?: 0).coerceAtLeast(1))
            lastRaw = RtTextRules.VIRTUAL_CHAR + clamped
            lastVisible = clamped
            lastNotifiedVisible = clamped
            composingRunnable?.let { handler.removeCallbacks(it) }
            composingRunnable = null
        } finally {
            settingText = false
        }
    }

    fun playSyncFlash() {
        statusHandle.playFlash()
    }

    fun showNotice(text: String, error: Boolean) {
        noticeRunnable?.let { handler.removeCallbacks(it) }
        noticeView.text = text
        noticeView.setTextColor(if (error) palette.danger else palette.ink)
        noticeView.background = GradientDrawable().apply {
            cornerRadius = dpf(13f)
            setColor(palette.surfaceTop)
            setStroke(dp(1f).coerceAtLeast(1), if (error) palette.danger else palette.border)
        }
        noticeView.visibility = VISIBLE
        noticeShown = true
        requestLayout()
        val runnable = Runnable {
            noticeRunnable = null
            noticeView.visibility = GONE
            noticeShown = false
            requestLayout()
        }
        noticeRunnable = runnable
        handler.postDelayed(runnable, 2600)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        // 多行撑高 / 回落到单行 / 提示条出现消失：通知服务重新做底边与键盘避让。
        if (oldh > 0 && h != oldh) listener.onBarHeightChanged(h)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        attached = true
        monitorLastRaw = edit.text?.toString() ?: ""
        monitorIdleAt = android.os.SystemClock.uptimeMillis()
        handler.removeCallbacks(monitorRunnable)
        handler.postDelayed(monitorRunnable, MONITOR_INTERVAL_MS)
    }

    override fun onDetachedFromWindow() {
        attached = false
        handler.removeCallbacks(monitorRunnable)
        composingRunnable?.let { handler.removeCallbacks(it) }
        noticeRunnable?.let { handler.removeCallbacks(it) }
        composingRunnable = null
        noticeRunnable = null
        super.onDetachedFromWindow()
    }

    // ── 文本监听：虚拟字符 / composing / 空框退格 ─────────────────────────────

    private fun changeEditText(value: String) {
        val wasSetting = settingText
        settingText = true
        try {
            edit.setText(value)
        } finally {
            settingText = wasSetting
        }
    }

    /** 合成区（真实存在的非空 COMPOSING span）；无合成区 / 空合成区都返回 null。 */
    private fun composingSpan(s: Editable): IntArray? {
        val a = BaseInputConnection.getComposingSpanStart(s)
        val b = BaseInputConnection.getComposingSpanEnd(s)
        if (a < 0 || b < 0) return null
        val start = minOf(a, b).coerceIn(0, s.length)
        val end = maxOf(a, b).coerceIn(0, s.length)
        if (end <= start) return null
        return intArrayOf(start, end)
    }

    private fun isComposing(s: Editable): Boolean = composingSpan(s) != null

    /** 纯拼音拼写中间态（只有拉丁字母 / 分隔撇号）；其余（汉字 / 空格 / 标点 / 数字）视为已成形。 */
    private fun isPinyinLike(s: String): Boolean {
        if (s.isEmpty()) return true
        for (ch in s) {
            if (ch in 'a'..'z' || ch in 'A'..'Z' || ch == '\'') continue
            return false
        }
        return true
    }

    private fun visibleOffset(raw: String, offset: Int): Int {
        val end = offset.coerceIn(0, raw.length)
        var n = 0
        for (i in 0 until end) {
            if (raw[i] != '\u200B') n++
        }
        return n
    }

    private fun normalizeEditable(s: Editable) {
        val raw = s.toString()
        val visible = RtTextRules.visible(raw)
        val target = RtTextRules.VIRTUAL_CHAR + visible
        if (raw == target) return
        val sel = edit.selectionStart.coerceAtLeast(0)
        val nextSel = (1 + visibleOffset(raw, sel)).coerceIn(1, target.length)
        settingText = true
        try {
            s.replace(0, s.length, target)
            edit.setSelection(nextSel)
        } finally {
            settingText = false
        }
    }

    /**
     * 把 EditText 里「还没上报给 Dart」的可见文本补发出去（幂等，重复调用无副作用）。
     *
     * 任务 #46 第 3 轮根因：输入法自带语音听写时，识别文本往往整段待在合成区里，
     * 说完后输入法只清合成区（finishComposingText）、不改文本内容——Android 的
     * TextWatcher 只在文本内容变化时回调 afterTextChanged，清合成区不会触发它；
     * 旧的 1.5s 兜底又写了 `if (!isComposing) return`，把「合成已静默结束」的
     * 情况直接丢掉，于是长段语音文字一直停在输入框里、PC 端收不到，直到用户
     * 再敲一下键盘触发一次文本变化才整段补发。
     *
     * 现在统一按「最后已上报的可见文本 lastNotifiedVisible」对账：
     *   · 合成区消失（含静默结束）或本来就不在合成 → 文本有变化就立刻上报；
     *   · 仍在合成中且 [allowComposing] = true（看门狗 / 提交 / 收起）→ 合成区
     *     已是成形内容（非纯拼音），或合成区外已有新的已提交文本时上报；
     *     纯拼音中间态继续等，不把半截拼音推给电脑；
     *   · [allowComposing] = false（周期监控）只补发已确定提交的文本。
     */
    private fun flushPendingText(allowComposing: Boolean = true) {
        if (settingText) return
        val editable = edit.text ?: return
        val raw = editable.toString()
        val visible = RtTextRules.visible(raw)
        val span = composingSpan(editable)
        if (visible == lastNotifiedVisible) {
            return
        }
        if (span != null) {
            if (!allowComposing) return
            val composingText = raw.substring(span[0], span[1])
            val outsideRaw = raw.substring(0, span[0]) + raw.substring(span[1])
            val outside = RtTextRules.visible(outsideRaw)
            val composedLooksDone = !isPinyinLike(composingText)
            // 合成区里可能只剩拼音，但语音听写结果已被输入法提交到合成区之外。
            val outsideChanged = outside != lastNotifiedVisible
            if (!composedLooksDone && !outsideChanged) return
        }
        lastVisible = visible
        lastRaw = raw
        lastNotifiedVisible = visible
        listener.onTextChanged(visible)
    }

    private fun scheduleComposingCheck() {
        composingRunnable?.let { handler.removeCallbacks(it) }
        val runnable = object : Runnable {
            override fun run() {
                composingRunnable = null
                flushPendingText(allowComposing = true)
            }
        }
        composingRunnable = runnable
        handler.postDelayed(runnable, COMPOSING_FALLBACK_MS)
    }

    private fun attachWatcher() {
        edit.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable?) {
                if (settingText || s == null) return
                val composing = isComposing(s)
                val raw = s.toString()

                // 空框退格：上一帧恰好只有头虚拟字符、这一帧整个变空（且不在合成）
                if (!composing && lastVisible.isEmpty() && lastRaw == RtTextRules.VIRTUAL_CHAR && raw.isEmpty()) {
                    settingText = true
                    try {
                        s.replace(0, 0, RtTextRules.VIRTUAL_CHAR)
                        edit.setSelection(1)
                    } finally {
                        settingText = false
                    }
                    lastRaw = RtTextRules.VIRTUAL_CHAR
                    lastVisible = ""
                    lastNotifiedVisible = ""
                    listener.onEmptyBackspace()
                    return
                }

                if (!composing) normalizeEditable(s)
                val normalizedRaw = s.toString()
                val visible = RtTextRules.visible(normalizedRaw)
                val visibleChanged = visible != lastVisible
                lastRaw = normalizedRaw
                lastVisible = visible

                if (composing) {
                    if (visibleChanged) scheduleComposingCheck()
                    return
                }

                composingRunnable?.let { handler.removeCallbacks(it) }
                composingRunnable = null
                // 文本没变过（例如只是合成区静默清掉）：看门狗 / 监控已上报过就不重复发。
                if (visible != lastNotifiedVisible) {
                    lastNotifiedVisible = visible
                    listener.onTextChanged(visible)
                }
            }
        })
    }

    init {
        attachWatcher()
    }

    companion object {
        const val MAX_VISIBLE = 5000

        /** 合成区长时间不结束时兜底上报（语音听写常长期占着合成区）。 */
        const val COMPOSING_FALLBACK_MS = 1500L

        /** 周期对账监控间隔：捕捉「文本变了但 TextWatcher 没回调」的输入法行为。 */
        const val MONITOR_INTERVAL_MS = 400L
    }
}

/** 横条表面：实心渐变 + 发丝描边 + 顶边高光，28dp 圆角（也是圆形 56/2）。 */
private class RtSurfaceLayout(context: Context, private val palette: RtPalette) : LinearLayout(context) {
    private val density = resources.displayMetrics.density
    private fun dp(v: Float): Float = v * density
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1f)
        color = palette.border
    }
    private val highlight = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.2f)
        color = palette.highlight
        strokeCap = Paint.Cap.ROUND
    }
    private val rect = RectF()

    init {
        setWillNotDraw(false)
        elevation = dp(6f)
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                val r = dp(28f)
                outline.setRoundRect(0, 0, view.width, view.height, r)
            }
        }
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val r = dp(28f)
        rect.set(0f, 0f, w, h)
        fill.shader = LinearGradient(0f, 0f, 0f, h, palette.surfaceTop, palette.surfaceBottom, Shader.TileMode.CLAMP)
        canvas.drawRoundRect(rect, r, r, fill)
        rect.set(dp(0.5f), dp(0.5f), w - dp(0.5f), h - dp(0.5f))
        canvas.drawRoundRect(rect, r, r, stroke)
        // 顶边高光：只在顶部 48dp 高度内的一道细弧光
        val hiY = dp(1.6f)
        canvas.drawLine(dp(26f), hiY, w - dp(26f), hiY, highlight)
        super.onDraw(canvas)
    }
}

/** 横条左端的状态小圆环 + 拖动抓手。 */
private class RtStatusHandleView(
    context: Context,
    private val palette: RtPalette,
) : View(context) {
    private val density = resources.displayMetrics.density
    private fun dp(v: Float): Float = v * density
    private var state = RtOverlayState()
    private var e2eOk = false
    private var flash = 0f
    private var flashAnimator: ValueAnimator? = null
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(2f)
        strokeCap = Paint.Cap.ROUND
    }
    private val pulse = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.8f)
        strokeCap = Paint.Cap.ROUND
    }
    private val glyph = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.6f)
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

    fun setState(next: RtOverlayState, nextE2e: Boolean) {
        state = next
        e2eOk = nextE2e
        invalidate()
    }

    fun playFlash() {
        flashAnimator?.cancel()
        if (!animationsEnabled()) return
        flashAnimator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 650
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
        }.also { it.start() }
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

    override fun onDetachedFromWindow() {
        flashAnimator?.cancel()
        flashAnimator = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val cx = width / 2f
        val cy = height / 2f
        val r = dp(13f)
        fill.color = palette.surfaceTop
        canvas.drawCircle(cx, cy, r, fill)
        fill.color = palette.surfaceBottom
        canvas.save()
        canvas.clipRect(cx - r, cy, cx + r, cy + r)
        canvas.drawCircle(cx, cy, r, fill)
        canvas.restore()

        val ringColor = when {
            state.connected && state.awaitingAck -> palette.warning
            state.connected -> palette.accent
            state.connecting || state.reconnecting -> palette.warning
            else -> palette.danger
        }
        if (flash > 0f) {
            pulse.color = palette.accent
            pulse.alpha = ((1f - flash) * 140f).toInt().coerceIn(0, 255)
            canvas.drawCircle(cx, cy, r + dp(2f) + dp(5f) * flash, pulse)
        }
        ring.color = ringColor
        ring.alpha = if (state.connected && !state.awaitingAck) 255 else 220
        val inset = dp(1f)
        val spinning = state.connecting || state.reconnecting
        canvas.drawArc(cx - r + inset, cy - r + inset, cx + r - inset, cy + r - inset,
            if (spinning) -90f else -60f,
            if (spinning) 250f else if (state.connected) 360f else 300f,
            false, ring)

        if (flash > 0f) {
            glyph.color = palette.accent
            val p = Path().apply {
                moveTo(cx - dp(4.2f), cy + dp(0.2f))
                lineTo(cx - dp(1.1f), cy + dp(3.2f))
                lineTo(cx + dp(4.6f), cy - dp(3.2f))
            }
            canvas.drawPath(p, glyph)
        } else {
            glyph.color = when {
                state.connected && state.awaitingAck -> palette.warning
                state.connected -> palette.accent
                state.connecting || state.reconnecting -> palette.warning
                else -> palette.muted
            }
            val kw = dp(7f)
            val kh = dp(4.8f)
            canvas.drawRoundRect(cx - kw, cy - kh, cx + kw, cy + kh, dp(2.2f), dp(2.2f), glyph)
            canvas.drawLine(cx - dp(3.2f), cy + dp(2.2f), cx + dp(3.2f), cy + dp(2.2f), glyph)
            canvas.drawPoint(cx - dp(3.4f), cy - dp(1.8f), glyph)
            canvas.drawPoint(cx, cy - dp(1.8f), glyph)
            canvas.drawPoint(cx + dp(3.4f), cy - dp(1.8f), glyph)
        }
        if (state.connected && (!e2eOk || state.awaitingAck) && flash <= 0f) {
            dot.color = palette.surfaceTop
            canvas.drawCircle(cx + r * 0.72f, cy - r * 0.72f, dp(3.4f), dot)
            dot.color = palette.warning
            canvas.drawCircle(cx + r * 0.72f, cy - r * 0.72f, dp(2.2f), dot)
        }
    }
}

/** 横条右端的矢量小图标按钮（清空 / 收起 / 关闭）。 */
private class RtGlyphButton(
    context: Context,
    private val palette: RtPalette,
    private val kind: Kind,
) : View(context) {
    enum class Kind { CLEAR, COLLAPSE, CLOSE }

    private val density = resources.displayMetrics.density
    private fun dp(v: Float): Float = v * density
    private val glyph = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(1.8f)
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

    init {
        isClickable = true
        isFocusable = false
        setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.isPressed = true
                    true
                }
                MotionEvent.ACTION_UP -> {
                    v.isPressed = false
                    if (event.x >= 0 && event.y >= 0 && event.x <= v.width && event.y <= v.height) {
                        v.performClick()
                    }
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    v.isPressed = false
                    true
                }
                else -> false
            }
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val cx = width / 2f
        val cy = height / 2f
        if (isPressed) {
            bg.color = palette.pressed
            canvas.drawCircle(cx, cy, dp(16f), bg)
        }
        glyph.color = if (kind == Kind.CLOSE) palette.danger else palette.muted
        when (kind) {
            Kind.CLEAR -> {
                // 圆圈里的 ×
                canvas.drawCircle(cx, cy, dp(6.2f), glyph)
                canvas.drawLine(cx - dp(2.6f), cy - dp(2.6f), cx + dp(2.6f), cy + dp(2.6f), glyph)
                canvas.drawLine(cx + dp(2.6f), cy - dp(2.6f), cx - dp(2.6f), cy + dp(2.6f), glyph)
            }
            Kind.COLLAPSE -> {
                val p = Path().apply {
                    moveTo(cx - dp(5f), cy - dp(2f))
                    lineTo(cx, cy + dp(3.2f))
                    lineTo(cx + dp(5f), cy - dp(2f))
                }
                canvas.drawPath(p, glyph)
                canvas.drawLine(cx - dp(4.2f), cy - dp(5f), cx + dp(4.2f), cy - dp(5f), glyph)
            }
            Kind.CLOSE -> {
                canvas.drawLine(cx - dp(4.4f), cy - dp(4.4f), cx + dp(4.4f), cy + dp(4.4f), glyph)
                canvas.drawLine(cx + dp(4.4f), cy - dp(4.4f), cx - dp(4.4f), cy + dp(4.4f), glyph)
            }
        }
    }
}
