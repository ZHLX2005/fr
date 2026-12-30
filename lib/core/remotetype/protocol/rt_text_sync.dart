// lib/core/remotetype/protocol/rt_text_sync.dart
//
// 文本同步管线：控制器监听 → composing 挂起/补发 → 250ms 防抖 → syncText。
// 会话与端到端状态经 getter 注入，结果经回调交还页面（记账 / 落历史 / 清空 /
// 提示），本类不持有 BuildContext、不感知 UI。
//
// 虚拟字符（见 data/rt_input_text.dart）：输入框头部常驻一个零宽字符，所有
// 同步 / 历史 / 字数只用可见文本。可见内容为空时用户按手机键盘退格会删掉
// 这个虚拟字符（控制器文本变空）——这里识别成「空框退格」，补回虚拟字符并
// 调 onEmptyBackspace，由页面向 PC 发一次 backspace。

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/rt_constants.dart';
import '../data/rt_input_text.dart';
import 'rt_session.dart';

/// 文本同步管线（页面持有一份，随页面销毁）。
class RtTextSync {
  RtTextSync({
    required this.controller,
    required this.resolveSession,
    required this.isE2eOk,
    required this.enterMode,
    required this.onSyncSent,
    required this.persistHistory,
    required this.onFlushed,
    required this.onEmptyBackspace,
    required this.onNotify,
  }) {
    _lastVisible = rtVisibleText(controller.text);
    _lastRaw = controller.text;
  }

  /// 空框退格热键的最小间隔：连续/误触发的空框退格（IME 提交瞬间清空、
  /// 键盘连发）不得把 PC 端反复退格，超过这个间隔才再映射一次。
  static const Duration emptyBackspaceCooldown = Duration(milliseconds: 150);

  /// 监听对象（页面负责 addListener/removeListener）。
  final TextEditingController controller;

  /// 当前会话；null（未连接）时同步静默跳过——与原行为一致。
  final RtSession? Function() resolveSession;

  /// 端到端是否已确认（决定要不要挂「核对配对 key」提示）。
  final bool Function() isE2eOk;

  /// 回车注入方式：'enter' = 发送 / 'shift_enter' = 换行。
  final String Function() enterMode;

  /// 一包文本同步成功：页面记账（syncSent++）+ 闪「已同步」。
  final void Function() onSyncSent;

  /// 发送模式收尾：正文落历史（页面负责 RtPrefs.pushHistory + setState）。
  final Future<void> Function(String body) persistHistory;

  /// 一轮发送收尾：输入框已由管线静默重置为空（只剩头部虚拟字符），
  /// 本回调只负责页面刷新（setState）。
  final void Function() onFlushed;

  /// 空框退格：手机输入框可见内容为空时用户按了退格（删掉了头部虚拟字符）。
  /// 页面负责向 PC 发一次 backspace；管线已经把虚拟字符补回去了。
  final VoidCallback onEmptyBackspace;

  /// 需要用户看见的提示（页面负责 mounted 守卫 + SnackBar）。
  final void Function(String message) onNotify;

  Timer? _debounce;
  // 合成区缓滞上传：输入法语音识别常把已识别汉字长期留在 composing 区
  Timer? _composingTimer;
  // 配对未确认提示：key 不一致时 PC 端会静默丢弃全部信封，
  // 不提示的话用户只看到「打了字没同步」，无从自查
  Timer? _e2eHintTimer;
  bool _e2eHintShown = false;
  // 控制器事件状态：onChanged 只在文本变化时触发，「结束合成」（composing
  // 清空但文本不变）那帧只有 controller 监听能捕获——语音文字卡同步的根因
  bool _wasComposing = false;
  String _lastVisible = '';
  // 最近一次排进同步的可见文本：和 _lastVisible 分开——合成期 _lastVisible 会
  // 跟着中间态推进但并未排同步，兜底计时器要据此判断「这段文本到底发过没有」
  String _lastQueuedVisible = '';
  // 上一帧控制器原文：空框退格判据要求上一帧恰好是「仅头部虚拟字符」，
  // 避免 IME 提交/清空过程的瞬时 raw 变空被误判成退格。
  String _lastRaw = '';
  // 「清空仅影响本地输入」留下的隐藏基线：PC 端还保留着上次已同步的全文，
  // 后续快照发送「基线 + 当前可见文本」，让 PC mirror 只追加/编辑新文本，
  // 不会因为手机本地清空而在下一次输入时整段回删重打电脑端内容。
  String _base = '';
  // 最近一次成功交给 session 的完整同步载荷（PC mirror 的本地近似），
  // 本地清空 / 空框退格时据此维护基线。
  String _lastSyncedPayload = '';
  Timer? _emptyBackspaceCooldown;
  bool _emptyBackspaceCooling = false;
  // 管线自己写回控制器（补虚拟字符 / 重置 / 程序化填文本）时不让监听重入。
  bool _settingValue = false;
  bool _disposed = false;

  /// 端到端确认到达：撤掉待发的提示（_e2eHintShown 不重置，见 rt_page _onEvent）。
  void cancelE2eHint() {
    _e2eHintTimer?.cancel();
  }

  /// 新会话建立 / 显式断开 / 重连：重置一次性提示位。
  void resetHint() {
    _e2eHintTimer?.cancel();
    _e2eHintShown = false;
  }

  /// 会话拆除前挂起未决任务（防抖 / 合成补发 / 提示）。
  void cancelPending() {
    _debounce?.cancel();
    _composingTimer?.cancel();
    _e2eHintTimer?.cancel();
    _resetEmptyBackspaceCooldown();
  }

  void dispose() {
    _disposed = true;
    cancelPending();
  }

  void _resetEmptyBackspaceCooldown() {
    _emptyBackspaceCooldown?.cancel();
    _emptyBackspaceCooldown = null;
    _emptyBackspaceCooling = false;
  }

  void _setValue(TextEditingValue v) {
    _settingValue = true;
    try {
      controller.value = v;
    } finally {
      _settingValue = false;
    }
  }

  /// 静默重置为空输入（只剩头部虚拟字符）：取消待发同步，不触发空框退格。
  /// 用于发送收尾（flush）；会同时清掉隐藏基线（PC 端已随发送清空）。
  void resetInputSilently() {
    _debounce?.cancel();
    _composingTimer?.cancel();
    _resetEmptyBackspaceCooldown();
    final v = TextEditingValue(
      text: kRtVirtualChar,
      selection: const TextSelection.collapsed(offset: 1),
    );
    _setValue(v);
    _lastVisible = '';
    _lastRaw = v.text;
    _wasComposing = false;
    _lastQueuedVisible = '';
    _base = '';
    _lastSyncedPayload = '';
  }

  /// 「清空」按钮且偏好「仅影响本地输入」：只清手机端，不向 PC 发空快照。
  ///
  /// 把 PC 端当前仍保留的全文接作隐藏基线：后续普通输入照常走全文快照对齐，
  /// 但载荷是「基线 + 新可见文本」，PC 端只会 diff 出新增部分，不会回删旧内容。
  void clearLocalPreservingPc() {
    final baseline = _lastSyncedPayload;
    resetInputSilently();
    _base = baseline;
    _lastSyncedPayload = baseline;
  }

  /// 「清空」按钮且偏好关闭：手机与电脑一起清空（发一笔空快照让 PC 回删）。
  void clearIncludingPc() {
    resetInputSilently();
    _debounce?.cancel();
    _composingTimer?.cancel();
    scheduleSync();
  }

  /// 当前应发给 PC 的完整载荷（隐藏基线 + 当前可见文本）。
  String currentPayload() => _base + rtVisibleText(controller.text);

  /// 页面直发重放快照成功后同步本地镜像基线。
  void notePayloadSynced(String payload) {
    _lastSyncedPayload = payload;
  }

  /// 重放按钮：真正把当前完整文本重新打一遍（不经过防抖 / 历史 / 清空收尾）。
  ///
  /// 返回实际发出的快照条数；0 = 会话不可用或发送失败；-1 = 没有可重放内容。
  ///
  /// [clearPcFirst] 对应偏好「重放前清理电脑相同长度」：
  ///   · true  —— 先发空快照把 PC 端 mirror 清零（回删相同长度），再发完整载荷；
  ///   · false —— 不清理：发一条 `replay:true` 的完整载荷快照，PC 端（mn-rt
  ///     0.9.13+）不按 mirror diff/回删，直接把全文整段再注入一遍（追加副本）。
  ///     成功后本地镜像同步成副本后的状态：PC 内容 = 旧镜像 + 载荷，故
  ///     base = 旧镜像 + 旧 base、_lastSyncedPayload = 旧镜像 + 载荷（可见不变），
  ///     下一次普通输入只追加新字，不会把刚重放的副本回删。
  Future<int> replayCurrent({required bool clearPcFirst}) async {
    final session = resolveSession();
    if (session == null) return 0;
    final payload = currentPayload();
    if (payload.trim().isEmpty) return -1;
    _debounce?.cancel();
    _composingTimer?.cancel();
    _resetEmptyBackspaceCooldown();
    if (!clearPcFirst) {
      final sent = await session.syncText(
        payload,
        enterMode: enterMode(),
        replay: true,
      );
      if (!sent) return 0;
      if (enterMode() == 'enter' && payload.endsWith('\n')) {
        // 重放触发「发送」：PC 目标框随消息清空，基线同步归零
        _base = '';
        _lastSyncedPayload = '';
      } else {
        final prevSynced = _lastSyncedPayload;
        _base = prevSynced + _base;
        _lastSyncedPayload = prevSynced + payload;
      }
      return 1;
    }
    // 偏好开：先发空快照清零 mirror（回删相同长度），再发完整载荷。
    final cleared = await session.syncText('');
    if (!cleared) return 0;
    _lastSyncedPayload = '';
    final resent = await session.syncText(payload, enterMode: enterMode());
    if (!resent) return 0;
    _lastSyncedPayload = payload;
    return 2;
  }

  /// 程序化写入可见文本（历史回填等）：不触发空框退格，也不自动调度同步；
  /// 需要同步时调用方自行 [scheduleSync]。
  void setVisibleText(String visible) {
    _debounce?.cancel();
    _composingTimer?.cancel();
    _resetEmptyBackspaceCooldown();
    final v = TextEditingValue(
      text: kRtVirtualChar + visible,
      selection: TextSelection.collapsed(
        offset: kRtVirtualChar.length + visible.length,
      ),
    );
    _setValue(v);
    _lastVisible = visible;
    _lastRaw = v.text;
    _wasComposing = false;
    _lastQueuedVisible = visible;
    _base = '';
  }

  /// 去掉末尾一个 grapheme（空框退格命中隐藏基线时同步缩掉基线末字）。
  static String _dropLastGrapheme(String s) {
    final chars = s.characters;
    if (chars.isEmpty) return s;
    return chars.getRange(0, chars.length - 1).toString();
  }

  /// 节流后的空框退格：冷却期内只补回虚拟字符、不再向 PC 发退格热键。
  ///
  /// 控制器监听路径（页面输入框/悬浮窗镜像到控制器）与原生悬浮窗的空框退格
  /// 事件共用这一个入口——原生侧同样维护着头部虚拟字符，删掉后发来事件，
  /// 走同一份冷却与隐藏基线回退，避免两条路径各写一套节流规则。
  void triggerEmptyBackspace() {
    if (_emptyBackspaceCooling) return;
    _emptyBackspaceCooling = true;
    _emptyBackspaceCooldown?.cancel();
    _emptyBackspaceCooldown = Timer(emptyBackspaceCooldown, () {
      _emptyBackspaceCooling = false;
      _emptyBackspaceCooldown = null;
    });
    // PC 端会删掉它当前内容的末字；若手机侧还保存着清空仅本地的隐藏基线，
    // 基线也要同步回退一个 grapheme，下一次快照才与 PC 真实内容一致。
    if (resolveSession() != null && _base.isNotEmpty) {
      final popped = _dropLastGrapheme(_base);
      _base = popped;
      _lastSyncedPayload = popped;
    }
    onEmptyBackspace();
  }

  /// 控制器级监听（不用 onChanged：它只在文本变化时触发，收尾帧捕获不到）。
  ///
  /// 输入法语音的完整事件序列：
  ///   ① 语音逐字上屏：文本变 + composing 挂着 → 挂起（拼音中间态不上传）
  ///   ② 结束合成：composing 清空但【文本不变】→ 只有这里能捕获 → 补发
  ///   ③ 部分输入法从不结束合成 → 静默 1.5s 且合成区已是汉字 → 直接上传
  void onControllerChanged() {
    if (_disposed || _settingValue) return;
    var v = controller.value;
    final composing = v.composing != TextRange.empty;

    // 空框退格：上一帧控制器恰好只有头部虚拟字符、这一帧整个变空（且不在合成）
    // —— 手机键盘在空框上按了退格。判据必须要求上一帧 raw 就是虚拟字符本身，
    // 否则 IME 合成/提交过程中的瞬时清空会被误判成退格、向 PC 反复发退格热键。
    if (!composing &&
        _lastVisible.isEmpty &&
        _lastRaw == kRtVirtualChar &&
        v.text.isEmpty) {
      final restored = rtNormalizeInputValue(v);
      _setValue(restored);
      _lastVisible = '';
      _lastRaw = restored.text;
      triggerEmptyBackspace();
      return;
    }

    // 合成期绝不回写控制器：rtNormalizeInputValue 会重排选区/合成区偏移并触发
    // 平台 IME 重建合成，中文输入法下按标点/空格/Enter 提交合成时会把已上屏
    // 文字重复提交。合成期只读可见文本；合成结束那一帧再规整补回虚拟字符。
    if (!composing) {
      final normalized = rtNormalizeInputValue(v);
      if (!identical(normalized, v)) {
        _setValue(normalized);
        v = normalized;
      }
    }
    final raw = v.text;
    final visible = rtVisibleText(raw);
    final visibleChanged = visible != _lastVisible;
    _lastRaw = raw;

    if (composing) {
      _wasComposing = true;
      if (!visibleChanged) return; // 纯光标/选区移动
      _lastVisible = visible;
      _composingTimer?.cancel();
      _composingTimer = Timer(const Duration(milliseconds: 1500), () {
        if (_disposed) return;
        final vv = controller.value;
        final latest = rtVisibleText(vv.text);
        final stillComposing = vv.composing != TextRange.empty;
        if (stillComposing) {
          // 语音听写常把已识别汉字长期留在合成区：合成区已是成形内容（非纯拼音）
          // 且还没排过同步才补发，纯拼音中间态继续等合成结束。
          final composingText = vv.composing.textInside(vv.text);
          if (_isPinyinLike(composingText) || latest == _lastQueuedVisible) {
            return;
          }
        } else if (latest == _lastQueuedVisible) {
          // 合成已在计时器触发前静默结束（部分输入法 finishComposingText 不改
          // 文本、也不触发监听）：只有这段文本还没排过同步才补发，避免漏同步。
          return;
        } else {
          _wasComposing = false;
        }
        _lastVisible = latest;
        _lastRaw = vv.text;
        scheduleSync();
      });
      return;
    }

    _composingTimer?.cancel();
    final wasComposing = _wasComposing;
    _wasComposing = false;
    if (visibleChanged || wasComposing) {
      _lastVisible = visible;
      scheduleSync();
    }
  }

  /// 纯拼音拼写中间态（只有拉丁字母 / 分隔撇号）；其余（汉字 / 空格 / 标点 /
  /// 数字）视为已成形内容。与原生 RtBarView.isPinyinLike 同源。
  static bool _isPinyinLike(String s) {
    if (s.isEmpty) return true;
    for (final r in s.runes) {
      final latin = (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || r == 0x27;
      if (!latin) return false;
    }
    return true;
  }

  /// 立即排一笔同步（输入合成收尾、切发送模式、历史回填共用入口）。
  void scheduleSync() {
    if (_disposed) return;
    final session = resolveSession();
    if (session == null) return;
    _lastQueuedVisible = rtVisibleText(controller.text);
    // 端到端未确认：延迟 10s 仍无 ACK 才提示一次（正常 ACK 往返 < 1s；
    // 2s 的 ackTimeout / 断线重连各有独立事件负责提示，这里只做最后兜底，
    // 主要覆盖「两边 key 不一致、PC 解不开所以永远不回 ACK」的情况）
    if (!isE2eOk()) {
      _e2eHintTimer?.cancel();
      _e2eHintTimer = Timer(const Duration(seconds: 10), () {
        if (_disposed || isE2eOk() || _e2eHintShown) return;
        _e2eHintShown = true;
        onNotify(
          '连接在线但电脑端一直未确认同步：可能是两端配对 key 不一致'
          '（电脑端重启 serve 会生成新 key），或电脑端被阻塞',
        );
      });
    } else {
      _e2eHintTimer?.cancel();
    }
    _debounce?.cancel();
    _debounce = Timer(kRtSyncDebounce, () {
      if (_disposed) return;
      // 只同步可见文本：头部虚拟字符不进协议；清空仅本地留下的隐藏基线
      // 要前置进载荷，PC 端才会在旧内容之后追加新输入而不是整段回删重打。
      final visible = rtVisibleText(controller.text);
      final payload = _base + visible;
      // 发送模式 + 句尾 Enter =「发送」：PC 端注入 Enter 后目标框清空、
      // mirror 归零（rt-align commitApplied），手机端同步清空开始新一条，
      // 两侧对齐到空。空卡回车（只有换行）不发包，直接开新卡。
      final flushAfterSend = enterMode() == 'enter' && visible.endsWith('\n');
      if (flushAfterSend && visible.trim().isEmpty) {
        resetInputSilently();
        onFlushed();
        return;
      }
      session
          .syncText(payload, enterMode: enterMode())
          .then((sent) async {
            if (_disposed) return;
            if (sent) {
              _lastSyncedPayload = payload;
              onSyncSent();
              if (flushAfterSend) {
                final body = visible.replaceFirst(RegExp(r'\n+$'), '').trim();
                if (body.isNotEmpty) {
                  await persistHistory(body);
                }
                if (_disposed) return;
                resetInputSilently();
                onFlushed();
              }
            }
          })
          .catchError((Object e) {
            onNotify('同步失败：$e');
          });
    });
  }
}
