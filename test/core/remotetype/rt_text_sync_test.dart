// 文本同步管线 + 头部虚拟字符行为测试。
//
// 覆盖：
//   · 同步只发可见文本，头部虚拟字符不进协议；
//   · 可见内容删光（只剩虚拟字符）走普通快照同步（回删到空）；
//   · 空框再按退格（虚拟字符被删成空文本）→ 不排同步、补回虚拟字符、
//     触发 onEmptyBackspace（页面据此向 PC 发 backspace），可连续触发；
//   · 无虚拟字符的外部文本（粘贴 / 语音整段替换）被规整补回，不误判为退格；
//   · resetInputSilently / setVisibleText 不误触发空框退格与自动同步；
//   · 发送收尾（句尾换行）重置为只剩虚拟字符并落历史，不额外发空快照。

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/remotetype/data/rt_input_text.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_session.dart';
import 'package:xiaodouzi_fr/core/remotetype/protocol/rt_text_sync.dart';

class _FakeSession extends RtSession {
  _FakeSession()
    : super(
        serverUrl: 'http://localhost',
        key: 'RT1TESTKEYAB12',
        targetClientId: 'pc1',
      );

  final List<String> sentTexts = [];
  final List<String?> sentEnterModes = [];
  final List<List<String>> sentHotkeys = [];

  @override
  Future<bool> syncText(String text, {String? enterMode}) async {
    sentTexts.add(text);
    sentEnterModes.add(enterMode);
    return true;
  }

  @override
  Future<bool> syncHotkey(List<String> keys, {String? kind}) async {
    sentHotkeys.add(List<String>.of(keys));
    return true;
  }
}

class _Harness {
  _Harness({String enterMode = 'enter'}) {
    controller = TextEditingController.fromValue(
      const TextEditingValue(
        text: kRtVirtualChar,
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    sync = RtTextSync(
      controller: controller,
      resolveSession: () => session,
      isE2eOk: () => true,
      enterMode: () => _enterMode,
      onSyncSent: () => syncSent += 1,
      persistHistory: (body) async {
        history.add(body);
      },
      onFlushed: () => flushed += 1,
      onEmptyBackspace: () => emptyBackspaces += 1,
      onNotify: (msg) => notices.add(msg),
    );
    _enterMode = enterMode;
    controller.addListener(sync.onControllerChanged);
  }

  late final TextEditingController controller;
  late final RtTextSync sync;
  final session = _FakeSession();
  late String _enterMode;
  int syncSent = 0;
  int flushed = 0;
  int emptyBackspaces = 0;
  final List<String> history = [];
  final List<String> notices = [];

  void dispose() {
    controller.removeListener(sync.onControllerChanged);
    sync.dispose();
    controller.dispose();
  }

  /// 模拟手机端用户编辑：直接写控制器值（与原监听路径一致）。
  void userEdit(String text, {int? caret}) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret ?? text.length),
    );
  }
}

void main() {
  group('RtTextSync + 虚拟字符', () {
    test('普通输入只同步可见文本，虚拟字符不进协议', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('$kRtVirtualChar你好');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['你好']);
        expect(h.session.sentEnterModes, ['enter']);
        expect(h.syncSent, 1);
        expect(h.emptyBackspaces, 0);
        h.dispose();
      });
    });

    test('删掉最后一个可见字符 → 正常同步空快照（回删到空）', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('${kRtVirtualChar}a');
        async.elapse(const Duration(milliseconds: 300));
        h.session.sentTexts.clear();
        // 用户再按退格：a 被删掉，只剩虚拟字符
        h.userEdit(kRtVirtualChar, caret: 1);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['']);
        expect(h.emptyBackspaces, 0, reason: '还有可见字符可删时不该走空框退格');
        expect(h.controller.text, kRtVirtualChar);
        h.dispose();
      });
    });

    test('空框按退格：不排同步、补回虚拟字符、触发 onEmptyBackspace（可连续）', () {
      fakeAsync((async) {
        final h = _Harness();
        // 空框（只剩虚拟字符）用户按退格：控制器文本变空
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 1);
        expect(h.controller.text, kRtVirtualChar);
        expect(h.controller.selection.baseOffset, 1);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, isEmpty, reason: '空框退格不走全文快照');

        // 再按一次退格（虚拟字符又被删掉）→ 再次触发
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 2);
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, isEmpty);
        h.dispose();
      });
    });

    test('粘贴 / 语音整段替换（无虚拟字符的非空文本）→ 规整补回，不误判退格', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('hello');
        expect(h.emptyBackspaces, 0);
        expect(h.controller.text, '${kRtVirtualChar}hello');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['hello']);
        h.dispose();
      });
    });

    test('整段选中删除（可见文本非空 → 变空）→ 正常同步空快照并保住虚拟字符', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('${kRtVirtualChar}abc');
        async.elapse(const Duration(milliseconds: 300));
        h.session.sentTexts.clear();
        // 全选删除：控制器文本整个变空；但上一次可见文本非空 → 不是空框退格
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 0);
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['']);
        h.dispose();
      });
    });

    test('resetInputSilently：清成本地空输入，不发包、不触发空框退格', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('${kRtVirtualChar}abc');
        h.sync.resetInputSilently();
        expect(h.controller.text, kRtVirtualChar);
        expect(h.controller.selection.baseOffset, 1);
        expect(h.emptyBackspaces, 0);
        async.elapse(const Duration(milliseconds: 500));
        expect(h.session.sentTexts, isEmpty);
        expect(h.controller.text, kRtVirtualChar);
        h.dispose();
      });
    });

    test('setVisibleText：写入可见文本 + 虚拟字符，不自动同步；scheduleSync 后发可见文本', () {
      fakeAsync((async) {
        final h = _Harness();
        h.sync.setVisibleText('历史一条');
        expect(h.controller.text, '$kRtVirtualChar历史一条');
        expect(h.emptyBackspaces, 0);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, isEmpty);
        h.sync.scheduleSync();
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['历史一条']);
        h.dispose();
      });
    });

    test('发送收尾（句尾换行）：落历史、重置为只剩虚拟字符、不额外发空快照', () {
      fakeAsync((async) {
        final h = _Harness(enterMode: 'enter');
        h.userEdit('${kRtVirtualChar}hi\n');
        async.elapse(const Duration(milliseconds: 300));
        async.flushMicrotasks();
        expect(h.session.sentTexts, ['hi\n']);
        expect(h.history, ['hi']);
        expect(h.flushed, 1);
        expect(h.controller.text, kRtVirtualChar);
        expect(h.controller.selection.baseOffset, 1);
        expect(h.emptyBackspaces, 0);
        // 收尾重置不该再触发一笔空快照
        async.elapse(const Duration(milliseconds: 500));
        expect(h.session.sentTexts, ['hi\n']);
        h.dispose();
      });
    });

    test('空卡回车（只有换行）：不发包，直接重置为只剩虚拟字符', () {
      fakeAsync((async) {
        final h = _Harness(enterMode: 'enter');
        h.userEdit('$kRtVirtualChar\n');
        async.elapse(const Duration(milliseconds: 300));
        async.flushMicrotasks();
        expect(h.session.sentTexts, isEmpty);
        expect(h.flushed, 1);
        expect(h.controller.text, kRtVirtualChar);
        expect(h.emptyBackspaces, 0);
        h.dispose();
      });
    });
  });
}
