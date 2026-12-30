// test/core/remotetype/rt_input_store_test.dart
//
// 共享输入控制器（页面输入框 ⇄ 悬浮窗原生输入框 的双向映射 + 同步管线）：
//   · 悬浮窗可见文本写进控制器 → 走同一条 250ms 防抖 / 虚拟字符 / 全文快照管线；
//   · 页面侧改控制器同样触发监听（双向绑定同一份状态）；
//   · 悬浮窗空框退格 → 同样走冷却 + 隐藏基线回退 + PC backspace 热键；
//   · 悬浮窗发送 = 句尾换行：enterMode=enter 发送清空落历史，shift_enter 只换行；
//   · 悬浮窗清空遵循「清空仅影响本地输入」偏好；
//   · 文本长度按 kRtMaxTextLength 截断。

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_constants.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_input_text.dart';
import 'package:xiaodouzi_fr/core/remotetype/rt_input_store.dart';

import 'floating_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('悬浮窗输入 → 控制器 → 防抖同步可见文本（虚拟字符不进协议）', () {
    fakeAsync((async) {
      final session = FakeRtSession();
      final store = RtInputStore(resolveSession: () => session);

      store.applyOverlayText('你好');
      expect(store.controller.text, '$kRtVirtualChar你好');
      expect(session.sentTexts, isEmpty, reason: '250ms 防抖内不发送');

      async.elapse(const Duration(milliseconds: 300));
      expect(session.sentTexts, ['你好']);
      expect(session.sentEnterModes, ['enter']);
      // 同步成功触发轻闪（850ms 后自动熄）
      expect(store.syncFlash, isTrue);
      expect(store.syncSent, 1);
      async.elapse(const Duration(milliseconds: 900));
      expect(store.syncFlash, isFalse);

      store.dispose();
    });
  });

  test('页面侧改同一控制器 → 监听通知 → 照常同步（双向绑定同一份状态）', () {
    fakeAsync((async) {
      final session = FakeRtSession();
      final store = RtInputStore(resolveSession: () => session);
      var notified = 0;
      store.addListener(() => notified += 1);

      store.controller.value = TextEditingValue(
        text: '$kRtVirtualChar世界',
        selection: const TextSelection.collapsed(offset: 3),
      );
      expect(notified, greaterThan(0));
      async.elapse(const Duration(milliseconds: 300));
      expect(session.sentTexts, ['世界']);

      store.dispose();
    });
  });

  test('悬浮窗空框退格：补发 PC backspace 热键，并回退「清空仅本地」隐藏基线', () {
    fakeAsync((async) {
      final session = FakeRtSession();
      final store = RtInputStore(resolveSession: () => session);

      store.applyOverlayText('hi');
      async.elapse(const Duration(milliseconds: 300));
      expect(session.sentTexts, ['hi']);

      // 清空仅影响本地：PC 端内容「hi」成为隐藏基线，不向 PC 发空快照
      store.clear();
      async.elapse(const Duration(milliseconds: 300));
      expect(session.sentTexts, ['hi'], reason: '清空仅本地不向 PC 发空快照');
      expect(store.controller.text, kRtVirtualChar);

      // 空框退格：删掉基线末字 + 发一次 backspace 热键
      store.handleOverlayEmptyBackspace();
      expect(session.sentHotkeys, [
        ['backspace'],
      ]);

      // 后续新输入按「基线 h + 新文本」对齐，不会整段回删重打
      store.applyOverlayText('x');
      async.elapse(const Duration(milliseconds: 300));
      expect(session.sentTexts.last, 'hx');

      store.dispose();
    });
  });

  test('悬浮窗发送 = 句尾换行：enter 模式发送、清空并落历史', () async {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);
    await store.loadPrefs();
    expect(store.enterMode, 'enter');

    store.applyOverlayText('hello');
    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(session.sentTexts, ['hello']);

    store.appendNewline();
    await Future<void>.delayed(const Duration(milliseconds: 380));

    expect(session.sentTexts.last, 'hello\n');
    expect(session.sentEnterModes.last, 'enter');
    expect(store.controller.text, kRtVirtualChar, reason: '发送后静默清空');
    expect(store.history, contains('hello'));

    store.dispose();
  });

  test('shift_enter 模式：句尾换行只同步换行、不清空', () async {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);
    store.enterMode = 'shift_enter';

    store.applyOverlayText('line1');
    await Future<void>.delayed(const Duration(milliseconds: 320));
    store.appendNewline();
    await Future<void>.delayed(const Duration(milliseconds: 380));

    expect(session.sentTexts.last, 'line1\n');
    expect(store.controller.text, '${kRtVirtualChar}line1\n');
    expect(store.history, isEmpty);

    store.dispose();
  });

  test('悬浮窗多行内容：换行原样保留并整段同步（原生横条三行高度 / 内部滚动依靠）', () async {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);
    store.enterMode = 'shift_enter';

    const multiline = '第一行\n第二行\n第三行\n第四行';
    store.applyOverlayText(multiline);
    await Future<void>.delayed(const Duration(milliseconds: 320));

    expect(store.controller.text, '${kRtVirtualChar}$multiline');
    expect(session.sentTexts, [multiline]);
    expect(session.sentEnterModes, ['shift_enter']);

    store.dispose();
  });

  test('悬浮窗清空：默认仅本地；偏好关闭时发空快照回删 PC 内容', () async {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);

    store.applyOverlayText('abc');
    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(session.sentTexts.last, 'abc');

    // 默认 clearLocalOnly=true：只清本地
    store.clear();
    expect(store.controller.text, kRtVirtualChar);
    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(session.sentTexts.last, 'abc');

    // 偏好关闭：清空后发空快照
    store.clearLocalOnly = false;
    store.applyOverlayText('def');
    await Future<void>.delayed(const Duration(milliseconds: 320));
    // 清空仅本地留下的隐藏基线 abc 仍在：新输入按「基线 + 新文本」对齐
    expect(session.sentTexts.last, 'abcdef');
    store.clear();
    await Future<void>.delayed(const Duration(milliseconds: 320));
    expect(session.sentTexts.last, '');

    store.dispose();
  });

  test('悬浮窗文本超长按 kRtMaxTextLength 截断', () {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);
    store.applyOverlayText('x' * (kRtMaxTextLength + 20));
    expect(rtVisibleText(store.controller.text).length, kRtMaxTextLength);
    store.dispose();
  });

  test('可见文本未变不重写控制器（避免原生 ↔ Dart 回显环）', () {
    final session = FakeRtSession();
    final store = RtInputStore(resolveSession: () => session);
    store.applyOverlayText('same');
    final before = store.controller.value;
    store.applyOverlayText('same');
    expect(identical(store.controller.value, before), isTrue);
    store.dispose();
  });
}
