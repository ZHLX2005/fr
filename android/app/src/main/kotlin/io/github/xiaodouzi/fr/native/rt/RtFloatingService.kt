package io.github.xiaodouzi.fr.native.rt

import android.animation.ValueAnimator
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.graphics.Point
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.widget.Toast
import androidx.core.app.NotificationCompat
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 远程输入系统悬浮窗服务（圆环 ⇄ 横条输入框）。
 *
 * 设计参照 dsh-go 的 phone-overlay（docs/design/phone-overlay.md）：
 *   · 圆环：只报连接状态，贴边可拖、闲置变淡、点一下展开、长按关闭悬浮窗；
 *   · 横条：从圆环同一个圆角/表面长出来（窗口矩形 + 圆角 28 连续变形），
 *     展开后聚焦 EditText 拉起输入法；收回靠横条左端那颗状态图标——它既是
 *     拖动抓手也是开关，点一下缩回圆环（圆环点一下再展开），不再单独放一颗
 *     「收起」箭头按钮；点窗口外 / 按返回键不再自动收回（悬浮条是独立输入面，
 *     点别处不该把它收掉；展开/收回只由这颗图标控制）；
 *   · 同一份表面语言：实心渐变 + 发丝边 + 顶边高光 + 冷墨阴影。
 *
 * 生命周期（任务点名的易错点）：
 *   · 这是 specialUse 前台服务 + PARTIAL_WAKE_LOCK：App 退后台 / 锁屏后进程与
 *     Dart 的 WS 心跳继续跑；
 *   · 关闭悬浮窗（长按圆环 / 横条 × / 通知栏「关闭悬浮窗」）只移除窗口，服务
 *     与 Dart 会话保持（hideOverlayWindow），WS 不断；
 *   · 只有显式「断开连接」（通知栏动作 → Dart 调用 stopService）或宿主消失
 *     （onTaskRemoved / Activity 销毁）才真正收场。
 *
 * 本服务不做加密 / 不发网络：所有文本都经 MethodChannel 交给 Dart 的共享输入
 * 控制器（RtInputStore + RtTextSync），与页面输入框走同一条同步管线。
 */
class RtFloatingService : Service(), RtBarView.Listener {

    companion object {
        private const val TAG = "RtFloatingService"
        private const val CHANNEL_ID = "rt_floating_channel"
        private const val NOTIF_ID = 2101
        private const val WAKE_LOCK_TAG = "xiaodouzi:rt_floating"
        private const val PREFS = "rt_floating_prefs"
        private const val KEY_X = "x"
        private const val KEY_Y = "y"

        const val ACTION_SHOW = "io.github.xiaodouzi.fr.rt.ACTION_SHOW"
        const val ACTION_HIDE_OVERLAY = "io.github.xiaodouzi.fr.rt.ACTION_HIDE_OVERLAY"
        const val ACTION_DISCONNECT = "io.github.xiaodouzi.fr.rt.ACTION_DISCONNECT"
        const val ACTION_STOP = "io.github.xiaodouzi.fr.rt.ACTION_STOP"

        const val EXTRA_CONNECTED = "connected"
        const val EXTRA_E2E_OK = "e2eOk"
        const val EXTRA_CONNECTING = "connecting"
        const val EXTRA_TARGET_LABEL = "targetLabel"
        const val EXTRA_RECONNECTING = "reconnecting"
        const val EXTRA_AWAITING_ACK = "awaitingAck"
        const val EXTRA_TEXT = "text"

        private var instance: RtFloatingService? = null
        fun getInstance(): RtFloatingService? = instance

        /** 启动（或唤回）悬浮窗服务并显示圆环。 */
        fun show(context: Context, state: RtOverlayState, text: String): Boolean {
            if (!Settings.canDrawOverlays(context)) return false
            val app = context.applicationContext
            val intent = Intent(app, RtFloatingService::class.java).apply {
                action = ACTION_SHOW
                putExtra(EXTRA_CONNECTED, state.connected)
                putExtra(EXTRA_E2E_OK, state.e2eOk)
                putExtra(EXTRA_CONNECTING, state.connecting)
                putExtra(EXTRA_TARGET_LABEL, state.targetLabel)
                putExtra(EXTRA_RECONNECTING, state.reconnecting)
                putExtra(EXTRA_AWAITING_ACK, state.awaitingAck)
                putExtra(EXTRA_TEXT, text)
            }
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    app.startForegroundService(intent)
                } else {
                    app.startService(intent)
                }
                true
            } catch (e: Throwable) {
                Log.w(TAG, "启动悬浮窗服务失败: ${e.message}")
                false
            }
        }

        /** 只隐藏窗口（服务与连接保持）。 */
        fun hideWindow() {
            instance?.hideOverlayWindow()
        }

        /** 彻底停止（连接被显式断开时）。 */
        fun stop(context: Context) {
            instance?.shutdown()
            try {
                context.applicationContext.stopService(
                    Intent(context.applicationContext, RtFloatingService::class.java),
                )
            } catch (_: Throwable) {
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * 悬浮窗专用 WindowContext（见 [createOverlayContext]）：窗口与坐标都以
     * 整块物理屏幕为准，而不是本 App 被摆放的 Activity/Task 窗口。
     */
    private lateinit var overlayContext: Context
    private lateinit var windowManager: WindowManager
    private val palette get() = RtPalettes.of(overlayContext)

    /**
     * 屏幕旋转 / 折叠展开时 App 自身配置可能因固定朝向或兼容模式不跟着变，
     * 直接听 Display 尺寸变化来重排悬浮窗（整屏坐标以物理屏幕为准）。
     */
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
        override fun onDisplayChanged(displayId: Int) {
            if (displayId != Display.DEFAULT_DISPLAY) return
            mainHandler.post { relayoutForScreenChange() }
        }
    }

    private var ringView: RtRingView? = null
    private var ringParams: WindowManager.LayoutParams? = null
    private var barView: RtBarView? = null
    private var barParams: WindowManager.LayoutParams? = null

    private var state = RtOverlayState()
    private var text = ""
    private var expanded = false
    private var overlayShown = false
    private var foreground = false
    private var destroyed = false

    private var morphAnimator: ValueAnimator? = null
    private var snapAnimator: ValueAnimator? = null
    private var idleRunnable: Runnable? = null
    private var disconnectFallback: Runnable? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private var ballDockX = 0
    private var ballDockY = 0
    private var barBaseY = 0
    private var imeBottomPx = 0

    private val density get() = overlayContext.resources.displayMetrics.density
    private fun dp(v: Float): Int = (v * density + 0.5f).toInt()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        overlayContext = createOverlayContext()
        windowManager = overlayContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        try {
            (getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)
                ?.registerDisplayListener(displayListener, mainHandler)
        } catch (_: Throwable) {
        }
        createNotificationChannel()
    }

    /**
     * 悬浮窗用独立的 WindowContext（TYPE_APPLICATION_OVERLAY，默认屏幕），
     * 而不是 Service 自身的 context。
     *
     * 平板横屏上 App 可能被放在分屏 / 小窗 / 兼容模式里：此时 Service 自身
     * context 的 WindowManager.currentWindowMetrics 返回的是「本 App 窗口」
     * 那一块（常贴在左上角），拿它当屏幕尺寸夹紧坐标，悬浮窗就只能拖到左上角
     * 那一小块里。overlay WindowContext 挂在整块屏幕的悬浮窗显示区上，它的
     * 窗口坐标、maximumWindowMetrics 与资源密度都以整块物理屏幕为准。
     */
    private fun createOverlayContext(): Context {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                return createWindowContext(overlayType(), null)
            } catch (e: Throwable) {
                Log.w(TAG, "createWindowContext 失败，回退 display context: ${e.message}")
            }
        }
        val display = defaultDisplay()
        if (display != null) {
            try {
                @Suppress("DEPRECATION")
                return createDisplayContext(display)
            } catch (e: Throwable) {
                Log.w(TAG, "createDisplayContext 失败，回退 service context: ${e.message}")
            }
        }
        return this
    }

    private fun defaultDisplay(): Display? {
        val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        val fromManager = try {
            dm?.getDisplay(Display.DEFAULT_DISPLAY)
        } catch (_: Throwable) {
            null
        }
        if (fromManager != null) return fromManager
        return try {
            if (::windowManager.isInitialized) windowManager.defaultDisplay else null
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * 整块物理屏幕的坐标范围（px，随当前旋转方向）。优先 maximumWindowMetrics
     * （整屏最大可用范围，不受 App 小窗 / 分屏 / 兼容模式窗口边界限制）；
     * 老系统退回默认 Display.getRealSize。
     */
    private fun displayBounds(): Rect {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val bounds = windowManager.maximumWindowMetrics.bounds
                if (bounds.width() > 0 && bounds.height() > 0) return Rect(bounds)
            } catch (_: Throwable) {
            }
        }
        val display = defaultDisplay()
        if (display != null) {
            try {
                val size = Point()
                @Suppress("DEPRECATION")
                display.getRealSize(size)
                if (size.x > 0 && size.y > 0) return Rect(0, 0, size.x, size.y)
            } catch (_: Throwable) {
            }
        }
        return try {
            val size = Point()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealSize(size)
            Rect(0, 0, size.x, size.y)
        } catch (_: Throwable) {
            val dm = resources.displayMetrics
            Rect(0, 0, dm.widthPixels, dm.heightPixels)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            // 系统被杀死后重启服务：Dart 引擎已不在，复活一个无法同步的圆环毫无意义。
            shutdown()
            return START_NOT_STICKY
        }
        ensureForeground()
        when (intent.action) {
            ACTION_SHOW -> {
                state = RtOverlayState(
                    connected = intent.getBooleanExtra(EXTRA_CONNECTED, false),
                    e2eOk = intent.getBooleanExtra(EXTRA_E2E_OK, false),
                    connecting = intent.getBooleanExtra(EXTRA_CONNECTING, false),
                    targetLabel = intent.getStringExtra(EXTRA_TARGET_LABEL) ?: "电脑",
                    reconnecting = intent.getBooleanExtra(EXTRA_RECONNECTING, false),
                    awaitingAck = intent.getBooleanExtra(EXTRA_AWAITING_ACK, false),
                )
                text = intent.getStringExtra(EXTRA_TEXT) ?: text
                showOverlayIfNeeded()
            }
            ACTION_HIDE_OVERLAY -> hideOverlayWindow()
            ACTION_DISCONNECT -> {
                RtFloatingChannel.notifyDart("onNotificationDisconnect")
                // Dart 不在（引擎已销毁）时兜底收场，避免留下僵尸通知。
                disconnectFallback?.let { mainHandler.removeCallbacks(it) }
                val fallback = Runnable {
                    disconnectFallback = null
                    shutdown()
                }
                disconnectFallback = fallback
                mainHandler.postDelayed(fallback, 1500)
            }
            ACTION_STOP -> shutdown()
            else -> {
                // 未知动作：不保持空服务。
                shutdown()
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 最近任务划掉 App：Flutter 引擎随之销毁，Dart 会话不可能继续；
        // 诚实移除悬浮窗并停服务，不留死圆环。
        shutdown()
        super.onTaskRemoved(rootIntent)
    }

    /** 宿主 Activity 销毁（finish / 返回退出 App）时由 MainActivity 调用。 */
    fun onHostDestroyed() {
        shutdown()
    }

    override fun onDestroy() {
        try {
            (getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)
                ?.unregisterDisplayListener(displayListener)
        } catch (_: Throwable) {
        }
        cancelTimersAndAnimators()
        removeRingWindow()
        removeBarWindow()
        releaseWakeLock()
        try {
            if (foreground) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
            }
        } catch (_: Throwable) {
        }
        foreground = false
        if (!destroyed) {
            // 被系统 / 外部 stopService 停掉：通知 Dart 清状态。
            RtFloatingChannel.notifyDart("onServiceStopped")
        }
        destroyed = true
        instance = null
        super.onDestroy()
    }

    // ── 前台服务 / 通知 / 唤醒锁 ──────────────────────────────────────────────

    private fun ensureForeground() {
        if (foreground) return
        try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIF_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(NOTIF_ID, notification)
            }
            foreground = true
        } catch (e: Throwable) {
            Log.w(TAG, "进入前台服务失败: ${e.message}")
            try {
                // 兜底：不带类型的旧入口（manifest 声明了 specialUse，部分 ROM 仍走这条）。
                startForeground(NOTIF_ID, buildNotification())
                foreground = true
            } catch (_: Throwable) {
            }
        }
        acquireWakeLock()
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Throwable) {
            Log.w(TAG, "获取悬浮窗唤醒锁失败: ${e.message}")
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        }
        wakeLock = null
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "远程输入悬浮窗",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setShowBadge(false)
            description = "远程输入悬浮窗运行中 · 保持与电脑的连接"
        }
        nm.createNotificationChannel(channel)
    }

    private fun piFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

    private fun buildNotification(): Notification {
        val status = when {
            state.reconnecting -> "连接断开，正在重连 ${state.targetLabel}…"
            state.connected && state.awaitingAck ->
                "已连接 ${state.targetLabel} · 电脑端暂未确认（网络或电脑端可能卡顿）"
            state.connected && overlayShown -> "已连接 ${state.targetLabel} · 悬浮窗运行中"
            state.connected -> "已连接 ${state.targetLabel} · 悬浮窗已关闭（连接保持）"
            overlayShown -> "未连接电脑"
            else -> "悬浮窗已关闭（连接保持）"
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("远程输入")
            .setContentText(status)
            .setSmallIcon(android.R.drawable.ic_menu_edit)
            .setOngoing(true)
            .setShowWhen(false)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)

        packageManager.getLaunchIntentForPackage(packageName)?.let { launch ->
            val contentIntent = PendingIntent.getActivity(this, 0, launch, piFlags())
            builder.setContentIntent(contentIntent)
        }

        if (overlayShown) {
            val hideIntent = Intent(this, RtFloatingService::class.java).apply {
                action = ACTION_HIDE_OVERLAY
            }
            val hidePi = PendingIntent.getService(this, 1, hideIntent, piFlags())
            builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "关闭悬浮窗", hidePi)
        }
        val disconnectIntent = Intent(this, RtFloatingService::class.java).apply {
            action = ACTION_DISCONNECT
        }
        val disconnectPi = PendingIntent.getService(this, 2, disconnectIntent, piFlags())
        builder.addAction(android.R.drawable.ic_menu_delete, "断开连接", disconnectPi)
        return builder.build()
    }

    private fun notifyNotification() {
        if (!foreground) return
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.notify(NOTIF_ID, buildNotification())
        } catch (_: Throwable) {
        }
    }

    // ── 屏幕与坐标 ────────────────────────────────────────────────────────────

    private data class ScreenMetrics(
        val width: Int,
        val height: Int,
        val topInset: Int,
        val bottomInset: Int,
    )

    private fun screenMetrics(): ScreenMetrics {
        // 用整块物理屏幕的 bounds，而不是 Service 自身 context 的
        // currentWindowMetrics（平板分屏 / 小窗 / 兼容模式下那只是 App 窗口
        // 所在的左上角一小块，会把悬浮窗拖拽夹死在那里）。
        val bounds = displayBounds()
        val res = overlayContext.resources
        val topRes = res.getIdentifier("status_bar_height", "dimen", "android")
        val top = if (topRes > 0) res.getDimensionPixelSize(topRes) else dp(24f)
        val navRes = res.getIdentifier("navigation_bar_height", "dimen", "android")
        val bottom = if (navRes > 0) res.getDimensionPixelSize(navRes) else 0
        return ScreenMetrics(bounds.width(), bounds.height(), top, bottom)
    }

    private fun overlayType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

    private fun clampBallX(x: Int, screenW: Int, windowSize: Int): Int {
        val margin = dp(RtGeometry.BALL_EDGE_WINDOW_MARGIN_DP.toFloat())
        return RtGeometry.clamp(x, margin, screenW - windowSize - margin)
    }

    private fun clampBallY(y: Int, metrics: ScreenMetrics, windowSize: Int): Int {
        val lo = metrics.topInset + dp(RtGeometry.TOP_GAP_DP.toFloat())
        val hi = metrics.height - metrics.bottomInset - windowSize
        return RtGeometry.clamp(y, lo, hi)
    }

    private fun loadBallPosition(): Pair<Int, Int> {
        val metrics = screenMetrics()
        val windowSize = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val defaultX = clampBallX(metrics.width - windowSize - dp(RtGeometry.BALL_EDGE_WINDOW_MARGIN_DP.toFloat()), metrics.width, windowSize)
        val defaultY = clampBallY((metrics.height * 0.32f).roundToInt(), metrics, windowSize)
        if (!prefs.contains(KEY_X) || !prefs.contains(KEY_Y)) return defaultX to defaultY
        val x = clampBallX(prefs.getInt(KEY_X, defaultX), metrics.width, windowSize)
        val y = clampBallY(prefs.getInt(KEY_Y, defaultY), metrics, windowSize)
        return x to y
    }

    private fun saveBallPosition(x: Int, y: Int) {
        ballDockX = x
        ballDockY = y
        try {
            getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putInt(KEY_X, x)
                .putInt(KEY_Y, y)
                .apply()
        } catch (_: Throwable) {
        }
    }

    // ── 显示 / 隐藏 / 变形 ────────────────────────────────────────────────────

    private fun showOverlayIfNeeded() {
        if (destroyed) return
        if (ringView != null || barView != null) {
            // 服务已在跑、窗口在显示：只刷新状态。
            ringView?.setState(state)
            barView?.setState(state, state.e2eOk)
            notifyNotification()
            return
        }
        if (!Settings.canDrawOverlays(this)) {
            Log.w(TAG, "无悬浮窗权限，放弃显示")
            shutdown()
            return
        }
        expanded = false
        val (x, y) = loadBallPosition()
        ballDockX = x
        ballDockY = y
        addRingWindow(x, y)
    }

    private fun addRingWindow(x: Int, y: Int) {
        val windowSize = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
        val metrics = screenMetrics()
        val params = WindowManager.LayoutParams(
            windowSize,
            windowSize,
            overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            this.x = clampBallX(x, metrics.width, windowSize)
            this.y = clampBallY(y, metrics, windowSize)
        }
        val view = RtRingView(overlayContext, palette).apply {
            setState(state)
            alpha = 1f
        }
        bindRingTouch(view)
        try {
            windowManager.addView(view, params)
        } catch (e: Throwable) {
            Log.w(TAG, "add ring window failed: ${e.message}")
            return
        }
        ringView = view
        ringParams = params
        overlayShown = true
        scheduleIdleDim()
        notifyNotification()
        RtFloatingChannel.notifyDart("onOverlayExpanded", mapOf("expanded" to false))
    }

    private fun removeRingWindow() {
        ringView?.let {
            try {
                windowManager.removeView(it)
            } catch (_: Throwable) {
            }
        }
        ringView = null
        ringParams = null
    }

    private fun removeBarWindow() {
        // 窗口移除前兜底补发一次尚未上报的文本（语音听写卡在输入框里的情况）。
        barView?.flushPendingTextNow()
        barView?.let {
            try {
                windowManager.removeView(it)
            } catch (_: Throwable) {
            }
        }
        barView = null
        barParams = null
    }

    /** 圆环手势：拖动跟手、松手吸边；点按展开；长按关闭悬浮窗（保持连接）。 */
    private fun bindRingTouch(view: RtRingView) {
        val touchSlop = dp(8f).coerceAtLeast(8)
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0
        var startY = 0
        var dragging = false
        var longPressed = false
        var longPressRunnable: Runnable? = null

        view.setOnTouchListener { v, event ->
            val params = ringParams ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    cancelIdleDim()
                    v.animate().cancel()
                    v.alpha = 1f
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startY = params.y
                    dragging = false
                    longPressed = false
                    longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                    val runnable = object : Runnable {
                        override fun run() {
                            longPressRunnable = null
                            if (!dragging && !longPressed) {
                                longPressed = true
                                v.performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
                                hideOverlayWindow()
                            }
                        }
                    }
                    longPressRunnable = runnable
                    mainHandler.postDelayed(runnable, 650)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        dragging = true
                        longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                        longPressRunnable = null
                    }
                    if (dragging) {
                        val metrics = screenMetrics()
                        val windowSize = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
                        params.x = RtGeometry.clamp(
                            startX + dx.roundToInt(),
                            0,
                            (metrics.width - windowSize).coerceAtLeast(0),
                        )
                        params.y = RtGeometry.clamp(
                            startY + dy.roundToInt(),
                            metrics.topInset,
                            (metrics.height - metrics.bottomInset - windowSize).coerceAtLeast(metrics.topInset),
                        )
                        try {
                            windowManager.updateViewLayout(v, params)
                        } catch (_: Throwable) {
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    longPressRunnable?.let { mainHandler.removeCallbacks(it) }
                    longPressRunnable = null
                    if (longPressed) return@setOnTouchListener true
                    if (dragging) {
                        val metrics = screenMetrics()
                        val windowSize = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
                        val margin = dp(RtGeometry.BALL_EDGE_WINDOW_MARGIN_DP.toFloat())
                        val leftX = margin
                        val rightX = (metrics.width - windowSize - margin).coerceAtLeast(leftX)
                        val centerX = params.x + windowSize / 2f
                        val targetX = if (centerX < metrics.width / 2f) leftX else rightX
                        val targetY = clampBallY(params.y, metrics, windowSize)
                        snapRingTo(params, targetX, targetY)
                    } else if (event.actionMasked == MotionEvent.ACTION_UP) {
                        expand()
                    } else {
                        scheduleIdleDim()
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun snapRingTo(params: WindowManager.LayoutParams, targetX: Int, targetY: Int) {
        snapAnimator?.cancel()
        val view = ringView ?: return
        val fromX = params.x
        val fromY = params.y
        if (fromX == targetX && fromY == targetY) {
            saveBallPosition(targetX, targetY)
            scheduleIdleDim()
            return
        }
        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 260
            interpolator = DecelerateInterpolator(1.4f)
            addUpdateListener {
                val f = it.animatedValue as Float
                params.x = RtGeometry.lerp(fromX, targetX, f)
                params.y = RtGeometry.lerp(fromY, targetY, f)
                try {
                    windowManager.updateViewLayout(view, params)
                } catch (_: Throwable) {
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    snapAnimator = null
                    saveBallPosition(targetX, targetY)
                    scheduleIdleDim()
                }
            })
        }
        snapAnimator = animator
        animator.start()
    }

    private fun scheduleIdleDim() {
        cancelIdleDim()
        val runnable = Runnable {
            idleRunnable = null
            if (ringView != null && !expanded) {
                ringView?.animate()?.alpha(0.72f)?.setDuration(350)?.start()
            }
        }
        idleRunnable = runnable
        mainHandler.postDelayed(runnable, 4000)
    }

    private fun cancelIdleDim() {
        idleRunnable?.let { mainHandler.removeCallbacks(it) }
        idleRunnable = null
    }

    /** 圆环 → 横条：同一圆角/表面从 56 圆长成胶囊，内容后 60% 淡入。 */
    private fun expand() {
        if (expanded || destroyed) return
        val ring = ringView ?: return
        val rp = ringParams ?: return
        cancelIdleDim()
        morphAnimator?.cancel()
        morphAnimator = null

        val metrics = screenMetrics()
        val ballWindow = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
        val ballPad = dp(RtGeometry.BALL_PAD_DP.toFloat())
        val visual = dp(RtGeometry.BALL_VISUAL_DP.toFloat())
        val barHeight = dp(RtGeometry.BAR_HEIGHT_DP.toFloat())
        val sideMargin = dp(RtGeometry.BAR_SIDE_MARGIN_DP.toFloat())
        val targetW = RtGeometry.barWidth(metrics.width, sideMargin, dp(RtGeometry.BAR_MAX_WIDTH_DP.toFloat()))

        val startX = rp.x + ballPad
        val startY = rp.y + ballPad
        val startCenterX = rp.x + ballWindow / 2f
        val targetX = RtGeometry.clamp(
            (startCenterX - targetW / 2f).roundToInt(),
            sideMargin,
            (metrics.width - targetW - sideMargin).coerceAtLeast(sideMargin),
        )
        val targetY = RtGeometry.clamp(
            startY,
            metrics.topInset + dp(RtGeometry.TOP_GAP_DP.toFloat()),
            (metrics.height - metrics.bottomInset - barHeight).coerceAtLeast(metrics.topInset),
        )

        val bar = RtBarView(overlayContext, palette, text, state.e2eOk, state, this).apply {
            setContentVisible(false, animate = false)
        }
        val params = WindowManager.LayoutParams(
            visual,
            visual,
            overlayType(),
            // 不挂 FLAG_WATCH_OUTSIDE_TOUCH：点窗口外（含输入法按键区域）不再
            // 收到 ACTION_OUTSIDE 自动收回横条，收起只由横条「收起」按钮触发；
            // FLAG_NOT_TOUCH_MODAL 保证窗口外的触摸仍正常落到下层/输入法。
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = startX
            y = startY
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
        }

        try {
            windowManager.addView(bar, params)
        } catch (e: Throwable) {
            Log.w(TAG, "add bar window failed: ${e.message}")
            return
        }
        barView = bar
        barParams = params
        expanded = true
        overlayShown = true
        barBaseY = targetY
        imeBottomPx = 0
        bindBarDragHandle(bar)

        cancelIdleDim()
        ring.animate().cancel()
        removeRingWindow()
        notifyNotification()
        RtFloatingChannel.notifyDart("onOverlayExpanded", mapOf("expanded" to true))

        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 280
            interpolator = DecelerateInterpolator(1.6f)
            addUpdateListener {
                if (destroyed || barView !== bar) return@addUpdateListener
                val f = it.animatedValue as Float
                params.width = RtGeometry.lerp(visual, targetW, f)
                params.height = RtGeometry.lerp(visual, barHeight, f)
                params.x = RtGeometry.lerp(startX, targetX, f)
                params.y = RtGeometry.lerp(startY, targetY, f)
                if (f >= 0.35f) bar.setContentVisible(true, animate = false)
                try {
                    windowManager.updateViewLayout(bar, params)
                } catch (_: Throwable) {
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    morphAnimator = null
                    if (destroyed || barView !== bar || !expanded) return
                    // 收尾改 WRAP_CONTENT：提示条出现时窗口能自己长高。
                    params.width = targetW
                    params.height = WindowManager.LayoutParams.WRAP_CONTENT
                    params.x = targetX
                    params.y = targetY
                    try {
                        windowManager.updateViewLayout(bar, params)
                    } catch (_: Throwable) {
                    }
                    bar.setContentVisible(true, animate = true)
                    bar.focusInput()
                }
            })
        }
        morphAnimator = animator
        animator.start()
    }

    /** 横条 → 圆环：缩回当前横条中心最近的一侧并贴边停靠。 */
    private fun collapse() {
        if (!expanded || destroyed) return
        val bar = barView ?: return
        val params = barParams ?: return
        morphAnimator?.cancel()
        morphAnimator = null
        expanded = false
        imeBottomPx = 0
        bar.blurAndHideIme()
        bar.setContentVisible(false, animate = true)
        RtFloatingChannel.notifyDart("onOverlayExpanded", mapOf("expanded" to false))

        val metrics = screenMetrics()
        val ballWindow = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
        val ballPad = dp(RtGeometry.BALL_PAD_DP.toFloat())
        val visual = dp(RtGeometry.BALL_VISUAL_DP.toFloat())
        val margin = dp(RtGeometry.BALL_EDGE_WINDOW_MARGIN_DP.toFloat())
        val leftX = margin
        val rightX = (metrics.width - ballWindow - margin).coerceAtLeast(leftX)

        val barW = bar.width.coerceAtLeast(visual)
        val barH = bar.height.coerceAtLeast(visual)
        val fromX = params.x
        val fromY = params.y
        val centerX = fromX + barW / 2f
        val centerY = fromY + barH / 2f
        val targetBallWindowX = if (centerX < metrics.width / 2f) leftX else rightX
        val targetBallWindowY = clampBallY((centerY - ballWindow / 2f).roundToInt(), metrics, ballWindow)
        val targetX = targetBallWindowX + ballPad
        val targetY = targetBallWindowY + ballPad

        // 动画期间窗口必须是固定尺寸（即使收尾前是 WRAP_CONTENT）。
        params.width = barW
        params.height = barH
        try {
            windowManager.updateViewLayout(bar, params)
        } catch (_: Throwable) {
        }

        val animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 260
            interpolator = DecelerateInterpolator(1.6f)
            addUpdateListener {
                if (destroyed || barView !== bar) return@addUpdateListener
                val f = it.animatedValue as Float
                val w = maxOf(RtGeometry.lerp(barW, visual, f), visual)
                val h = maxOf(RtGeometry.lerp(barH, visual, f), visual)
                params.width = w
                params.height = h
                params.x = RtGeometry.lerp(fromX, targetX, f)
                params.y = RtGeometry.lerp(fromY, targetY, f)
                try {
                    windowManager.updateViewLayout(bar, params)
                } catch (_: Throwable) {
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    morphAnimator = null
                    if (destroyed || barView !== bar) return
                    removeBarWindow()
                    addRingWindow(targetBallWindowX, targetBallWindowY)
                    saveBallPosition(targetBallWindowX, targetBallWindowY)
                    if (state.connected) notifyNotification()
                }
            })
        }
        morphAnimator = animator
        animator.start()
    }

    /**
     * 横条左侧那颗状态图标：拖动 = 移动整条；点按 = 收回圆环（第 4 轮反馈：
     * 不再单独放一颗「收起」箭头，展开 / 收回就用这颗图标本身），未连接时
     * 点按同时发一次手动重连。
     */
    private fun bindBarDragHandle(bar: RtBarView) {
        val handle = bar.dragHandle
        val touchSlop = dp(6f).coerceAtLeast(6)
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0
        var startBaseY = 0
        var dragging = false
        // 点按走 performClick：无障碍（TalkBack 点击动作）与触摸是同一条路径。
        // 这颗图标在任何状态下都是「展开 / 收回」开关：点了就收回圆环；未连接
        // 时顺带发一次手动重连（收回不影响重连，圆环会继续显示重连状态）。
        handle.setOnClickListener {
            if (!bar.connected) RtFloatingChannel.notifyDart("onOverlayReconnect")
            collapse()
        }
        handle.setOnTouchListener { v, event ->
            val params = barParams ?: return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startBaseY = barBaseY
                    dragging = false
                    v.isPressed = true
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!dragging && (abs(dx) > touchSlop || abs(dy) > touchSlop)) {
                        dragging = true
                        // 一旦拖动就取消按下态：松手不该被当成一次点按（收回）。
                        v.isPressed = false
                    }
                    if (dragging) {
                        val metrics = screenMetrics()
                        val barW = bar.width.coerceAtLeast(dp(RtGeometry.BALL_VISUAL_DP.toFloat()))
                        params.x = RtGeometry.clamp(
                            startX + dx.roundToInt(),
                            0,
                            (metrics.width - barW).coerceAtLeast(0),
                        )
                        barBaseY = clampBarBaseY(startBaseY + dy.roundToInt(), metrics, bar)
                        applyImeLift(updateLayout = false)
                        try {
                            windowManager.updateViewLayout(bar, params)
                        } catch (_: Throwable) {
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.isPressed = false
                    if (dragging) {
                        dragging = false
                        applyImeLift(updateLayout = true)
                    } else if (event.actionMasked == MotionEvent.ACTION_UP) {
                        v.performClick()
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun clampBarBaseY(y: Int, metrics: ScreenMetrics, bar: RtBarView): Int {
        val barH = bar.height.coerceAtLeast(dp(RtGeometry.BAR_HEIGHT_DP.toFloat()))
        val lo = metrics.topInset + dp(RtGeometry.TOP_GAP_DP.toFloat())
        val hi = metrics.height - metrics.bottomInset - barH
        return RtGeometry.clamp(y, lo, hi)
    }

    /** 输入法弹出时把横条抬到键盘上方（按 insets 的 IME 高度，不整屏 pan）。 */
    private fun applyImeLift(updateLayout: Boolean = true) {
        val bar = barView ?: return
        val params = barParams ?: return
        val metrics = screenMetrics()
        val barH = bar.height.coerceAtLeast(dp(RtGeometry.BAR_HEIGHT_DP.toFloat()))
        val lo = metrics.topInset + dp(RtGeometry.TOP_GAP_DP.toFloat())
        val base = clampBarBaseY(barBaseY, metrics, bar)
        var targetY = base
        if (imeBottomPx > 0) {
            val keyboardTop = metrics.height - imeBottomPx
            val maxY = keyboardTop - dp(8f) - barH
            targetY = min(base, maxY)
        }
        targetY = RtGeometry.clamp(targetY, lo, (metrics.height - metrics.bottomInset - barH).coerceAtLeast(lo))
        if (params.y != targetY) {
            params.y = targetY
            if (updateLayout) {
                try {
                    windowManager.updateViewLayout(bar, params)
                } catch (_: Throwable) {
                }
            }
        }
    }

    private fun hideOverlayWindow() {
        if (!overlayShown && ringView == null && barView == null) return
        morphAnimator?.cancel()
        morphAnimator = null
        snapAnimator?.cancel()
        snapAnimator = null
        cancelIdleDim()
        removeRingWindow()
        removeBarWindow()
        expanded = false
        overlayShown = false
        imeBottomPx = 0
        notifyNotification()
        // 只关窗口：服务继续前台保活，Dart 会话与 WS 不断。
        RtFloatingChannel.notifyDart("onOverlayHidden")
    }

    private fun shutdown() {
        if (destroyed) return
        destroyed = true
        cancelTimersAndAnimators()
        removeRingWindow()
        removeBarWindow()
        overlayShown = false
        expanded = false
        releaseWakeLock()
        try {
            if (foreground) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
            }
        } catch (_: Throwable) {
        }
        foreground = false
        stopSelf()
    }

    private fun cancelTimersAndAnimators() {
        morphAnimator?.cancel()
        morphAnimator = null
        snapAnimator?.cancel()
        snapAnimator = null
        cancelIdleDim()
        disconnectFallback?.let { mainHandler.removeCallbacks(it) }
        disconnectFallback = null
        mainHandler.removeCallbacksAndMessages(null)
    }

    // ── Dart → Native ───────────────────────────────────────────────────────

    fun updateState(next: RtOverlayState) {
        state = next
        ringView?.setState(next)
        barView?.setState(next, next.e2eOk)
        notifyNotification()
    }

    fun updateText(next: String) {
        text = next
        barView?.setExternalText(next)
    }

    fun flashSynced() {
        ringView?.playSyncFlash()
        barView?.playSyncFlash()
    }

    fun showNotice(message: String, error: Boolean) {
        val bar = barView
        if (bar != null) {
            bar.showNotice(message, error)
        } else {
            try {
                Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
            } catch (_: Throwable) {
            }
        }
    }

    fun isOverlayVisible(): Boolean = ringView != null || barView != null

    // ── RtBarView.Listener ───────────────────────────────────────────────────

    override fun onTextChanged(text: String) {
        this.text = text
        RtFloatingChannel.notifyDart("onOverlayText", mapOf("text" to text))
    }

    override fun onEmptyBackspace() {
        RtFloatingChannel.notifyDart("onOverlayEmptyBackspace")
    }

    override fun onSubmit() {
        RtFloatingChannel.notifyDart("onOverlaySubmit")
    }

    override fun onClear() {
        RtFloatingChannel.notifyDart("onOverlayClear")
    }

    override fun onClose() {
        hideOverlayWindow()
    }

    override fun onReconnect() {
        RtFloatingChannel.notifyDart("onOverlayReconnect")
    }

    override fun onIme(imeBottomPx: Int, visible: Boolean) {
        this.imeBottomPx = if (visible) imeBottomPx else 0
        applyImeLift()
    }

    /**
     * 横条随输入行数长高（最多 3 行）或回落到单行：重新按新高度做底边 / 键盘
     * 避让，并显式刷新一次窗口布局，让 WRAP_CONTENT 窗口立即跟着缩放。
     * 放到 post 里做，避免在视图 layout 过程中重入 updateViewLayout。
     */
    override fun onBarHeightChanged(heightPx: Int) {
        if (!expanded) return
        val bar = barView ?: return
        mainHandler.post {
            if (destroyed || !expanded || barView !== bar) return@post
            val params = barParams ?: return@post
            val metrics = screenMetrics()
            barBaseY = clampBarBaseY(barBaseY, metrics, bar)
            applyImeLift(updateLayout = false)
            try {
                windowManager.updateViewLayout(bar, params)
            } catch (_: Throwable) {
            }
        }
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        mainHandler.post { relayoutForScreenChange() }
    }

    /**
     * 屏幕尺寸 / 方向变化后把悬浮窗重新夹回整屏范围（圆环吸边位置、横条
     * 横向位置与键盘避让）。onConfigurationChanged 与 DisplayListener 共用。
     */
    private fun relayoutForScreenChange() {
        if (destroyed) return
        val metrics = screenMetrics()
        ringView?.let { ring ->
            ringParams?.let { p ->
                val windowSize = dp(RtGeometry.BALL_WINDOW_DP.toFloat())
                p.x = clampBallX(p.x, metrics.width, windowSize)
                p.y = clampBallY(p.y, metrics, windowSize)
                try {
                    windowManager.updateViewLayout(ring, p)
                } catch (_: Throwable) {
                }
                saveBallPosition(p.x, p.y)
            }
        }
        barView?.let { bar ->
            barParams?.let { p ->
                barBaseY = clampBarBaseY(barBaseY, metrics, bar)
                p.x = RtGeometry.clamp(p.x, 0, (metrics.width - bar.width).coerceAtLeast(0))
                applyImeLift(updateLayout = true)
            }
        }
    }
}
