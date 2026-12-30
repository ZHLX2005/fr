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
  final List<bool> sentReplays = [];
  final List<List<String>> sentHotkeys = [];

  @override
  Future<bool> syncText(
    String text, {
    String? enterMode,
    bool replay = false,
  }) async {
    sentTexts.add(text);
    sentEnterModes.add(enterMode);
    sentReplays.add(replay);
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

    test('空框按退格：不排同步、补回虚拟字符、触发 onEmptyBackspace（冷却后可再触发）', () {
      fakeAsync((async) {
        final h = _Harness();
        // 空框（只剩虚拟字符）用户按退格：控制器文本变空
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 1);
        expect(h.controller.text, kRtVirtualChar);
        expect(h.controller.selection.baseOffset, 1);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, isEmpty, reason: '空框退格不走全文快照');

        // 冷却期已过，再按一次退格（虚拟字符又被删掉）→ 再次触发
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 2);
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, isEmpty);
        h.dispose();
      });
    });

    test('空框退格节流：冷却期内连发只映射一次 PC 退格，但仍补回虚拟字符', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 1);
        // 冷却期内再删两次虚拟字符：不得继续向 PC 发退格热键
        h.userEdit('', caret: 0);
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 1, reason: '150ms 冷却期内不重复发空框退格');
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 200));
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 2, reason: '冷却结束后恢复映射');
        h.dispose();
      });
    });

    test('IME 瞬时清空不误判空框退格；合成期不回写控制器（标点/空格/Enter 提交不重复）', () {
      fakeAsync((async) {
        final h = _Harness();
        // 中文输入法合成中：raw 不带虚拟字符、带 composing 区
        h.controller.value = const TextEditingValue(
          text: 'nihao',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        );
        // 合成期绝不回写控制器（不补虚拟字符、不改选区/合成区偏移）
        expect(h.controller.text, 'nihao');
        expect(h.controller.selection.baseOffset, 5);
        expect(h.controller.value.composing, const TextRange(start: 0, end: 5));
        // 合成中不排同步
        async.elapse(const Duration(milliseconds: 400));
        expect(h.session.sentTexts, isEmpty);

        // 合成结束（IME 提交“你好”）：此时才规整补回头部虚拟字符并同步一次
        h.controller.value = const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 2),
        );
        expect(h.controller.text, '$kRtVirtualChar你好');
        expect(h.emptyBackspaces, 0);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['你好']);

        // IME 提交/清空过程中的瞬时 raw 变空（上一帧不是“仅虚拟字符”）：
        // 不得误判成空框退格；规整回虚拟字符并按正常快照同步
        h.session.sentTexts.clear();
        h.controller.value = const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 0),
        );
        expect(h.emptyBackspaces, 0);
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['']);
        h.dispose();
      });
    });

    test('清空仅本地：保留 PC 基线，后续输入按“基线 + 新文本”对齐而非整段回删', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('$kRtVirtualChar你好');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['你好']);

        h.sync.clearLocalPreservingPc();
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 500));
        expect(h.session.sentTexts, ['你好'], reason: '仅本地清空不发空快照');

        // 再敲新内容：载荷带隐藏基线，PC 端只追加“在吗”而不回删“你好”
        h.userEdit('$kRtVirtualChar在吗');
        expect(h.sync.currentPayload(), '你好在吗');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['你好', '你好在吗']);
        h.dispose();
      });
    });

    test('清空仅本地后空框退格：隐藏基线同步缩掉末字；清空不限本地发空快照', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('$kRtVirtualChar你好');
        async.elapse(const Duration(milliseconds: 300));
        h.sync.clearLocalPreservingPc();
        h.userEdit('', caret: 0);
        expect(h.emptyBackspaces, 1);
        expect(h.sync.currentPayload(), '你', reason: 'PC 被空框退格删掉末字，基线要同步回退');
        async.elapse(const Duration(milliseconds: 200));
        h.userEdit('$kRtVirtualChar!');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts.last, '你!');

        // 清空不限本地：重置基线并排一笔空快照
        h.session.sentTexts.clear();
        h.sync.clearIncludingPc();
        expect(h.controller.text, kRtVirtualChar);
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['']);
        h.userEdit('$kRtVirtualChar新');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['', '新']);
        h.dispose();
      });
    });

    test('重放按钮偏好关：只发一条带 replay 标志的完整载荷，不先发空快照', () {
      fakeAsync((async) {
        final h = _Harness();
        h.sync.setVisibleText('你好');
        late int n;
        h.sync.replayCurrent(clearPcFirst: false).then((v) => n = v);
        async.flushMicrotasks();
        expect(n, 1);
        expect(h.session.sentTexts, ['你好']);
        expect(h.session.sentReplays, [true]);
        h.dispose();
      });
    });

    test('重放按钮偏好开：维持先发空快照清 mirror 再发完整载荷，不带 replay 标志', () {
      fakeAsync((async) {
        final h = _Harness();
        h.sync.setVisibleText('你好');
        late int n;
        h.sync.replayCurrent(clearPcFirst: true).then((v) => n = v);
        async.flushMicrotasks();
        expect(n, 2);
        expect(h.session.sentTexts, ['', '你好']);
        expect(h.session.sentReplays, [false, false]);
        h.dispose();
      });
    });

    test('重放按钮偏好关且 mirror 已有等值全文：仍发 replay 重放，且本地基线同步副本后的内容', () {
      fakeAsync((async) {
        final h = _Harness();
        h.sync.setVisibleText('你好');
        // 普通输入已把全文同步到 PC：本地镜像基线等于当前载荷
        h.sync.notePayloadSynced('你好');
        late int n;
        h.sync.replayCurrent(clearPcFirst: false).then((v) => n = v);
        async.flushMicrotasks();
        expect(n, 1);
        expect(h.session.sentTexts, ['你好'], reason: '不再发空快照清理');
        expect(h.session.sentReplays, [true]);
        // PC 内容已变成「你好你好」：本地基线也要同步，后续输入只追加不回删副本
        expect(h.sync.currentPayload(), '你好你好');
        h.userEdit('$kRtVirtualChar你好啊');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['你好', '你好你好啊']);
        expect(h.session.sentReplays, [true, false], reason: '普通输入不带 replay 标志');
        h.dispose();
      });
    });

    test('重放按钮：载荷带清空仅本地的隐藏基线、取消待发防抖、空内容返回 -1', () {
      fakeAsync((async) {
        final h = _Harness();
        h.userEdit('$kRtVirtualChar旧');
        async.elapse(const Duration(milliseconds: 300));
        expect(h.session.sentTexts, ['旧']);
        h.sync.clearLocalPreservingPc();
        // 新输入还在防抖窗口内，重放应取消它并以「旧 + 新」为完整载荷
        h.userEdit('$kRtVirtualChar新');
        late int n;
        h.sync.replayCurrent(clearPcFirst: true).then((v) => n = v);
        async.flushMicrotasks();
        expect(n, 2);
        expect(h.session.sentTexts, ['旧', '', '旧新']);
        async.elapse(const Duration(milliseconds: 500));
        expect(h.session.sentTexts, ['旧', '', '旧新'], reason: '待发防抖已取消，不再补发');

        // 偏好关 + 隐藏基线：replay 单笔发完整载荷，基线更新为「旧 + 旧新」
        h.session.sentTexts.clear();
        h.session.sentReplays.clear();
        late int n2;
        h.sync.replayCurrent(clearPcFirst: false).then((v) => n2 = v);
        async.flushMicrotasks();
        expect(n2, 1);
        expect(h.session.sentTexts, ['旧新']);
        expect(h.session.sentReplays, [true]);
        expect(h.sync.currentPayload(), '旧新旧新', reason: 'PC mirror 变成 2×旧新，可见文本仍是后缀「新」');

        // 空输入框没有可重放内容
        h.sync.clearIncludingPc();
        async.elapse(const Duration(milliseconds: 300));
        h.session.sentTexts.clear();
        late int empty;
        h.sync.replayCurrent(clearPcFirst: false).then((v) => empty = v);
        async.flushMicrotasks();
        expect(empty, -1);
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

    test('语音听写滞留合成区：1.5s 兜底补发已成形汉字，且不重复上传；纯拼音中间态不发', () {
      fakeAsync((async) {
        final h = _Harness();
        // 纯拼音拼写：等待超过 1.5s 也不该把半截拼音推给电脑
        h.controller.value = const TextEditingValue(
          text: 'nihao',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        );
        async.elapse(const Duration(seconds: 2));
        expect(h.session.sentTexts, isEmpty);

        // 语音听写把汉字长期留在合成区（输入法不结束合成）
        h.controller.value = const TextEditingValue(
          text: '今天天气不错',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 0, end: 6),
        );
        async.elapse(const Duration(milliseconds: 1400));
        expect(h.session.sentTexts, isEmpty, reason: '1.5s 内继续等输入法收尾');
        async.elapse(const Duration(milliseconds: 400));
        expect(h.session.sentTexts, ['今天天气不错'], reason: '1.5s 兜底补发整段汉字');

        // 合成区仍挂着同一段文本：不得反复重发
        async.elapse(const Duration(seconds: 2));
        expect(h.session.sentTexts, ['今天天气不错']);

        // 语音继续追加识别文本（仍在合成区）：再次兜底补发新的全量
        h.controller.value = const TextEditingValue(
          text: '今天天气不错啊',
          selection: TextSelection.collapsed(offset: 7),
          composing: TextRange(start: 0, end: 7),
        );
        async.elapse(const Duration(milliseconds: 1800));
        expect(h.session.sentTexts, ['今天天气不错', '今天天气不错啊']);
        h.dispose();
      });
    });

    test('非汉字合成（语音带空格 / 标点听写）同样走 1.5s 兜底上传', () {
      fakeAsync((async) {
        final h = _Harness();
        h.controller.value = const TextEditingValue(
          text: 'hello world',
          selection: TextSelection.collapsed(offset: 11),
          composing: TextRange(start: 0, end: 11),
        );
        async.elapse(const Duration(milliseconds: 1800));
        expect(h.session.sentTexts, ['hello world']);
        h.dispose();
      });
    });
  });
}
