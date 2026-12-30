package io.github.xiaodouzi.fr

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.github.xiaodouzi.fr.native.clock.ClockChannel
import io.github.xiaodouzi.fr.native.crash.CrashLogChannel
import io.github.xiaodouzi.fr.native.crash.CrashLogHandler
import io.github.xiaodouzi.fr.native.overlay.FloatingChannel
import io.github.xiaodouzi.fr.native.overlay.FloatingWindowManager
import io.github.xiaodouzi.fr.native.pigment.PigmentFloatingManager
import io.github.xiaodouzi.fr.native.realtime.RealtimeAudioChannel
import io.github.xiaodouzi.fr.native.rt.RtFloatingChannel
import io.github.xiaodouzi.fr.native.rt.RtFloatingService
import io.github.xiaodouzi.fr.native.system.SystemChannel
import io.github.xiaodouzi.fr.native.novel.NovelVolumeKeyChannel
import io.github.xiaodouzi.fr.native.volume.VolumeChannel
import io.github.xiaodouzi.fr.native.widget.WidgetChannel

class MainActivity : FlutterActivity() {
    private companion object {
        /** shared_preferences 插件的 Android legacy 后端固定用这个文件名。 */
        const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"

        /** ThemeNotifier 的落盘键，插件会加 `flutter.` 前缀。 */
        const val FLUTTER_THEME_KEY = "flutter.app_theme_mode"
    }

    private lateinit var widgetChannel: WidgetChannel
    private lateinit var clockChannel: ClockChannel
    private lateinit var systemChannel: SystemChannel
    private lateinit var floatingChannel: FloatingChannel
    private lateinit var volumeChannel: VolumeChannel
    private lateinit var novelVolumeKeyChannel: NovelVolumeKeyChannel
    private lateinit var realtimeAudioChannel: RealtimeAudioChannel
    private lateinit var rtFloatingChannel: RtFloatingChannel

    private var mediaProjectionManager: MediaProjectionManager? = null
    private var regionCaptureReceiver: BroadcastReceiver? = null
    private var aiQuestionReceiver: BroadcastReceiver? = null
    private val OVERLAY_SCREEN_CAPTURE_REQUEST_CODE = 1001
    private val PIGMENT_SCREEN_CAPTURE_REQUEST_CODE = 1002
    private var pendingPermissionService: String? = null

    // 冷启动深链是否已兜底处理过。
    // 避免 widget 打开页面后页面被重复 push 导致返回手势多重折叠 / 页面堆叠：
    // - warm start：深链由 onNewIntent 处理（每次 widget 点击回调一次）
    // - cold start：onNewIntent 不回调，深链只能在首次 onResume 兜底一次
    // - 普通前后台切换：不得重复处理，杜绝每次回到前台都再 push 一层
    private var hasHandledInitialIntent = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // ★ 必须在 super.onCreate 之后设置：
        //   FlutterActivity.onCreate 第一行会 switchLaunchThemeForNormalTheme()，
        //   把 manifest 的 LaunchTheme 换成 NormalTheme，onCreate 之前 setTheme 会被覆盖。
        //   这里直接换 window 背景 drawable，绕开 theme 切换，效果等价且更可控。
        applyThemedSplash()
    }

    /**
     * 按用户在上次会话里选中的主题，把启动窗口的背景与系统栏一起换成该主题配色。
     *
     * 为什么能读到：主题持久化在 shared_preferences 的 legacy 后端，落盘位置是
     * `shared_prefs/FlutterSharedPreferences.xml`，键名带 `flutter.` 前缀。
     * SharedPreferencesAsync（DataStore 后端）不适用，本工程 TopicNotifier 用的是
     * `SharedPreferences.getInstance()`，故可直接读。
     * 读不到（首启 / 插件将来换后端 / IO 异常）时保持 manifest 的中性色，不影响启动。
     *
     * ★ 系统栏必须一起换：
     *   平台主题的 statusBarColor 默认取 colorPrimaryDark（#AAAAAA 一类灰），
     *   不显式给色的话启动时状态栏是一条灰带，用户看到的「开屏没有全屏」就是它。
     *   这里取与该主题 surface 完全相同的值，状态栏、导航栏与窗口底连成一片。
     *
     * 局限：Android 12+ 的系统启动页（SplashScreen API）由系统进程在应用进程启动前
     * 绘制，读不到应用数据，因此仍走 values-v31 的中性底 + 中性系统栏；本方法在这段
     * 之后生效。
     */
    private fun applyThemedSplash() {
        val mode = readThemeMode()

        try {
            window?.setBackgroundDrawable(getDrawable(themedSplashDrawableRes(mode)))
        } catch (e: Throwable) {
            android.util.Log.w("MainActivity", "设置启动背景失败: ${e.message}")
        }

        try {
            val surface = getColor(surfaceColorRes(mode))
            window?.statusBarColor = surface
            window?.navigationBarColor = surface
            setLightSystemBars(isLightColor(surface))
        } catch (e: Throwable) {
            android.util.Log.w("MainActivity", "设置系统栏配色失败: ${e.message}")
        }
    }

    private fun readThemeMode(): String? = try {
        getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            .getString(FLUTTER_THEME_KEY, null)
    } catch (e: Throwable) {
        android.util.Log.w("MainActivity", "读取主题失败，沿用中性启动配色: ${e.message}")
        null
    }

    private fun themedSplashDrawableRes(mode: String?): Int = when (mode) {
        "rose" -> R.drawable.splash_bg_rose
        "lemon" -> R.drawable.splash_bg_lemon
        "cobalt" -> R.drawable.splash_bg_cobalt
        "ink" -> R.drawable.splash_bg_ink
        "purple" -> R.drawable.splash_bg_purple
        "dark" -> R.drawable.splash_bg_dark
        // "zen" 或首次启动（尚未写入偏好）：ThemeNotifier 的默认值就是 zen
        else -> R.drawable.splash_bg_zen
    }

    /** 与 themedSplashDrawableRes 一一对应：同一主题的 surface 纯色。 */
    private fun surfaceColorRes(mode: String?): Int = when (mode) {
        "rose" -> R.color.splash_bg_rose
        "lemon" -> R.color.splash_bg_lemon
        "cobalt" -> R.color.splash_bg_cobalt
        "ink" -> R.color.splash_bg_ink
        "purple" -> R.color.splash_bg_purple
        "dark" -> R.color.splash_bg_dark
        else -> R.color.splash_bg_zen
    }

    /** 系统栏图标用深色还是浅色：按 WCAG 相对亮度判定（阈值 0.5）。 */
    private fun isLightColor(color: Int): Boolean {
        fun channel(c: Int): Double {
            val v = (c and 0xFF) / 255.0
            return if (v <= 0.03928) v / 12.92 else Math.pow((v + 0.055) / 1.055, 2.4)
        }
        val luminance = 0.2126 * channel(color shr 16) +
            0.7152 * channel(color shr 8) +
            0.0722 * channel(color)
        return luminance > 0.5
    }

    /**
     * 只切 systemUiVisibility 的图标亮度位，不动布局位 —— 避免影响 Flutter 的
     * edge-to-edge 行为。Flutter 首帧后由 Dart 侧的 SystemUiOverlayStyle 接管。
     */
    private fun setLightSystemBars(light: Boolean) {
        val decor = window?.decorView ?: return
        var flags = decor.systemUiVisibility
        flags = if (light) {
            flags or android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
        } else {
            flags and android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            flags = if (light) {
                flags or android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            } else {
                flags and android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR.inv()
            }
        }
        decor.systemUiVisibility = flags
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Crash Log
        CrashLogHandler.init(this)
        CrashLogChannel(messenger, this).setMethodCallHandler()

        // Widget Channel
        widgetChannel = WidgetChannel(messenger).apply {
            onNavigateToLab = { navigateToLab() }
            onNavigateToTimetable = { navigateToTimetable() }
            onNavigateToCalendar = { navigateToCalendar() }
            onNavigateToNotionImage = { autocapture ->
                navigateToNotionImage(autocapture)
            }
            onNavigateToRecorder = { autostart ->
                navigateToRecorder(autostart)
            }
        }

        // Clock Channel
        clockChannel = ClockChannel(messenger, this)

        // System Channel
        systemChannel = SystemChannel(messenger, this)

        // Floating Channel
        floatingChannel = FloatingChannel(messenger, this).apply {
            setMethodCallHandler()
            onScreenshotPermissionGranted = { notifyFlutter("onScreenshotPermissionGranted", null) }
            onScreenshotPermissionDenied = { notifyFlutter("onScreenshotPermissionDenied", null) }
        }

        // Volume Channel
        volumeChannel = VolumeChannel(messenger, this)

        // Novel Reader Volume Key Channel
        novelVolumeKeyChannel = NovelVolumeKeyChannel(messenger)

        // 实时通话下行 PCM 播放通道（Android AudioTrack）+ 通话前台保活 + 退后台而不销毁
        realtimeAudioChannel = RealtimeAudioChannel(messenger, applicationContext) {
            moveTaskToBack(true)
        }

        // 远程输入系统悬浮窗通道（圆环 ⇄ 横条输入框 / 权限 / 状态与文本镜像）
        rtFloatingChannel = RtFloatingChannel(messenger, applicationContext)
    }

    private fun notifyFlutter(method: String, args: Any?) {
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
            io.flutter.plugin.common.MethodChannel(messenger, FloatingChannel.NAME)
                .invokeMethod(method, args)
        }
    }

    private fun requestScreenCapturePermission(service: String) {
        pendingPermissionService = service
        mediaProjectionManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val intent = mediaProjectionManager?.createScreenCaptureIntent()
        val requestCode = when (service) {
            "pigment" -> PIGMENT_SCREEN_CAPTURE_REQUEST_CODE
            else -> OVERLAY_SCREEN_CAPTURE_REQUEST_CODE
        }
        intent?.let { startActivityForResult(it, requestCode) }
    }

    init {
        FloatingWindowManager.onScreenshotPermissionNeeded = {
            runOnUiThread { requestScreenCapturePermission("overlay") }
        }
        PigmentFloatingManager.onScreenshotPermissionNeeded = {
            runOnUiThread { requestScreenCapturePermission("pigment") }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        when (requestCode) {
            OVERLAY_SCREEN_CAPTURE_REQUEST_CODE -> handleScreenCaptureResult(resultCode, data, "overlay")
            PIGMENT_SCREEN_CAPTURE_REQUEST_CODE -> handleScreenCaptureResult(resultCode, data, "pigment")
        }
    }

    private fun handleScreenCaptureResult(resultCode: Int, data: Intent?, service: String) {
        if (resultCode == Activity.RESULT_OK && data != null) {
            try {
                when (service) {
                    "overlay" -> FloatingWindowManager.getInstance()?.promoteToForeground()
                    "pigment" -> PigmentFloatingManager.getInstance()?.promoteToForeground()
                }

                val mpManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                val mediaProjection = mpManager.getMediaProjection(resultCode, data)

                when (service) {
                    "overlay" -> {
                        val floatingManager = FloatingWindowManager.getInstance()
                        // Android 14+ 必须先提升前台服务，再获取 MediaProjection
                        floatingManager?.setMediaProjection(mediaProjection)
                        // 确保 floatingView 已创建（Service 重启后需要重建）
                        if (floatingManager != null && !floatingManager.isFloatingWindowShowing()) {
                            floatingManager.showFloatingWindow()
                        }
                    }
                    "pigment" -> {
                        val pigmentManager = PigmentFloatingManager.getInstance()
                        // Android 14+ 必须先提升前台服务，再设置 MediaProjection
                        pigmentManager?.setMediaProjection(mediaProjection)
                    }
                }
                floatingChannel?.notifyPermissionGranted()
            } catch (e: Exception) {
                android.util.Log.e("MainActivity", "getMediaProjection failed: ${e.message}", e)
                when (service) {
                    "overlay" -> {
                        FloatingWindowManager.getInstance()?.resetScreenshotPermissionWaiting()
                    }
                    "pigment" -> {
                        PigmentFloatingManager.getInstance()?.handleScreenshotPermissionDenied()
                    }
                }
                floatingChannel?.notifyPermissionDenied()
            }
        } else {
            // 权限被拒绝，清除持久化状态，重置等待标志
            when (service) {
                "overlay" -> {
                    FloatingWindowManager.setScreenshotPermissionGranted(this, false)
                    FloatingWindowManager.getInstance()?.resetScreenshotPermissionWaiting()
                }
                "pigment" -> {
                    PigmentFloatingManager.getInstance()?.handleScreenshotPermissionDenied()
                }
            }
            floatingChannel?.notifyPermissionDenied()
        }
        pendingPermissionService = null
    }

    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent?): Boolean {
        if (::novelVolumeKeyChannel.isInitialized &&
            novelVolumeKeyChannel.handleKeyEvent(keyCode, event)
        ) {
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Android 默认不会用新 Intent 覆盖 getIntent()，显式 setIntent
        // 保证后续读取（含可能的二次回调）拿到的都是最新深链。
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        // 仅在冷启动首次进入前台时兜底一次 launching Intent（widget 直接点开 app）。
        // 此后所有普通的前后台切换都跳过，避免反复读取同一份 sticky Intent 而 push 多层页面。
        if (!hasHandledInitialIntent) {
            hasHandledInitialIntent = true
            handleIntent(intent)
        }
        registerRegionCaptureReceiver()
        registerAiQuestionReceiver()
    }

    override fun onDestroy() {
        super.onDestroy()
        regionCaptureReceiver?.let { unregisterReceiver(it) }
        aiQuestionReceiver?.let { unregisterReceiver(it) }
        // Activity / Flutter 引擎销毁（返回退出 App）时 Dart 会话已不可能继续：
        // 让悬浮窗服务诚实收场，不留一个无法同步的死圆环。
        try {
            RtFloatingService.getInstance()?.onHostDestroyed()
        } catch (_: Throwable) {
        }
    }

    private fun handleIntent(intent: Intent?) {
        // 分享 Intent 的 data 为 null，必须先按 action 分发，否则会被下面的
        // data URI 分支静默跳过（ACTION_SEND/ACTION_SEND_MULTIPLE）。
        handleShareIntent(intent)

        intent?.data?.let { uri ->
            val uriStr = uri.toString()
            // 解析 fr://notionimg?autocapture=1 或 fr://notionimg 两种 URI
            when {
                // 必须 startsWith —— widget 发的是 fr://notionimg?autocapture=1(带 query),
                // 精确 == 会 miss → notion 深链失效。恢复原始 startsWith 语义。
                uriStr.startsWith("fr://notionimg") -> {
                    val autocapture = uri.getBooleanQueryParameter("autocapture", false)
                    widgetChannel.notifyNavigateToNotionImage(autocapture)
                }
                // 同理:widget 发 fr://lab/demo/recorder?autostart=true(带 query),
                // 必须 startsWith;fr://recorder 保留作短别名;path 分支兜底第三方拉起。
                uriStr == "fr://recorder" || uriStr.startsWith("fr://lab/demo/recorder") ||
                    uri.path == "/demo/recorder" -> {
                    // 桌面 widget 进入默认 autostart=true；普通 fr:// 链接可显式 ?autostart=false
                    val autostart = uri.getBooleanQueryParameter("autostart", true)
                    widgetChannel.notifyNavigateToRecorder(autostart)
                }
                // 更具体的 toggle 分支必须放 fr://clock 之前：clock 分支是 prefix
                // 匹配，若不前置会被 startsWith("fr://clock") 吞掉（fr #1）。
                uriStr.startsWith("fr://clock/widget-toggle") -> {
                    widgetChannel.notifyNavigateToClockWidgetToggle()
                }
                // prefix（而非 ==）：widget 发的是 fr://clock/widget-toggle 等子路径，
                // 精确 == 会 miss → 深链失效（fr #1 教训，与 notion/recorder 一致）。
                uriStr.startsWith("fr://clock") || uriStr.startsWith("fr://lab/demo/clock") ||
                    uri.path == "/lab/demo/clock" -> {
                    widgetChannel.notifyNavigateToClock()
                }
                uriStr == "fr://timetable" || uri.path == "/timetable" -> {
                    widgetChannel.notifyNavigateToTimetable()
                }
                // 日历桌面小组件（今日日程 / 单任务）：fr://calendar 短别名 +
                // lab 路由全名，startsWith 语义与上面各分支一致。
                uriStr.startsWith("fr://calendar") ||
                    uriStr.startsWith("fr://lab/demo/calendar") ||
                    uri.path == "/lab/demo/calendar" -> {
                    widgetChannel.notifyNavigateToCalendar()
                }
                uriStr == "fr://lab" || uri.path == "/lab" -> {
                    widgetChannel.notifyNavigateToLab()
                }
            }
        }
    }

    private fun handleShareIntent(intent: Intent?) {
        val action = intent?.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        // EXTRA_TEXT：文本/链接分享
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()

        // EXTRA_STREAM / clipData：文件分享（content:// URI，系统已临时授权读权限）
        val uris = mutableListOf<String>()
        if (action == Intent.ACTION_SEND_MULTIPLE) {
            intent.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it.toString()) }
                }
            }
        } else {
            intent.getParcelableExtra<android.net.Uri>(Intent.EXTRA_STREAM)?.let {
                uris.add(it.toString())
            }
        }

        if (!text.isNullOrEmpty() || uris.isNotEmpty()) {
            widgetChannel.notifyShareReceived(text, uris)
        }
    }

    private fun navigateToLab() {
        widgetChannel.notifyNavigateToLab()
    }

    private fun navigateToTimetable() {
        widgetChannel.notifyNavigateToTimetable()
    }

    private fun navigateToCalendar() {
        widgetChannel.notifyNavigateToCalendar()
    }

    private fun navigateToNotionImage(autocapture: Boolean) {
        widgetChannel.notifyNavigateToNotionImage(autocapture)
    }

    private fun navigateToRecorder(autostart: Boolean) {
        widgetChannel.notifyNavigateToRecorder(autostart)
    }

    private fun registerRegionCaptureReceiver() {
        if (regionCaptureReceiver != null) return
        regionCaptureReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == "io.github.xiaodouzi.fr.REGION_CAPTURED") {
                    val data = intent.getByteArrayExtra("data")
                    data?.let { floatingChannel.notifyRegionCaptured(it) }
                }
            }
        }
        val filter = IntentFilter("io.github.xiaodouzi.fr.REGION_CAPTURED")
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Context.RECEIVER_NOT_EXPORTED else 0
        registerReceiver(regionCaptureReceiver, filter, flags)
    }

    private fun registerAiQuestionReceiver() {
        if (aiQuestionReceiver != null) return
        aiQuestionReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == "io.github.xiaodouzi.fr.AI_QUESTION") {
                    val question = intent.getStringExtra("question") ?: return
                    val imagePath = intent.getStringExtra("image_path") ?: return
                    floatingChannel.notifyAiQuestion(question, imagePath)
                }
            }
        }
        val filter = IntentFilter("io.github.xiaodouzi.fr.AI_QUESTION")
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Context.RECEIVER_NOT_EXPORTED else 0
        registerReceiver(aiQuestionReceiver, filter, flags)
    }
}
