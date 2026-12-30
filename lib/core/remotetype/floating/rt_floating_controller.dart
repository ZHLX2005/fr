// lib/core/remotetype/floating/rt_floating_controller.dart
//
// 远程输入悬浮窗的 Dart 编排：权限申请 → 起/停原生悬浮窗 → 共享输入控制器的
// 双向文本映射 → 会话保活（退出悬浮窗不断开 WS）。
//
// ── 为什么 WS 连接不能跟着悬浮窗走（任务点名的易错点）──────────────────────
// 悬浮窗只是「另一个输入面」：文本同步、加密、WS 心跳全在 Dart 的 RtSession
// 里（托管在 demoSessionHost），原生服务只负责画窗口和转发输入事件。因此：
//   · 关闭悬浮窗（圆环长按 / 横条 × / 通知「关闭悬浮窗」）只调用原生
//     hideOverlay 移除窗口，**不** dispose 会话、**不** drop host、**不**停服务；
//     原生前台服务继续保活进程，Dart 心跳继续跑，对 PC 的 WS 不断；
//   · 只有显式断开（通知「断开连接」/ 调用 disconnect）才停服务 + drop host
//     并销毁 RtSession；
//   · 页面退出（dispose）时：悬浮窗服务在跑就保持 host attached（避免 15 分钟
//     空闲回收把会话收走），服务没跑才按老规矩 detach，交给 host 空闲回收。
//
// 另一个生命周期点：app 退到后台或屏幕熄灭时，原生服务是 specialUse 前台
// 服务 + PARTIAL_WAKE_LOCK（同 RealtimeCallService 的保活思路），Flutter 引擎
// 随进程存活，Dart 定时器 / WS 心跳不会被 Doze 冻结。从最近任务划掉 app /
// 直接 finish Activity 时 Flutter 引擎销毁，Dart 会话必然终结——原生服务在
// onTaskRemoved / 宿主销毁时诚实收场（移除悬浮窗并停服务），不留僵尸圆环。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodCall, TextRange;

import '../../../app_lifecycle/app_foreground.dart';
import '../../../lab/demo_session_host.dart';
import '../data/rt_constants.dart';
import '../data/rt_input_text.dart';
import '../protocol/rt_session.dart';
import '../rt_input_store.dart';
import 'rt_floating_platform.dart';

/// showOverlay 的结果（页面据此给不同提示）。
enum RtFloatingShowResult {
  /// 悬浮窗已显示。
  shown,

  /// 缺少 SYSTEM_ALERT_WINDOW：已跳系统授权页，授权返回后会尝试自动开启。
  permissionRequested,

  /// 非 Android 平台。
  unsupported,

  /// 还没连接电脑。
  noSession,

  /// 原生启动失败。
  failed,
}

class RtFloatingController extends ChangeNotifier {
  RtFloatingController({
    RtFloatingPlatform? platform,
    RtInputStore? store,
    DemoSessionHost? host,
  }) : _platform = platform ?? RtFloatingMethodChannel(),
       _store = store ?? RtInputStore.instance,
       _host = host ?? demoSessionHost;

  static RtFloatingController? _instance;
  static RtFloatingController get instance =>
      _instance ??= RtFloatingController();

  /// 测试隔离用：丢弃单例（生产不调用）。
  @visibleForTesting
  static void resetSingletonForTest() {
    _instance?._tearDown();
    _instance = null;
  }

  final RtFloatingPlatform _platform;
  final RtInputStore _store;
  final DemoSessionHost _host;

  bool _initialized = false;
  bool _disposed = false;

  /// 悬浮窗窗口是否正在显示（圆环或横条）。
  bool overlayVisible = false;

  /// 原生保活服务是否在运行（悬浮窗关闭后仍可能为 true：会话还在用）。
  bool serviceRunning = false;

  /// 悬浮窗是否处于展开的横条输入态（原生事件回报，仅观测用）。
  bool overlayExpanded = false;

  /// 会话是否正在自动重连（仅观测 / 测试用；原生状态经 _stateMap 下发）。
  bool get sessionReconnecting => _sessionReconnecting;

  /// 权限是否已跳系统设置页、等回到前台再自动开启。
  bool _permissionPending = false;

  bool _pagePresent = false;
  String _targetLabel = '电脑';
  bool _sessionConnecting = false;

  /// 会话 socket 已断、正在自动重连（与「连接在线但电脑端没 ACK」区分开）。
  bool _sessionReconnecting = false;

  RtSession? _session;
  StreamSubscription<RtEvent>? _sessionSub;
  StreamSubscription<String>? _noticeSub;
  StreamSubscription<void>? _syncedSub;

  /// 上一次推给原生 / 从原生收到的可见文本：两个方向都拿它去回声。
  String? _lastPushedText;

  bool get isSupported => _platform.isSupported;

  /// 是否正在等系统授权返回后自动开启。
  bool get permissionPending => _permissionPending;

  /// 当前绑定的会话（测试 / 调试观测用）。
  RtSession? get session => _session;

  /// 目标电脑显示名（页面连接成功后 setTargetLabel 更新）。
  String get targetLabel => _targetLabel;

  /// 注册原生通道回调 + 订阅共享输入状态；幂等。
  void init() {
    if (_initialized || _disposed) return;
    _initialized = true;
    _platform.setEventHandler(_handleNativeCall);
    _store.addListener(_onStoreChanged);
    _noticeSub = _store.notices.listen(_onStoreNotice);
    _syncedSub = _store.syncedEvents.listen((_) => _onStoreSynced());
    AppForeground.isForeground.addListener(_onForegroundChanged);
    unawaited(_restoreFromNative());
  }

  /// 页面进入：标记页面在场，并绑定 host 上可能已经托管的会话。
  void pageAttached() {
    _pagePresent = true;
    final hosted = _host.get<RtSession>(kRemoteTypeDemoSlug);
    if (hosted != null) _bindSession(hosted);
  }

  /// 页面退出：悬浮窗服务在跑就保持 host attached（会话与 WS 继续活着）；
  /// 服务没跑则按原有契约 detach，交给 host 15 分钟空闲回收。
  void pageDetached() {
    _pagePresent = false;
    if (!serviceRunning) {
      _host.detach(kRemoteTypeDemoSlug);
      _unbindSession();
    }
  }

  /// 页面/连接编排把新会话挂进 host：接管 onDispose 钩子（会话销毁时同步
  /// 清掉悬浮窗绑定），并开始监听会话事件刷新悬浮窗状态。
  void attachSession(RtSession session) {
    _host.attach<RtSession>(
      kRemoteTypeDemoSlug,
      () => session,
      onDispose: () => _disposeHostedSession(session),
      onAppForeground: () => session.reconnect(),
    );
    _bindSession(session);
    _pushState();
  }

  /// 更新目标电脑显示名（页面从「我名下的电脑」列表拿到 label 时调用）。
  void setTargetLabel(String label) {
    final next = label.trim().isEmpty ? '电脑' : label.trim();
    if (next == _targetLabel) return;
    _targetLabel = next;
    _pushState();
    if (!_disposed) notifyListeners();
  }

  // ── 悬浮窗开关 / 权限 ────────────────────────────────────────────────────

  /// 开启悬浮窗。缺权限时跳转系统授权页并记 pending，回到前台后再自动尝试。
  Future<RtFloatingShowResult> showOverlay() async {
    if (!_platform.isSupported) return RtFloatingShowResult.unsupported;
    final session = _resolveSession();
    if (session == null) return RtFloatingShowResult.noSession;
    await _store.loadPrefs();
    if (!await _platform.hasPermission()) {
      _permissionPending = true;
      await _platform.requestPermission();
      if (!_disposed) notifyListeners();
      return RtFloatingShowResult.permissionRequested;
    }
    _permissionPending = false;
    final text = rtVisibleText(_store.controller.text);
    final ok = await _platform.showOverlay(
      state: _stateMap(session),
      text: text,
    );
    if (!ok) {
      if (!await _platform.hasPermission()) {
        _permissionPending = true;
        await _platform.requestPermission();
        return RtFloatingShowResult.permissionRequested;
      }
      return RtFloatingShowResult.failed;
    }
    _lastPushedText = text;
    overlayVisible = true;
    serviceRunning = true;
    _keepHostAttached(session);
    _bindSession(session);
    if (!_disposed) notifyListeners();
    return RtFloatingShowResult.shown;
  }

  /// 隐藏悬浮窗窗口（只移除窗口；会话、host 托管、前台服务全部保持）。
  Future<void> hideOverlay() async {
    await _platform.hideOverlay();
    overlayVisible = false;
    overlayExpanded = false;
    if (!_disposed) notifyListeners();
  }

  /// 显式断开：停掉原生服务并把 host 托管会话 drop（销毁 RtSession / WS）。
  /// 这是唯一会因悬浮窗相关操作而结束连接的用户入口（通知栏「断开连接」）。
  Future<void> disconnect() async {
    _permissionPending = false;
    await _platform.stopService();
    overlayVisible = false;
    overlayExpanded = false;
    serviceRunning = false;
    _sessionReconnecting = false;
    final hosted = _host.get<RtSession>(kRemoteTypeDemoSlug);
    if (hosted != null) {
      await _host.drop(kRemoteTypeDemoSlug);
    } else {
      _unbindSession();
    }
    if (!_disposed) notifyListeners();
  }

  /// 页面切换目标电脑 / 重连时由 host.drop 触发的销毁钩子。
  Future<void> _disposeHostedSession(RtSession session) async {
    _onHostedSessionDisposed(session);
    await session.dispose();
  }

  void _onHostedSessionDisposed(RtSession session) {
    if (identical(_session, session)) {
      _unbindSession();
      _session = null;
      _sessionConnecting = false;
      _sessionReconnecting = false;
      _pushState();
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _restoreFromNative() async {
    if (!_platform.isSupported) return;
    try {
      final running = await _platform.isServiceRunning();
      final visible = await _platform.isOverlayVisible();
      if (!running && !visible) return;
      serviceRunning = running || visible;
      overlayVisible = visible;
      final hosted = _host.get<RtSession>(kRemoteTypeDemoSlug);
      if (hosted != null && serviceRunning) {
        _keepHostAttached(hosted);
        _bindSession(hosted);
      }
      if (visible) {
        final text = rtVisibleText(_store.controller.text);
        _lastPushedText = text;
        await _platform.updateText(text);
        await _platform.updateState(
          _stateMap(hosted ?? _resolveSession()),
        );
      }
      if (!_disposed) notifyListeners();
    } catch (_) {
      // 原生通道不可用（非 Android / 单元测试）：保持默认未开启。
    }
  }

  // ── 原生 → Dart ──────────────────────────────────────────────────────────

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onOverlayText':
        final args = call.arguments;
        final text = args is Map
            ? (args['text']?.toString() ?? '')
            : (args?.toString() ?? '');
        _lastPushedText = text;
        _store.applyOverlayText(text);
        return true;
      case 'onOverlayEmptyBackspace':
        _store.handleOverlayEmptyBackspace();
        return true;
      case 'onOverlaySubmit':
        _store.appendNewline();
        return true;
      case 'onOverlayClear':
        _store.clear();
        return true;
      case 'onOverlayReconnect':
        final session = _resolveSession();
        if (session != null) await session.reconnect();
        _pushState();
        return true;
      case 'onOverlayExpanded':
        final args = call.arguments;
        overlayExpanded = args is Map
            ? args['expanded'] == true
            : args == true;
        if (!_disposed) notifyListeners();
        return true;
      case 'onOverlayHidden':
        // 用户关闭 / 收起悬浮窗窗口：只更新可见性，连接与服务都不动。
        overlayVisible = false;
        overlayExpanded = false;
        if (!_disposed) notifyListeners();
        return true;
      case 'onServiceStopped':
        overlayVisible = false;
        overlayExpanded = false;
        serviceRunning = false;
        if (!_pagePresent) {
          _host.detach(kRemoteTypeDemoSlug);
          _unbindSession();
        }
        if (!_disposed) notifyListeners();
        return true;
      case 'onNotificationDisconnect':
        await disconnect();
        return true;
      default:
        return null;
    }
  }

  // ── 共享输入控制器 → 悬浮窗 / 反向同步 ───────────────────────────────────

  void _onStoreChanged() {
    if (!overlayVisible || !_platform.isSupported) return;
    // composing 中间态不推给原生：原生 EditText 自己也在合成，被整段 setText
    // 会把拼音打断。等合成结束控制器规整后，监听自然再触发一次推送。
    if (_store.controller.value.composing != TextRange.empty) return;
    final visible = rtVisibleText(_store.controller.text);
    if (visible == _lastPushedText) return;
    _lastPushedText = visible;
    unawaited(_platform.updateText(visible));
  }

  void _onStoreNotice(String message) {
    if (overlayVisible && _platform.isSupported) {
      unawaited(_platform.showNotice(message, error: true));
    }
  }

  void _onStoreSynced() {
    if (overlayVisible && _platform.isSupported) {
      unawaited(_platform.flashSynced());
    }
  }

  // ── 会话绑定与保活 ───────────────────────────────────────────────────────

  RtSession? _resolveSession() =>
      _host.get<RtSession>(kRemoteTypeDemoSlug) ?? _session;

  void _keepHostAttached(RtSession session) {
    _host.attach<RtSession>(
      kRemoteTypeDemoSlug,
      () => session,
      onDispose: () => _disposeHostedSession(session),
      onAppForeground: () => session.reconnect(),
    );
  }

  void _bindSession(RtSession session) {
    if (!identical(_session, session) || _sessionSub == null) {
      _sessionSub?.cancel();
      _session = session;
      _sessionConnecting = false;
      _sessionReconnecting = session.isReconnecting;
      _targetLabel = session.targetClientId;
      _sessionSub = session.events.listen(_onSessionEvent);
    }
    _pushState();
    if (!_disposed) notifyListeners();
  }

  void _unbindSession() {
    unawaited(_sessionSub?.cancel());
    _sessionSub = null;
  }

  void _onSessionEvent(RtEvent event) {
    switch (event.kind) {
      case RtEventKind.connected:
        _sessionConnecting = false;
        _sessionReconnecting = false;
        _pushState();
        if (!_disposed) notifyListeners();
      case RtEventKind.e2eConfirmed:
        _pushState();
      case RtEventKind.disconnected:
        // willRetry=true = socket 断了、会话在自动重连（与「在线但电脑端没
        // ACK」的 ackTimeout 是两码事）；两种都推给原生，圆环/横条各自显示。
        _sessionReconnecting = event.willRetry;
        _pushState();
        if (overlayVisible) {
          if (event.willRetry) {
            unawaited(
              _platform.showNotice(
                '连接断开，正在重连…${event.detail != null ? '（${event.detail}）' : ''}',
                error: true,
              ),
            );
          } else {
            unawaited(
              _platform.showNotice(event.detail ?? '连接已断开', error: true),
            );
          }
        }
        if (!_disposed) notifyListeners();
      case RtEventKind.ackTimeout:
        // 连接仍在线但 PC 没回 ACK：不是断线，提示网络/电脑端阻塞并自动重试。
        _pushState();
        if (overlayVisible && (event.detail ?? '').isNotEmpty) {
          unawaited(_platform.showNotice(event.detail!, error: true));
        }
        if (!_disposed) notifyListeners();
      case RtEventKind.deliveryFailed:
      case RtEventKind.error:
        if (overlayVisible && (event.detail ?? '').isNotEmpty) {
          unawaited(_platform.showNotice(event.detail!, error: true));
        }
    }
  }

  Map<String, dynamic> _stateMap([RtSession? session]) {
    final s = session ?? _resolveSession();
    final connected = s?.isConnected ?? false;
    return {
      'connected': connected,
      'e2eOk': s?.e2eConfirmed ?? false,
      'connecting': _sessionConnecting,
      'reconnecting': !connected && (_sessionReconnecting || (s?.isReconnecting ?? false)),
      'awaitingAck': connected && (s?.awaitingAck ?? false),
      'targetLabel': _targetLabel,
    };
  }

  void _pushState() {
    if (!_platform.isSupported) return;
    if (!overlayVisible && !serviceRunning) return;
    unawaited(_platform.updateState(_stateMap()));
  }

  void _onForegroundChanged() {
    if (!AppForeground.value) return;
    if (_permissionPending) {
      unawaited(_resumePendingPermission());
      return;
    }
    // 回前台对账原生真实状态：SYSTEM_ALERT_WINDOW 在运行中被撤销时，系统会
    // 直接移除悬浮窗窗口（表现为「点了没反应 / 权限不足」）；Dart 侧缓存必须
    // 以原生 isOverlayVisible / isServiceRunning 为准，不能继续假装显示中。
    unawaited(_syncNativeVisibility());
  }

  Future<void> _syncNativeVisibility() async {
    if (!_platform.isSupported || _disposed) return;
    try {
      final running = await _platform.isServiceRunning();
      final visible = await _platform.isOverlayVisible();
      if (_disposed) return;
      final changed = running != serviceRunning || visible != overlayVisible;
      serviceRunning = running;
      overlayVisible = visible;
      if (!visible) overlayExpanded = false;
      if (changed && !_disposed) notifyListeners();
    } catch (_) {
      // 原生通道不可用：保持现状。
    }
  }

  Future<void> _resumePendingPermission() async {
    if (!_permissionPending || _disposed) return;
    if (!await _platform.hasPermission()) return;
    _permissionPending = false;
    await showOverlay();
  }

  void _tearDown() {
    if (_disposed) return;
    _disposed = true;
    _platform.setEventHandler(null);
    AppForeground.isForeground.removeListener(_onForegroundChanged);
    _store.removeListener(_onStoreChanged);
    unawaited(_noticeSub?.cancel());
    unawaited(_syncedSub?.cancel());
    _noticeSub = null;
    _syncedSub = null;
    _unbindSession();
  }

  @override
  void dispose() {
    _tearDown();
    super.dispose();
  }
}
