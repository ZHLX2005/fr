// lib/core/remotetype/rt_input_store.dart
//
// 远程输入的共享输入状态：同一份文本控制器 + 文本同步管线，供两处界面共用——
//   ① 远程输入页面（写字布局 / 画布里的输入模块 / 快捷键条）；
//   ② 系统悬浮窗（原生横条输入框，经 MethodChannel 双向映射到这份控制器）。
//
// 为什么是常驻单例而不是页面 State 字段：
//   · 悬浮窗打开期间页面可能已经 pop（或 app 退到后台），输入框内容与同步管线
//     必须跟着会话活着——WS 映射连接不能因为退出悬浮窗 / 离开页面而断开；
//   · 「双向绑定」要求两个输入面看到同一份文本：任一侧（页面 TextField 或原生
//     EditText）改字都写进这一个 TextEditingController，由 RtTextSync 统一走
//     250ms 防抖、composing 挂起、空框退格、隐藏基线这套既有管线同步给电脑；
//   · 页面只读状态（syncFlash / history / enterMode / 清空与重放偏好），不再自己
//     再存一份，避免两套偏好不同步。
//
// 同步协议零改动：仍只发可见文本（虚拟字符 U+200B 不进协议），全文快照语义不变。

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../lab/demo_session_host.dart';
import 'data/rt_constants.dart';
import 'data/rt_input_text.dart';
import 'data/rt_prefs.dart';
import 'protocol/rt_session.dart';
import 'protocol/rt_text_sync.dart';

class RtInputStore extends ChangeNotifier {
  RtInputStore({
    RtSession? Function()? resolveSession,
    bool Function()? isE2eOk,
    this.loadPrefsOnInit = false,
  }) : _resolveSession = resolveSession ?? _defaultResolveSession,
       _isE2eOk =
           isE2eOk ??
           (() =>
               (resolveSession ?? _defaultResolveSession)()?.e2eConfirmed ??
               false) {
    controller = TextEditingController.fromValue(
      const TextEditingValue(
        text: kRtVirtualChar,
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    sync = RtTextSync(
      controller: controller,
      resolveSession: () => _resolveSession(),
      isE2eOk: () => _isE2eOk(),
      enterMode: () => enterMode,
      onSyncSent: _onSyncSent,
      persistHistory: _persistHistory,
      onFlushed: _onFlushed,
      onEmptyBackspace: _onEmptyBackspace,
      onNotify: _onNotify,
    );
    controller.addListener(sync.onControllerChanged);
    controller.addListener(_onControllerChanged);
    if (loadPrefsOnInit) unawaited(loadPrefs());
  }

  /// 全局单例（页面与悬浮窗共用）。测试用 [resetForTest] 或直接 new。
  static RtInputStore? _instance;
  static RtInputStore get instance => _instance ??= RtInputStore();
  static void resetSingletonForTest() {
    _instance?.dispose();
    _instance = null;
  }

  /// 是否启动即读偏好（生产单例由页面 initState / 悬浮窗开启时显式 loadPrefs）。
  final bool loadPrefsOnInit;

  late final TextEditingController controller;
  late final RtTextSync sync;

  final RtSession? Function() _resolveSession;
  final bool Function() _isE2eOk;

  static RtSession? _defaultResolveSession() =>
      demoSessionHost.get<RtSession>(kRemoteTypeDemoSlug);

  /// 回车注入方式：'enter' = 发送 / 'shift_enter' = 换行（RT 设置持久化）。
  String enterMode = 'enter';

  /// 「清空」偏好：仅影响本地输入（保留 PC 隐藏基线）。
  bool clearLocalOnly = true;

  /// 「重放前清理电脑」偏好。
  bool replayClearPc = false;

  /// 发送模式的历史记录（页面的历史抽屉 & 悬浮窗共用）。
  List<String> history = const [];

  /// 已发出的同步包计数（联调可观测性）。
  int syncSent = 0;

  /// 「已同步」轻闪状态（页面 composer 缩放 / 悬浮窗圆环脉冲）。
  bool syncFlash = false;

  Timer? _flashTimer;
  Future<void>? _loadingPrefs;
  bool _disposed = false;

  final _notices = StreamController<String>.broadcast();
  final _synced = StreamController<void>.broadcast();

  /// 需要用户看见的提示（页面 snackbar / 悬浮窗状态条）。
  Stream<String> get notices => _notices.stream;

  /// 一包同步成功的事件（悬浮窗据此播闪一下「已同步」）。
  Stream<void> get syncedEvents => _synced.stream;

  // ── 偏好 ────────────────────────────────────────────────────────────────

  /// 重读持久化偏好（回车方式 / 清空 / 重放 / 历史）。
  ///
  /// 单飞：页面进入、设置页返回、悬浮窗开启可能并发触发，共享同一次读取。
  Future<void> loadPrefs() {
    final pending = _loadingPrefs;
    if (pending != null) return pending;
    final future = _loadPrefsInner();
    _loadingPrefs = future;
    return future.whenComplete(() {
      if (identical(_loadingPrefs, future)) _loadingPrefs = null;
    });
  }

  Future<void> _loadPrefsInner() async {
    final enter = await RtPrefs.loadEnterMode();
    final clearLocal = await RtPrefs.loadClearLocalOnly();
    final replayClear = await RtPrefs.loadReplayClearPc();
    final hist = await RtPrefs.loadHistory();
    if (_disposed) return;
    enterMode = enter;
    clearLocalOnly = clearLocal;
    replayClearPc = replayClear;
    history = hist;
    notifyListeners();
  }

  Future<void> clearHistory() async {
    await RtPrefs.clearHistory();
    if (_disposed) return;
    history = const [];
    notifyListeners();
  }

  // ── RtTextSync 回调 ─────────────────────────────────────────────────────

  void _onSyncSent() {
    syncSent += 1;
    _flash();
  }

  Future<void> _persistHistory(String body) async {
    final next = await RtPrefs.pushHistory(body);
    if (_disposed) return;
    history = next;
    notifyListeners();
  }

  void _onFlushed() {
    if (!_disposed) notifyListeners();
  }

  void _onEmptyBackspace() {
    unawaited(_sendBackspaceToPc());
  }

  void _onNotify(String message) {
    if (!_disposed && !_notices.isClosed) _notices.add(message);
  }

  Future<void> _sendBackspaceToPc() async {
    final session = _resolveSession();
    if (session == null) return;
    final sent = await session.syncHotkey(const ['backspace']);
    if (sent && !_disposed) {
      syncSent += 1;
      notifyListeners();
    }
  }

  void _onControllerChanged() {
    if (!_disposed) notifyListeners();
  }

  /// 记一次成功的同步（重放接口返回条数后由调用方补记）+ 触发轻闪。
  void noteSynced([int count = 1]) {
    if (count > 0) syncSent += count;
    _flash();
  }

  void _flash() {
    _flashTimer?.cancel();
    syncFlash = true;
    if (!_disposed) notifyListeners();
    if (!_disposed && !_synced.isClosed) _synced.add(null);
    _flashTimer = Timer(const Duration(milliseconds: 850), () {
      if (_disposed) return;
      syncFlash = false;
      notifyListeners();
    });
  }

  // ── 页面与悬浮窗共用的输入动作 ───────────────────────────────────────────

  /// 清空输入（页面「清空」按钮 / 悬浮窗清空键共用）。
  ///
  /// 偏好「仅影响本地输入」开（默认）：只清本地、保留 PC 隐藏基线；
  /// 关：发一笔空快照让 PC 回删。
  void clear() {
    if (clearLocalOnly) {
      sync.clearLocalPreservingPc();
    } else {
      sync.clearIncludingPc();
    }
    if (!_disposed) notifyListeners();
  }

  /// 重放当前输入框全文；返回值语义同 [RtTextSync.replayCurrent]。
  Future<int> replay() async {
    final session = _resolveSession();
    if (session == null) return 0;
    final payload = sync.currentPayload();
    if (payload.trim().isEmpty) return -1;
    final sent = await sync.replayCurrent(clearPcFirst: replayClearPc);
    if (sent > 0) noteSynced(sent);
    return sent;
  }

  /// 悬浮窗原生 EditText → 共享控制器：把可见文本写进控制器，走同一条同步管线。
  ///
  /// 控制器监听会自动触发 composing 挂起 / 250ms 防抖 / 空框退格识别；这里只做
  /// 「规范化写入」（头部虚拟字符 + 光标落尾）与长度上限截断。可见文本未变则
  /// 直接返回，避免与「控制器 → 悬浮窗」方向形成回显环。
  void applyOverlayText(String visible) {
    final clamped = visible.length > kRtMaxTextLength
        ? visible.substring(0, kRtMaxTextLength)
        : visible;
    final current = rtVisibleText(controller.text);
    if (current == clamped && controller.value.composing == TextRange.empty) {
      return;
    }
    controller.value = TextEditingValue(
      text: kRtVirtualChar + clamped,
      selection: TextSelection.collapsed(offset: 1 + clamped.length),
    );
    if (!_disposed) notifyListeners();
  }

  /// 悬浮窗空框退格（原生侧删掉了头部虚拟字符）：走同一份冷却与隐藏基线回退，
  /// 再向 PC 发一次 backspace 热键。
  void handleOverlayEmptyBackspace() {
    sync.triggerEmptyBackspace();
  }

  /// 悬浮窗回车/发送：在可见文本末尾补一个换行，交由同一条管线处理——
  /// enterMode=enter 时句尾换行 = 发送（同步 Enter → 清空 → 落历史），
  /// shift_enter 时同步成换行。
  void appendNewline() {
    final visible = rtVisibleText(controller.text);
    if (visible.length >= kRtMaxTextLength) return;
    final next = '$visible\n';
    controller.value = TextEditingValue(
      text: kRtVirtualChar + next,
      selection: TextSelection.collapsed(offset: 1 + next.length),
    );
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _flashTimer?.cancel();
    controller.removeListener(sync.onControllerChanged);
    controller.removeListener(_onControllerChanged);
    sync.dispose();
    controller.dispose();
    unawaited(_notices.close());
    unawaited(_synced.close());
    super.dispose();
  }
}
