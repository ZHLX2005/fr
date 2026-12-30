import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart' hide RichText;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart' as classic_provider;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rive/rive.dart' hide Animation;
import 'core/theme/state/theme_provider.dart';
import 'core/nav/game_cover_warmup.dart';
import 'core/nav/nav_bootstrap.dart';
import 'core/nav/nav_pins_notifier.dart';
import 'services/ai_chat/ai_chat_provider.dart';
import 'services/ai_chat/agent_chat_provider.dart';
import 'core/ai_chat/realtime_call/realtime_call_provider.dart';
import 'api/providers/api_providers.dart';
import 'lab/lab_bootstrap.dart';
import 'lab/lab_container.dart' show allDemoIconAssets;
import 'core/focus/providers/focus_provider.dart';
import 'core/timetable/timetable.dart';
import 'core/schema/schema.dart';
import 'lab/demos/clock/providers/lab_clock_provider.dart';
import 'core/storage/hive/body_record_repository.dart';
import 'core/storage/sqlite/sqlite.dart';
import 'core/ai_chat/system_messages/system_events_controller.dart';
import 'services/message_strategy/di/di.dart';
import 'core/note/note_root_scope.dart';
import 'native/home_widget/timetable_widget_syncer.dart';
import 'services/apk_download_service.dart';
import 'core/remotetype/floating/rt_floating_controller.dart';
import 'app_lifecycle/app_foreground.dart';
import 'app_lifecycle/globals_error_guard.dart';
import 'app_lifecycle/fr_method_channel_translator.dart';
import 'app_lifecycle/apk_startup_hook.dart';
import 'app_lifecycle/crash_log_startup_hook.dart';
import 'app_lifecycle/main_screen.dart';
import './screens/game_center/game_center_container.dart';
import 'core/ui/global_ring/global_ring_host.dart';
import 'core/ui/global_ring/ring_enabled_provider.dart';
import 'core/ui/lab/icons/main.dart';

/// 全局 Navigator Key（桌面 widget MethodChannel 跳转需要）
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// 桌面 widget MethodChannel 名（与 Kotlin 端 WidgetChannel.kt 对齐）
const _kWidgetChannel = 'io.github.xiaodouzi.fr/widget';

/// 桌面 widget MethodChannel 回调 —— 走 FrMethodChannelTranslator，
/// 统一经 FrNavigator.handle 分发（CLEAR_TOP 防栈累加）。
Future<dynamic> _handleRootMethodCall(MethodCall call) async {
  final frUrl = FrMethodChannelTranslator.translate(call);
  if (frUrl == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    FrNavigator.handle(rootNavigatorKey.currentContext, frUrl);
  });
}

/// 组合根预置启动期已打开的 SQLite 实例（打开失败 / 平台不支持时为 null，
/// UI 侧可通过 notifier.retry() 惰性重试）。
class _PreloadedSqliteStorage extends SqliteStorageNotifier {
  _PreloadedSqliteStorage(this._initial);

  final SqliteStorage? _initial;

  @override
  SqliteStorage? build() => _initial;
}

void main() async {
  // 确保 Flutter 绑定初始化
  WidgetsFlutterBinding.ensureInitialized();

  // ★ 全局错误兜底：release 构建下 Flutter 默认的 ErrorWidget 是**一块无字浅灰矩形**
  //（message 在 assert 里被剥离、Paragraph 为 null 时不画字），任何 build 期异常
  // 都会表现为「整页空白」。装上本兜底后，线上也能看到可读的错误卡片 + logcat 日志。
  GlobalsErrorGuard.install();

  // 全局前后台信号：让非 widget 的常驻服务（relay transport / lan discovery）
  // 也能在退到后台时挂起周期性网络活动。页面级用各自的 WidgetsBindingObserver。
  AppForeground.install();

  // ★ 皮肤线上化（id49）：启动期不再注册 7 套硬编码皮肤，不占用应用全局
  // 生命周期。皮肤初始化延后到进入象棋页面（ChessOnlinePage._initSkins）：
  //   · 磁盘有持久化 KV index → 离线恢复（零网络）
  //   · 首启无缓存 → 强拉 KV index + 下载默认皮肤（失败提示重试）

  // ★ Layer-2 修复：FrNavigator.handle 内部依赖的 _navigatorKey static 字段
  // 必须由 setNavigatorKey() 显式注入,否则任何 FrNavigator.handle(...) 走到
  // `final nav = _navigatorKey?.currentState; if (nav == null) return;` 时
  // 会早 return;以及 handler.build 在 context 为 null 时回退到
  // `_placeholderContext()` = `_navigatorKey!.currentContext!` —— *!* 解
  // 引用 null 抛 NullCheckError,被 handle try/catch 吞掉只 print一行。
  // 历史根因：commit 235eabd3 把 _MyAppState 改成 ConsumerWidget(无 initState),
  // 原本在 initState 里调用的 FrNavigator.setNavigatorKey(navigatorKey) 被
  // 一起删掉,之后没人再注入 —— analyze 不查 runtime call graph,CI 漏检,
  // 直到 widget deep-link 全面失效才暴露。
  FrNavigator.setNavigatorKey(rootNavigatorKey);

  // ★ cold-start race fix：把桌面 widget MethodChannel 的 handler 注册
  // 与 frRouter 路由注册提前到任何 await 之前。
  //
  // 时序根因：冷启动 widget 点击 → MainActivity.onResume 立即
  // invokeMethod("navigateToClock") 等。等价于 Flutter 引擎在 Dart 侧
  // DefaultBinaryMessenger.handlePlatformMessage 里查 _handlers[channel]：
  // 若 setMethodCallHandler 还没调到,该 channel handler 为 null,
  // 消息会**静默丢弃**（logcat 无报错、无 SnackBar）,用户感受就是
  // "点了 widget,app 打开但停在首页"。一旦 dart main() 跑完 await 链
  // 才注册 handler,之前的 invokeMethod 已丢,补发只能靠 onNewIntent。
  //
  // bootstrapLab + registerAllFrRoutes 是同步操作,放进这里既保证
  // handler 注册时 routing infrastructure 已就绪,又不会拖慢冷启动。
  bootstrapLab();
  registerNavBuilders();
  // 游戏封面 KV 预热（设置缩略 / 导航可立刻读到，不依赖先进游戏中心）
  scheduleGameCenterCoverWarmUp();
  registerAllFrRoutes();
  // 远程输入悬浮窗通道监听 + 共享输入控制器：注册要在 runApp 之前——
  // 原生悬浮窗（通知栏断开 / 输入事件）可能在页面还没打开时就回调 Dart；
  // 悬浮窗关闭后 WS 会话也由这套常驻单例继续持有，不随页面销毁。
  RtFloatingController.instance.init();
  // 预热 Lab SVG 图标：48 个 svg 一次性 rootBundle.loadString，
  // 让用户首次打开 Lab / Demo 详情时不卡在 IO 上。看板图标闪烁问题。
  unawaited(LabDemoIcon.prewarm(allDemoIconAssets));
  // ★ 注册桌面 widget MethodChannel（必须在 runApp 之前,handler 在 widget 树之外也可调用）
  const channel = MethodChannel(_kWidgetChannel);
  channel.setMethodCallHandler(_handleRootMethodCall);

  // ★ 首帧不必需的初始化（Rive 运行时、APK 前台下载服务）只发起、不 await。
  //   它们不参与首帧渲染，串进 main() 的 await 链只会把「系统启动页 → 首帧」
  //   的交接往后推。首帧一旦画出就是真实首页，没有 Flutter 层的过渡页。
  unawaited(_runDeferredBoot());

  // 崩溃日志摄入：启动时一次性把原生侧累积的 crash 日志导入系统消息面板。
  // ★ web 端不跑：读的是原生 MethodChannel，web 上必然失败（内部 catch 兜底），
  //   直接跳过省一次无效通道调用。
  if (!kIsWeb) {
    unawaited(runCrashLogIntakeOnStartup());
  }

  // 初始化 Hive
  final hiveRepo = HiveTimetableRepository();
  await hiveRepo.init();
  await bodyRecordRepository.init();

  // SQLite 结构化存储：打开失败只记录，不阻塞 App 启动；Provider 里为 null，
  // 失败原因注入 sqliteInitErrorProvider（存储分析页能看到真根因）。
  final sqliteOutcome = await openSqliteStorageIfSupported();

  // 初始化消息策略
  registerMessageStrategies();

  // 系统消息持久化恢复：把上次会话的事件列表从 SharedPreferences 加载
  // 回 SystemEventsController（不 await —— 恢复内部会把磁盘旧事件合并到
  // 已 append 的新事件之前，启动钩子先写入也不会丢）。
  unawaited(SystemEventsController().restore());

  // 初始化笔记模块
  final noteRoot = NoteFactory.create();

  // ★ 创建根 ProviderContainer，把课表仓库注入 Riverpod
  final container = ProviderContainer(
    overrides: [
      TimetableStore.repoProvider.overrideWithValue(hiveRepo),
      TimetableStore.syncerProvider.overrideWithValue(
        const DefaultTimetableWidgetSyncer(),
      ),
      sqliteStorageProvider.overrideWith(() => _PreloadedSqliteStorage(
        sqliteOutcome.storage,
      )),
      sqliteInitErrorProvider.overrideWithValue(sqliteOutcome.error),
    ],
  );

  // ★ 启动前同步预加载：主题从 SharedPreferences 读出、课表 hydrate
  // 这样首帧渲染就能拿到正确主题，避免 flash-to-default。
  await container.read(themeNotifierProvider.notifier).hydrate();
  await container.read(TimetableStore.provider.notifier).hydrate();
  await container.read(navPinsProvider.notifier).hydrate();
  // 全局圆环开关：预加载，避免首帧先画出圆环再被关掉（闪一下）
  await container.read(ringEnabledProvider.notifier).load();

  // 使用 NoteRootScope + UncontrolledProviderScope（preloaded container）包裹应用根节点
  runApp(
    NoteRootScope(
      noteRoot: noteRoot,
      child: UncontrolledProviderScope(
        container: container,
        child: const MyApp(),
      ),
    ),
  );
}

/// 首帧不必需的初始化，runApp 之后在后台跑。
///
/// 不 await、也不由任何界面等待：首帧就是真实首页，冷启动之后没有过渡页。
/// 任何一项失败都只记录日志，不影响 App 使用。
Future<void> _runDeferredBoot() async {
  try {
    await RiveNative.init();
  } catch (e, st) {
    debugPrint('[boot] RiveNative.init 失败（不影响启动）: $e');
    debugPrint('$st');
  }

  // APK 分发是 Android 专属能力，web 构建里纯属噪音
  if (kIsWeb) return;

  try {
    await ApkDownloadService().initialize();
  } catch (e, st) {
    debugPrint('[boot] ApkDownloadService.initialize 失败（不影响启动）: $e');
    debugPrint('$st');
  }

  // APK 自动下载生命周期：先 hydrate 状态（lastSeenUploadTime / autoDownloadEnabled）
  // 再触发启动期检查；开关关闭时静默返回。必须排在 initialize 之后。
  unawaited(runApkAutoDownloadOnStartup());
}

/// App 根 widget — ConsumerWidget（无状态，主题走 Riverpod）
/// 上次按它预解析过 Lab 图标矢量图形的主题。
///
/// 图标颜色跟着主题走（colorize 后的 SVG 文本是缓存 key），主题一变就得
/// 按新色重新解析，否则用户切完主题再进 Lab 会看到一帧空白占位。
ThemeData? _lastLabIconPrewarmTheme;

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ★ 主题从 Riverpod 派生 provider 取值（state 变 → 整树重建）
    final themeData = ref.watch(themeDataProvider);
    final themeMode = ref.watch(materialThemeModeProvider);

    // Lab 图标预解析：光 prewarm SVG 文本不够——FutureBuilder 与
    // SvgPicture 各自还有 1 帧 placeholder，进 Lab 时图标必然闪一下。
    // 这里按当前主题色把矢量图形解析进缓存，之后 LabDemoIcon 走
    // RawPicture 同步绘制，首帧就有像素。post-frame 是为了拿到
    // MaterialApp 内部（已带 theme）的 context。
    if (themeData != _lastLabIconPrewarmTheme) {
      _lastLabIconPrewarmTheme = themeData;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = rootNavigatorKey.currentContext;
        if (ctx == null) return;
        unawaited(
          LabDemoIcon.prewarmForContext(ctx, allDemoIconAssets),
        );
      });
    }

    // 语音聊天端点（SSE + 会话管理），注入 classic AgentChatProvider。
    final voiceChatEndpoint = ref.read(voiceChatEndpointProvider);
    return classic_provider.MultiProvider(
      providers: [
        // 主题已迁 Riverpod，这里不再注册 ThemeProvider
        // 其它业务 Provider 仍走 classic_provider（增量迁移策略）
        // lazy:false → 冷启动即创建，立即 loadClocks + _syncToWidget。
        // 否则桌面 widget 要等用户进入 ClockDemo 页面才会被同步。
        classic_provider.ChangeNotifierProvider(
          lazy: false,
          create: (_) => LabClockProvider(),
        ),
        classic_provider.ChangeNotifierProvider(
          create: (_) => AIChatProvider(),
        ),
        classic_provider.ChangeNotifierProvider(
          create: (_) => AgentChatProvider(endpoint: voiceChatEndpoint),
        ),
        classic_provider.ChangeNotifierProvider(
          create: (_) => RealtimeCallProvider(),
        ),
        classic_provider.ChangeNotifierProvider(
          create: (_) => FocusProvider()..init(),
        ),
      ],
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        // 全局圆环：包在 Navigator 外层 → 高于所有 route / dialog / sheet。
        // 开关在 KV 清单页控制（ringEnabledProvider）。
        builder: (context, child) => GlobalRingHost(
          navigatorKey: rootNavigatorKey,
          child: child ?? const SizedBox.shrink(),
        ),
        // fr:// CLEAR_TOP 防栈累加依赖的路由栈跟踪器
        navigatorObservers: [frRouteStack],
        title: '小豆子',
        debugShowCheckedModeBanner: false,
        theme: themeData,
        themeMode: themeMode,
        initialRoute: '/',
        onGenerateRoute: (settings) {
          // Task 8: 删 /lab 特殊分支 — fr://lab 走 frRouter 统一处理。
          //
          // ★ web 端入口收敛：不渲染主壳（MainScreen 快捷底栏 + 钉选页），
          //   任意 URL 都直接落到游戏中心 —— 游戏中心
          //   就是 web 端的全部界面。kIsWeb 是编译期常量，原生 AOT 构建会把
          //   该分支摇树剔除，GameCenterPage 不会进原生包的执行路径。
          // ★ 首帧直接就是 MainScreen。
          //   冷启动的品牌图形由原生启动窗口承担（Android 12+ SplashScreen API），
          //   系统那一层画完即交接，Flutter 层不再有第二张开屏图 —— 开屏只该有
          //   一张，多一层就变成「看完 logo 再看一次 logo」。
          return MaterialPageRoute(
            builder: (_) =>
                kIsWeb ? const GameCenterPage() : const MainScreen(),
            settings: settings,
          );
        },
      ),
    );
  }
}
