// test/core/remotetype/rt_floating_controller_test.dart
//
// 悬浮窗控制器：权限流程 / 状态与文本双向映射 / 原生事件转发 / 会话保活。
// 重点回归「退出悬浮窗不断开 WS」：隐藏窗口、原生回报隐藏、页面退出（服务仍在）
// 都不得 drop / dispose 会话；只有显式断开（通知栏动作 / disconnect）才停服务并销毁。

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/app_lifecycle/app_foreground.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_constants.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_input_text.dart';
import 'package:xiaodouzi_fr/core/remotetype/floating/rt_floating_controller.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_session.dart';
import 'package:xiaodouzi_fr/core/remotetype/rt_input_store.dart';
import 'package:xiaodouzi_fr/lab/demo_session_host.dart';

import 'floating_test_support.dart';

class _Harness {
  final DemoSessionHost host = DemoSessionHost(maintenance: false);
  final FakeFloatingPlatform platform = FakeFloatingPlatform();
  final FakeRtSession session = FakeRtSession();

  late final RtInputStore store = RtInputStore(
    resolveSession: () => host.get<RtSession>(kRemoteTypeDemoSlug),
  );
  late final RtFloatingController controller = RtFloatingController(
    platform: platform,
    store: store,
    host: host,
  );

  Future<void> init() async {
    controller.init();
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> dispose() async {
    await host.drop(kRemoteTypeDemoSlug);
    controller.dispose();
    store.dispose();
    AppForeground.isForeground.value = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppForeground.isForeground.value = true;
  });

  test('缺权限：请求授权并记 pending，回到前台且已授权后自动开启悬浮窗', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    h.platform.permission = false;

    final result = await h.controller.showOverlay();
    expect(result, RtFloatingShowResult.permissionRequested);
    expect(h.platform.requestPermissionCalls, 1);
    expect(h.controller.overlayVisible, isFalse);
    expect(h.controller.permissionPending, isTrue);
    expect(h.platform.showCalls, 0);

    // 用户到系统设置里授权后回到 App：前台信号触发自动补开
    h.platform.permission = true;
    AppForeground.isForeground.value = false;
    AppForeground.isForeground.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(h.controller.overlayVisible, isTrue);
    expect(h.controller.permissionPending, isFalse);
    expect(h.platform.showCalls, 1);
    await h.dispose();
  });

  test('非 Android / 无会话：返回对应结果，不触碰原生', () async {
    final h = _Harness();
    await h.init();
    expect(
      await h.controller.showOverlay(),
      RtFloatingShowResult.noSession,
    );
    h.controller.attachSession(h.session);
    h.platform.supported = false;
    expect(
      await h.controller.showOverlay(),
      RtFloatingShowResult.unsupported,
    );
    expect(h.platform.showCalls, 0);
    await h.dispose();
  });

  test('打开悬浮窗带上状态与当前文本；原生文字 ↔ 共享控制器双向映射并同步', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    h.controller.setTargetLabel('书房电脑');

    expect(await h.controller.showOverlay(), RtFloatingShowResult.shown);
    expect(h.platform.showStates.single['connected'], isTrue);
    expect(h.platform.showStates.single['e2eOk'], isTrue);
    expect(h.platform.showStates.single['targetLabel'], '书房电脑');
    expect(h.platform.showTexts.single, '');

    // 原生 EditText 输入 → 写入共享控制器 → 走既有同步管线
    await h.platform.emit('onOverlayText', {'text': '你好'});
    expect(h.store.controller.text, '$kRtVirtualChar你好');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(h.session.sentTexts, ['你好']);
    expect(h.platform.flashCalls, greaterThanOrEqualTo(1), reason: '同步成功触发圆环闪');

    // 页面侧编辑同一控制器 → 镜像推回原生（双向绑定）
    h.store.controller.value = TextEditingValue(
      text: '$kRtVirtualChar世界',
      selection: const TextSelection.collapsed(offset: 3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(h.platform.pushedTexts.last, '世界');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(h.session.sentTexts.last, '世界');

    await h.dispose();
  });

  test('退出悬浮窗不断开 WS：隐藏窗口 / 页面退出（服务仍在）都保持会话与同步', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    await h.controller.showOverlay();
    expect(h.controller.overlayVisible, isTrue);

    // 页面上的关闭 → hideOverlay：只移除窗口，不停服务、不 drop 会话
    await h.controller.hideOverlay();
    expect(h.controller.overlayVisible, isFalse);
    expect(h.controller.serviceRunning, isTrue);
    expect(h.platform.hideCalls, 1);
    expect(h.platform.stopServiceCalls, 0);
    expect(h.host.get<RtSession>(kRemoteTypeDemoSlug), same(h.session));
    expect(h.session.disposed, isFalse);

    // 原生横条 × / 长按圆环关闭：回报 onOverlayHidden，同样不动连接
    await h.platform.emit('onOverlayHidden');
    expect(h.controller.overlayVisible, isFalse);
    expect(h.host.get<RtSession>(kRemoteTypeDemoSlug), same(h.session));
    expect(h.session.disposed, isFalse);

    // 页面也退出了：服务仍在跑 → host 保持 attached，不会被 15 分钟空闲回收
    h.controller.pageDetached();
    expect(h.host.get<RtSession>(kRemoteTypeDemoSlug), same(h.session));
    expect(h.host.active[kRemoteTypeDemoSlug]?.detached, isFalse);
    expect(h.session.disposed, isFalse);

    // 同步管线仍活着：后续输入照常发给 PC
    h.store.applyOverlayText('仍在同步');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(h.session.sentTexts, ['仍在同步']);

    await h.dispose();
  });

  test('显式断开（通知栏动作）：停服务 + drop 托管会话 + dispose RtSession', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    await h.controller.showOverlay();

    await h.platform.emit('onNotificationDisconnect');
    expect(h.platform.stopServiceCalls, 1);
    expect(h.controller.overlayVisible, isFalse);
    expect(h.controller.serviceRunning, isFalse);
    expect(h.host.get<RtSession>(kRemoteTypeDemoSlug), isNull);
    expect(h.session.disposed, isTrue);

    await h.dispose();
  });

  test('原生事件：空框退格 / 发送换行 / 清空 / 重连 / 会话错误转发提示', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    await h.controller.showOverlay();

    await h.platform.emit('onOverlayEmptyBackspace');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(h.session.sentHotkeys, [
      ['backspace'],
    ]);

    await h.platform.emit('onOverlayText', {'text': 'hi'});
    await h.platform.emit('onOverlaySubmit');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(h.session.sentTexts.last, 'hi\n');
    expect(h.store.controller.text, kRtVirtualChar, reason: '发送后清空');

    h.store.clearLocalOnly = false;
    await h.platform.emit('onOverlayText', {'text': 'abc'});
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await h.platform.emit('onOverlayClear');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(h.session.sentTexts.last, '');

    h.session.connected = false;
    await h.platform.emit('onOverlayReconnect');
    expect(h.session.reconnectCalls, 1);

    h.session.emit(RtEvent(RtEventKind.error, '服务器错误'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(h.platform.notices, contains('服务器错误'));

    await h.dispose();
  });

  test('状态拆开：断连重连中 vs 在线未确认 ACK 分别推状态并提示', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    expect(await h.controller.showOverlay(), RtFloatingShowResult.shown);

    // 断线自动重连中（socket 已断）
    h.session.connected = false;
    h.session.emit(RtEvent(RtEventKind.disconnected, '连接关闭', true));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(h.controller.sessionReconnecting, isTrue);
    expect(h.platform.stateUpdates.last['reconnecting'], isTrue);
    expect(h.platform.notices.last, contains('正在重连'));

    // 重连成功
    h.session.connected = true;
    h.session.emit(RtEvent(RtEventKind.connected));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(h.controller.sessionReconnecting, isFalse);
    expect(h.platform.stateUpdates.last['reconnecting'], isFalse);

    // 连接在线但电脑端没回 ACK：不是断线，另一套提示
    h.session.emit(
      RtEvent(RtEventKind.ackTimeout, '已发出但电脑端暂未确认（连接仍在线）'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(h.platform.notices.last, contains('仍在线'));
    expect(h.controller.sessionReconnecting, isFalse);

    await h.dispose();
  });

  test('回前台对账原生真实状态：系统撤销悬浮窗权限后窗口消失 → 缓存同步为不可见', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    expect(await h.controller.showOverlay(), RtFloatingShowResult.shown);
    expect(h.controller.overlayVisible, isTrue);

    // 模拟用户到系统设置里撤销 SYSTEM_ALERT_WINDOW：系统移除窗口，原生报不可见
    h.platform.overlayVisible = false;
    h.platform.serviceRunning = false;
    AppForeground.isForeground.value = false;
    AppForeground.isForeground.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(h.controller.overlayVisible, isFalse);
    expect(h.controller.serviceRunning, isFalse);
    await h.dispose();
  });

  test('未开悬浮窗时页面退出沿用原契约：detach 托管会话等待空闲回收', () async {
    final h = _Harness();
    await h.init();
    h.controller.attachSession(h.session);
    h.controller.pageDetached();
    expect(h.host.active[kRemoteTypeDemoSlug]?.detached, isTrue);
    expect(h.session.disposed, isFalse);
    await h.dispose();
  });
}
