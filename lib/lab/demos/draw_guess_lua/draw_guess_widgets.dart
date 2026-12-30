// lib/lab/demos/draw_guess_lua/draw_guess_widgets.dart
//
// 你画我猜（联机）—— 房间主页面：大厅就绪 / 对局（画手作图 + 猜词）/ 终局。
//
// 阶段分派复用 GamePhaseBody（lobby/ready → playing → ended 三段壳）；
// 连接状态条复用 RelayConnectionBar；底部动作复用 GameBottomAction。
//
// 词保密（UI 级）：题面 word 只在画手侧渲染；猜题侧渲染 mask + feed。
// 画手在聊天 feed 里也看不到自己的题面回显（服务端不会把 word 推进 feed）。
//
// #153 对话系统：与国际象棋完全一致 —— BoardChatOverlay 浮层（💬 入口 +
// 最新一条预览 + composer 双 tab 表情/记录 + 文字输入），
// #172 r1 起浮层挂在**画板下方**（不再是画板左上角）→ 不遮挡画板；
// emoji 走 EMOJI action（EmojiBundle.forGame('draw-guess-lua')，KV 小豆子
// 表情包；#154 起线上为 v3 —— 12 张原生 216px 像素块、全套无墨镜），
// 文字走 CHAT action；旧 #142 自定义 EMOTE 气泡/chips 退役。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rive/rive.dart' as rive;
import '../../../core/ui/game/action/main.dart';
import '../../../core/ui/game/chat/main.dart';
import '../../../core/ui/game/ready_room/main.dart';
import '../../../core/ui/game/relay/main.dart';
import '../../../core/ui/game/shell/main.dart';
import '../../../core/ui/global/notification/main.dart';
import '../../../core/game_kit/chat/chat_event.dart';
import '../../../core/game_kit/emoji/emoji_bundle.dart';
import '../../../core/game_kit/skin/file_resolver.dart';
import '../../../api/goframe/goframe_config.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'draw_guess_board.dart';
import 'draw_guess_constants.dart';
import 'draw_guess_engine.dart';

// ══════════════════════════════════════════════════════════════
// 房间主页面
// ══════════════════════════════════════════════════════════════

/// #172 r1：本地已上报、服务端尚未确认的一笔（乐观渲染用）。
///
/// 一笔可能被拆成多个批次上报（时间窗/点数窗），这里把各批次的归一化点
/// 按上报顺序拼起来；服务端确认到哪一段，就由权威 path 画哪一段，剩下的
/// 尾段继续由本地补画 → 全程不闪断、不重影。
class _DgPendingStroke {
  _DgPendingStroke({
    required this.strokeId,
    required this.color,
    required this.width,
  });

  /// 笔画 id（同一笔的所有批次共用）。
  final int strokeId;

  /// 笔刷颜色。
  final int color;

  /// 笔刷宽度。
  final double width;

  /// 已上报的归一化点（与服务端 path 的拼接顺序一致）。
  final List<double> points = <double>[];

  /// 已上报点数。
  int get pointCount => points.length ~/ 2;
}

class OnlineDrawGuessPage extends StatefulWidget {
  const OnlineDrawGuessPage({
    super.key,
    required this.handle,
    required this.onLeave,
  });

  final RoomHandle handle;
  final Future<void> Function() onLeave;

  @override
  State<OnlineDrawGuessPage> createState() => _OnlineDrawGuessPageState();
}

class _OnlineDrawGuessPageState extends State<OnlineDrawGuessPage> {
  StreamSubscription<Snapshot>? _sub;
  Snapshot? _snap;
  late final DgRoom _room;

  // ── 画手本地缓冲（乐观渲染 + 凑批上报） ──
  // #142 r4：乐观笔迹改走 ValueNotifier —— 指针移动只重画画板层
  // （RepaintBoundary + repaint listenable），不再整页 setState。
  //
  // #172 r1 修正：ValueNotifier 用 `==` 比较新旧值，而 List 的 `==` 是**同一性**
  // 比较 → 原地 add 后再把同一个实例赋回去 **不会通知** → 指针移动时画板层
  // 根本不重绘，笔迹「不跟手/有延迟」。改用 ChangeNotifier 显式通知。
  final DgLiveStroke _live = DgLiveStroke();

  /// 本地已上报、服务端尚未确认的笔画（按上报顺序）。
  ///
  /// 服务端确认后由权威 path 接手；确认前由本地尾段补画 → 全程既不闪断
  /// 也不重影（#172 r1）。
  final List<_DgPendingStroke> _pending = [];

  /// 当前笔画 id（#172 r1）：同一笔的增量批次共用一个 id，服务端据此把批次
  /// **追加进同一条 path** → 对端作画过程中就能看到笔迹增长，撤销也只撤整笔。
  int? _strokeId;

  /// 下一个笔画 id。
  int _strokeSeq = 0;

  /// 当前笔画里「已上报」部分的起始下标（像素扁平数组下标）。
  int _chunkStart = 0;

  /// 首次上报时的权威点数基线。
  ///
  /// 权威点数 − 基线 = 服务端已确认的「我们上报过的点数」；本地待确认点数
  /// 减去它 = 还需要本地补画的尾段长度。
  int _authPointsBaseline = 0;

  /// 服务端是否支持「同 stroke_id 的批次追加进同一条 path」。
  /// null = 尚未判定（首个批次探测中）；false = 老房间/老脚本 → 整笔一次性
  /// 上报（保持旧行为，不拆 path）。
  bool? _appendSupported;

  /// 探测用：首个批次的 stroke_id + 探测前的权威 path 数。
  int? _probeStrokeId;
  int _probePathsBefore = 0;

  /// 上次上报时间（时间窗节流）。
  DateTime _lastFlushAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// DRAW 上报的**有序链**（#172 r1）。
  ///
  /// 每一批都是一次独立的 HTTP 往返，并发发出时**到达顺序不保证**；
  /// 乱序追加会把同一笔的笔迹画反（后面的点接到前面）。串成链后，
  /// 同一笔的批次严格按绘制顺序到达服务端。
  /// 代价：下一批要等上一批的响应（一个 RTT）→ 对端看到的笔迹节奏
  /// 约为「时间窗 + RTT」，仍远好于旧行为（整笔抬手才发）。
  Future<void> _drawChain = Future<void>.value();

  // ── 猜词输入 ──
  final _guessCtrl = TextEditingController();
  bool _sending = false;

  // ── #153 对话系统（同 chess_room_page）：emoji bundle 懒加载 + 浮层 ──
  EmojiBundle _emojiBundle = EmojiBundle.empty();
  final FileResolver _emojiFileResolver =
      const PublicFileResolver(baseUrl: GoframeConfig.baseUrl);
  bool _emojiBundleLoading = false;
  bool _emojiBundleLoaded = false;

  // ── 回合本地倒计时（显示用；推进决策权威在服务端 deadline 校验） ──
  Timer? _tick;
  int _remaining = 0;

  /// Rive 倒计时条（assets/rive/draw_guess/countdown-bar.riv）。
  /// 加载失败/不可用时回退 Flutter 画的 LinearProgressIndicator。
  rive.FileLoader? _countdownLoader;
  rive.ViewModelInstanceNumber? _riveProgress;
  bool _riveBindAttempted = false;
  int _riveWritten = -1;

  /// 超时 action 已发标志（防重发风暴；新回合/RESET 重置）。
  bool _timeoutSent = false;

  /// NEXT_TURN 已发标志（同上）。
  bool _nextSent = false;

  @override
  void initState() {
    super.initState();
    _room = DgRoom(widget.handle);
    _snap = widget.handle.latest;
    _sub = widget.handle.snapshots.listen(_onSnapshot);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
    _loadCountdownRiv();
    // #153 对话系统：惰性加载 emoji bundle（common + draw-guess-lua，KV 上传图）
    _ensureEmojiBundle();
    // #142 r4 重进修复：session reattach 拿到的 latest 可能是断线前的旧帧，
    // 立即 HTTP 全量快照对齐（Relay-v3 重连语义 = 全量 snapshot 重放）。
    _room.handle.fetchSnapshot().catchError((Object _) => _room.handle.latest!);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _sub?.cancel();
    _guessCtrl.dispose();
    _live.dispose();
    _countdownLoader?.dispose();
    super.dispose();
  }

  // ── Rive 倒计时条 ──

  Future<void> _loadCountdownRiv() async {
    try {
      final file = await rive.File.asset(
        kDgCountdownRivAsset,
        riveFactory: rive.Factory.flutter,
      );
      if (file == null || !mounted) return;
      final loader = rive.FileLoader.fromFile(
        file,
        riveFactory: rive.Factory.flutter,
      );
      if (!mounted) {
        loader.dispose();
        return;
      }
      setState(() => _countdownLoader = loader);
    } catch (_) {
      // 资源缺失/损坏 → 保留 Flutter 回退进度条
      if (mounted) setState(() => _countdownLoader = null);
    }
  }

  void _bindRive(rive.RiveLoaded state) {
    if (_riveBindAttempted) return;
    _riveBindAttempted = true;
    try {
      final vmi = state.viewModelInstance;
      _riveProgress = vmi?.number('progress');
      final p0 = _rivePercent;
      _riveWritten = p0;
      _riveProgress?.value = p0.toDouble();
    } catch (_) {
      _riveProgress = null;
    }
  }

  int get _rivePercent {
    final phase = DgRoom.turnPhase(_snap);
    if (phase == 'drawing') {
      final dl = DgRoom.deadline(_snap);
      if (dl != null) {
        final total = kDgRoundSeconds;
        final rem = dl - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        return (rem * 100 ~/ total).clamp(0, 100);
      }
    } else if (phase == 'turn_end') {
      final dl = DgRoom.turnEndDeadline(_snap);
      if (dl != null) {
        final rem = dl - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        return (rem * 100 ~/ kDgTurnEndSeconds).clamp(0, 100);
      }
    }
    return 100;
  }

  /// 把剩余百分比写进 Rive VM；失败静默（有 Flutter 回退）。
  void _pushRiveProgress() {
    final p = _riveProgress;
    if (p == null) return;
    final v = _rivePercent;
    if (v == _riveWritten) return;
    _riveWritten = v;
    p.value = v.toDouble();
  }

  // ── 快照处理 ──

  void _onSnapshot(Snapshot s) {
    if (!mounted) return;
    // #142 r4 重进修复：HTTP 心跳/重连拉回的快照若出现「终局→进行中」倒退
    // （服务端快照端点异常重放 on_init），拒绝应用，避免被踢回大厅。
    if (RoomHandle.isStateRegression(_snap?.state, s.state)) {
      return;
    }
    final prevTurnKey = _turnKey(_snap);
    final auth = dgStrokesFromSnapshot(s);
    // #172 r1：判定服务端是否支持「同 stroke_id 批次追加进同一 path」。
    // 判据：探测批次发出后，权威 path 里出现带该 stroke_id 的条目 → 支持；
    // 权威 path 数变多却没有该 id → 老脚本（忽略 stroke_id）→ 不支持。
    final probeId = _probeStrokeId;
    if (_appendSupported == null && probeId != null) {
      final hasId = auth.any((x) => x.strokeId == probeId);
      if (hasId) {
        _appendSupported = true;
        _probeStrokeId = null;
      } else if (auth.length > _probePathsBefore) {
        _appendSupported = false;
        _probeStrokeId = null;
      }
    }
    setState(() => _snap = s);
    // #172 r1：服务端确认进度 → 本地待确认笔画收敛（确认完就把本地副本撤掉，
    // 交回权威 path 渲染；没确认完则保留尾段继续本地补画）。
    _reconcilePending(auth);
    // 换回合（round_no 或 drawer 变化）→ 清画板缓冲与超时/推进标志
    if (_turnKey(s) != prevTurnKey) {
      _resetLocalBuffer();
      _timeoutSent = false;
      _nextSent = false;
    }
    if (s.state == 'ended') {
      _timeoutSent = false;
      _nextSent = false;
    }
  }

  /// #172 r1：本地待确认笔画与服务端权威 path 对账。
  void _reconcilePending(List<DgStroke> auth) {
    if (_pending.isEmpty) return;
    var authPoints = 0;
    for (final s in auth) {
      authPoints += s.points.length ~/ 2;
    }
    final confirmed = authPoints - _authPointsBaseline;
    var sent = 0;
    for (final e in _pending) {
      sent += e.pointCount;
    }
    // 服务端已确认的点数 ≥ 我们上报的点数 → 全部交回权威 path 渲染
    if (confirmed >= sent) {
      _pending.clear();
      _live.confirmedPoints = 0;
      return;
    }
    // 当前笔画已确认的前缀点数（实时层据此只画未确认段）
    final id = _strokeId;
    if (id != null) {
      var before = 0;
      for (final e in _pending) {
        if (e.strokeId == id) break;
        before += e.pointCount;
      }
      final c = (confirmed - before).clamp(0, _live.pointCount);
      if (c != _live.confirmedPoints) {
        _live.confirmedPoints = c;
      }
    }
  }

  /// #172 r1：清空本地缓冲（换回合 / 清空画板 / 撤销）。
  void _resetLocalBuffer() {
    _pending.clear();
    _strokeId = null;
    _chunkStart = 0;
    _live.clear();
    _live.confirmedPoints = 0;
    _authPointsBaseline = 0;
  }

  // ── #153 对话系统（同 chess_room_page._ensureEmojiBundle）──
  List<ChatEvent> get _chatEvents {
    final snap = _snap;
    if (snap == null) return const [];
    return mergedChatEventsFromSnapshot(snap.context);
  }

  Future<void> _ensureEmojiBundle() async {
    if (_emojiBundleLoading || _emojiBundleLoaded) return;
    _emojiBundleLoading = true;
    try {
      final b = await EmojiBundle.forGame(
        'draw-guess-lua',
        defaultBaseUrl: GoframeConfig.baseUrl,
        fileResolver: _emojiFileResolver,
      );
      if (!mounted) return;
      setState(() {
        _emojiBundle = b;
        _emojiBundleLoaded = true;
      });
      // 后台预取图片，面板/气泡优先走本地缓存。
      unawaited(b.prefetchToCache(
        resolver: _emojiFileResolver,
        baseUrl: GoframeConfig.baseUrl,
      ));
    } finally {
      _emojiBundleLoading = false;
    }
  }

  Future<void> _handleSendText(String text) async {
    try {
      await _room.chat(text, alias: widget.handle.transport.alias);
    } catch (_) {
      rethrow;
    }
  }

  Future<void> _handleSendEmoji(String emojiId) async {
    if (_emojiBundle.byId[emojiId] == null) return;
    try {
      await _room.emoji(emojiId);
    } catch (_) {
      rethrow;
    }
  }

  String _turnKey(Snapshot? s) =>
      '${DgRoom.roundNo(s)}:${DgRoom.drawerId(s)}:${DgRoom.turnPhase(s)}';

  // ── 倒计时（纯显示 + 到点发 action；服务端 deadline 校验才是权威） ──

  void _onTick() {
    final s = _snap;
    if (s == null || s.state != 'playing') {
      return;
    }
    final phase = DgRoom.turnPhase(s);
    if (phase == 'drawing') {
      final dl = DgRoom.deadline(s);
      if (dl != null) {
        final rem = dl - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (rem != _remaining) {
          setState(() => _remaining = rem < 0 ? 0 : rem);
          _pushRiveProgress();
        }
        // 本地到点 → 由任一客户端（含画手）发 ROUND_TIMEOUT；服务端校验 deadline
        if (rem <= 0 && !_timeoutSent) {
          _timeoutSent = true;
          _room.roundTimeout().catchError((Object _) {});
        }
      }
    } else if (phase == 'turn_end') {
      final dl = DgRoom.turnEndDeadline(s);
      if (dl != null) {
        final rem = dl - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (rem != _remaining) {
          setState(() => _remaining = rem < 0 ? 0 : rem);
          _pushRiveProgress();
        }
        if (rem <= 0 && !_nextSent) {
          _nextSent = true;
          _room.nextTurn().catchError((Object _) {});
        }
      }
    }
  }

  // ── 画板手势（#172 r1：时间窗批量上报 + 实时层重绘） ──
  //
  // 指针移动只更新 _live（ChangeNotifier → 画板实时层 repaint），不 setState；
  // 上报按「时间窗 OR 点数窗」批量发，服务端把同一笔的批次追加成一条 path。

  void _onPanStart(Offset pos) {
    _strokeSeq += 1;
    _strokeId = _strokeSeq;
    _chunkStart = 0;
    _lastFlushAt = DateTime.now();
    if (_pending.isEmpty) {
      // 首次上报 → 记下权威点数基线（之后「服务端确认了多少点」用它换算）
      var authPoints = 0;
      for (final s in dgStrokesFromSnapshot(_snap)) {
        authPoints += s.points.length ~/ 2;
      }
      _authPointsBaseline = authPoints;
    }
    _pending.add(_DgPendingStroke(
      strokeId: _strokeSeq,
      color: _selectedColor,
      width: kDgDefaultWidth,
    ));
    _live.begin(pos.dx, pos.dy,
        color: _selectedColor, width: kDgDefaultWidth);
  }

  void _onPanMove(Offset pos) {
    if (_strokeId == null) return;
    // 每次指针移动都通知一次 → 画板实时层重绘一次（笔迹跟手）。
    _live.add(pos.dx, pos.dy);
    final chunkPoints = (_live.pixels.length - _chunkStart) ~/ 2;
    // 点数硬上限（与服务端单 action 400 个 double 对齐）
    if (chunkPoints >= kDgStrokeMaxChunkPoints) {
      _flushChunk();
      return;
    }
    // 攒不够最小点数不发（避免碎包）
    if (chunkPoints < kDgStrokeMinChunkPoints) return;
    // 时间窗节流
    final elapsed = DateTime.now().difference(_lastFlushAt).inMilliseconds;
    if (elapsed < kDgStrokeFlushIntervalMs) return;
    _flushChunk();
  }

  void _onPanEnd() {
    _flushChunk(finalFlush: true);
    _endStroke();
  }

  void _onPanCancel() {
    // 手势被系统打断：本地这一笔作废（已上报的批次留在服务端，由撤销处理）
    _strokeId = null;
    _chunkStart = 0;
    _live.clear();
  }

  /// 收尾：本地这一笔交回服务端权威 path 渲染（未确认部分由本地尾段补画）。
  void _endStroke() {
    _strokeId = null;
    _chunkStart = 0;
    _live.clear();
    _live.confirmedPoints = 0;
  }

  /// #172 r1：把当前这一笔的增量点上报一批。
  ///
  /// 同一笔的所有批次带同一个 `stroke_id` → 服务端追加进同一条 path
  /// （对端作画过程中就能看到笔迹增长；老脚本忽略该字段 → 每批一条 path，
  /// 客户端探测到后降级为「整笔一次性上报」，保持旧房间行为不变）。
  void _flushChunk({bool finalFlush = false}) {
    final id = _strokeId;
    if (id == null) return;
    final pixels = _live.pixels;
    if (_chunkStart >= pixels.length) return;
    final size = _boardSize;
    if (size == null) return;
    // 不足 2 个点：服务端不收（Lua 要求 n >= 4 个 double）
    if ((pixels.length - _chunkStart) < 4) return;
    // 服务端不支持追加时 → 整笔一次性上报（与旧行为一致，不拆 path）
    if (_appendSupported == false && !finalFlush) return;
    // 能力探测未出结果时先攒着（探测批次已发出，等回包再决定后续怎么发）
    if (_appendSupported == null && _probeStrokeId != null && !finalFlush) {
      return;
    }

    final chunk = pixels.sublist(_chunkStart);
    _chunkStart = pixels.length;
    final norm = DgStroke.normalizePoints(
      chunk,
      width: size.width,
      height: size.height,
    );
    if (norm.length < 4) return;

    for (final e in _pending) {
      if (e.strokeId == id) {
        e.points.addAll(norm);
        break;
      }
    }
    // 待确认笔画过多 → 丢最旧（防 OOM；权威 path 早已收敛，丢了不影响画面）
    while (_pending.length > kDgMaxPendingStrokes) {
      _pending.removeAt(0);
    }

    final stroke = DgStroke(
      color: _selectedColor,
      width: kDgDefaultWidth,
      points: norm,
      strokeId: id,
    );
    _drawChain = _drawChain.then((_) async {
      try {
        await _room.draw(stroke);
      } catch (_) {
        // 发送失败：本地乐观笔迹保留，下个权威快照自然收敛（链不断）
      }
    });

    // 首个批次 → 探测服务端是否支持 stroke_id 追加
    if (_appendSupported == null) {
      _probeStrokeId = id;
      _probePathsBefore = dgStrokesFromSnapshot(_snap).length;
    }
    _lastFlushAt = DateTime.now();
  }

  /// #172 r1：本地待确认笔画的「尾段」（服务端还没确认的那部分）→ 本地补画。
  ///
  /// 与权威 path 首尾相接（同色同宽），服务端一确认就消失 → 不闪断不重影。
  List<DgStroke> get _localTails {
    if (_pending.isEmpty) return const [];
    var authPoints = 0;
    for (final s in dgStrokesFromSnapshot(_snap)) {
      authPoints += s.points.length ~/ 2;
    }
    final confirmed = authPoints - _authPointsBaseline;
    var sent = 0;
    final tails = <DgStroke>[];
    for (final e in _pending) {
      // 该笔画在「全局上报点序」中的起点（前面几笔已占用的点数）。
      final entryStart = sent;
      sent += e.pointCount;
      if (e.pointCount == 0) continue;
      // 本笔画里已被服务端确认的点数。
      final confLocal = (confirmed - entryStart).clamp(0, e.pointCount);
      if (confLocal >= e.pointCount) continue; // 全部确认 → 交回权威 path
      // 尾段起点：已确认部分的**最后一个点**（保证与权威 path 首尾相接）。
      final from = confLocal <= 0 ? 0 : confLocal - 1;
      final tail = e.points.sublist(from * 2);
      if (tail.length < 2) continue;
      tails.add(DgStroke(color: e.color, width: e.width, points: tail));
    }
    return tails;
  }

  Size? _boardSize;

  // ── 猜词 ──

  Future<void> _sendGuess() async {
    final text = _guessCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _room.guess(text);
      _guessCtrl.clear();
      // #142 r4 提交即反馈：不等下一帧广播，本地立刻回显自己的猜测
      //（服务端确认后权威 feed 会覆盖；被节流拒绝时这条本地回显帮助
      // 用户理解「已提交」而不是界面无反应）。
      _localEchoGuess(text);
    } catch (_) {
      if (mounted) {
        AppNotification.show(context, '发送失败', type: AppNotificationType.error);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _localEchoGuess(String text) {
    _localEchoSeq += 1;
    _localEchoes[text] = _localEchoSeq;
    if (mounted) setState(() {});
    Timer(const Duration(seconds: 4), () {
      _localEchoes.remove(text);
      if (mounted) setState(() {});
    });
  }

  int _localEchoSeq = 0;
  final Map<String, int> _localEchoes = {};

  // ── 权限 ──

  bool _canPerform(String action) {
    final rule = DgRoom.actionPermissions(_snap)[action];
    if (rule == null || rule == 'any') return true;
    final myId = _room.deviceId;
    if (rule == 'host') return DgRoom.isHost(_snap, myId);
    if (rule == 'drawer') {
      return _snap?.state == 'playing' &&
          DgRoom.turnPhase(_snap) == 'drawing' &&
          DgRoom.amDrawer(_snap, myId);
    }
    if (rule == 'guesser') {
      return _snap?.state == 'playing' &&
          DgRoom.turnPhase(_snap) == 'drawing' &&
          !DgRoom.amDrawer(_snap, myId);
    }
    return false;
  }

  bool get _amDrawer => DgRoom.amDrawer(_snap, _room.deviceId);
  bool get _isDrawingPhase =>
      _snap?.state == 'playing' && DgRoom.turnPhase(_snap) == 'drawing';
  bool get _canDraw => _isDrawingPhase && _amDrawer;
  bool get _isGuessing => _isDrawingPhase && !_amDrawer;

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    return GamePhaseBody(
      phase: _snap?.state,
      lobby: (_) => _buildLobby(),
      playing: (ctx) => _buildPlaying(),
      finished: (ctx) => _buildFinished(),
    );
  }

  // ── 大厅/就绪 ──

  Widget _buildLobby() {
    final players = DgRoom.players(_snap);
    final readyMap = DgRoom.readyMap(_snap);
    final myId = _room.deviceId;
    final bothReady = _snap?.state == 'ready';
    return GameLobbyBody(
      roomCode: _snap?.roomCode ?? '------',
      players: players,
      readyMap: readyMap,
      myId: myId,
      bothReady: bothReady,
      iAmReady: bothReady || readyMap[myId] == true,
      canDeal: _canPerform('START'),
      canAck: _canPerform('ACK'),
      onDeal: () => _room.start().catchError((_) {}),
      onAck: () => _room.ack().catchError((_) {}),
    );
  }

  // ── 对局中 ──

  /// 回合倒计时进度条：Rive countdown-bar.riv 优先（q 弹收尾/紧急抖动），
  /// 加载失败回退 Flutter LinearProgressIndicator。
  Widget _buildCountdownBar(BoardThemeData theme) {
    final loader = _countdownLoader;
    if (loader != null) {
      return SizedBox(
        height: 24,
        child: rive.RiveWidgetBuilder(
          fileLoader: loader,
          dataBind: rive.DataBind.auto(),
          builder: (context, state) {
            if (state is rive.RiveLoaded) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _bindRive(state),
              );
              return rive.RiveWidget(
                controller: state.controller,
                fit: rive.Fit.contain,
              );
            }
            return _flutterCountdownBar(theme);
          },
        ),
      );
    }
    return _flutterCountdownBar(theme);
  }

  Widget _flutterCountdownBar(BoardThemeData theme) {
    final phase = DgRoom.turnPhase(_snap);
    final inDrawing = phase == 'drawing';
    final total = inDrawing ? kDgRoundSeconds : kDgTurnEndSeconds;
    final frac = (_remaining / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: frac,
          minHeight: 8,
          backgroundColor: theme.panelBorder,
          valueColor: AlwaysStoppedAnimation(
            _remaining <= 10 && inDrawing ? theme.piecePlayerA : theme.btnText,
          ),
        ),
      ),
    );
  }

  Widget _buildPlaying() {
    final theme = BoardTheme.of(context);
    final strokes = dgStrokesFromSnapshot(_snap);
    final feed = dgFeedFromSnapshot(_snap);
    final canDraw = _canDraw;
    final live = canDraw ? _live : null;
    // #172 r1：本地已上报、服务端未确认的尾段（本地补画，服务端一确认就撤）
    final localTails = _localTails;
    final drawerAlias =
        DgRoom.players(_snap)[DgRoom.drawerId(_snap)] ?? '???';
    final roundNo = DgRoom.roundNo(_snap) ?? 1;
    final total = DgRoom.totalRounds(_snap) ?? kDgTotalRounds;
    final phase = DgRoom.turnPhase(_snap);

    return Scaffold(
      backgroundColor: theme.boardSurface,
      // #172 r1（C）：键盘不得挤压画板。
      // Scaffold 默认 resizeToAvoidBottomInset=true → 键盘弹出时整个 body 被
      // 压矮，画板（4:3，按宽度定高）会被挤到屏幕外/裁掉。这里关掉它：画板
      // 尺寸与位置只由自身宽度决定，输入条改由底部 viewInsets 抬到键盘上方。
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // #172 r1（B）：画板下沿可计算 → 对话浮层挂在画板**下方**，
            // 永不遮挡画板；键盘弹出时对话区整体抬到键盘上方。
            _scheduleFooterMeasure();
            final ime = MediaQuery.viewInsetsOf(context).bottom;
            final toolsShown = canDraw && ime <= 0;
            final toolsH = toolsShown ? kDgToolsHeight : 0.0;
            final boardTop = kDgHeaderHeight +
                kDgCountdownHeight +
                kDgStatusHeight +
                kDgBoardGap;
            final fullBoardW = constraints.maxWidth - 24;
            final chrome = boardTop + toolsH + _footerHeight;
            final avail = constraints.maxHeight - ime;
            // 画板高度：优先按 4:3 铺满宽度；屏幕实在不够（矮屏 + 键盘）时
            // 等比缩小而不是被裁切（形状仍是 4:3）。
            var boardH = fullBoardW * 3 / 4;
            final roomH = avail - chrome;
            if (boardH > roomH) boardH = roomH < 0 ? 0 : roomH;
            final boardW = boardH * 4 / 3 < fullBoardW ? boardH * 4 / 3 : fullBoardW;
            _boardSize = Size(boardW, boardH);
            final chatTop = boardTop + boardH + toolsH;
            final regionBottom = constraints.maxHeight - ime;
            // 对话面板最大高度 = 画板下沿与键盘上沿之间 → 不遮画板、不被键盘盖住
            final composerMaxH = (regionBottom - chatTop - 24).clamp(80.0, 340.0);

            return Stack(
              fit: StackFit.expand,
              children: [
                // 正文：底部按键盘高度留白 → 猜词输入条浮到键盘上方，
                // 画板/对话区尺寸不受影响。
                Padding(
                  padding: EdgeInsets.only(bottom: ime),
                  child: Column(
                    children: [
                      // 顶部信息条
                      Container(
                        height: kDgHeaderHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Text(
                              '第 $roundNo/$total 轮',
                              style: TextStyle(fontSize: 12, color: theme.btnSub),
                            ),
                            const Spacer(),
                            // 词保密：画手见明文，猜题见掩码
                            Expanded(
                              flex: 4,
                              child: Center(
                                child: Text(
                                  _headerWordText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 2,
                                    color: theme.btnText,
                                  ),
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              _remaining > 0 ? '$_remaining s' : '--',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: _remaining <= 10 && _isDrawingPhase
                                    ? theme.piecePlayerA
                                    : theme.btnText,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // #142 r5 回合计时可视化：Rive 倒计时进度条（q 弹）
                      SizedBox(
                        height: kDgCountdownHeight,
                        child: _buildCountdownBar(theme),
                      ),
                      // 状态行
                      SizedBox(
                        height: kDgStatusHeight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Icon(
                                _amDrawer ? Icons.brush : Icons.remove_red_eye,
                                size: 14,
                                color: theme.btnSub,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  _amDrawer
                                      ? '你来画！（只能用画笔描述，不能写字/说词）'
                                      : (phase == 'turn_end'
                                          ? '画手：$drawerAlias'
                                          : '$drawerAlias 正在画，在下方输入你的猜测'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      TextStyle(fontSize: 12, color: theme.btnSub),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: kDgBoardGap),
                      // 画板（固定 4:3；键盘弹出时不缩不变形）
                      SizedBox(
                        width: boardW,
                        height: boardH,
                        child: DgBoard(
                          strokes: strokes,
                          localStrokes: localTails,
                          liveStroke: live,
                          canDraw: canDraw,
                          onPanStart: _onPanStart,
                          onPanMove: _onPanMove,
                          onPanEnd: _onPanEnd,
                          onPanCancel: _onPanCancel,
                        ),
                      ),
                      // 画手工具行（调色板 + 清空/撤销）
                      if (toolsShown)
                        SizedBox(
                          height: kDgToolsHeight,
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            child: Row(
                              children: [
                                // 调色板：窄屏放不下时横向滚动（旧实现是硬排，
                                // 8 色 + 撤销/清空在 360dp 宽下右溢 53px）
                                Expanded(
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        for (final c in kDgPalette)
                                          GestureDetector(
                                            onTap: () =>
                                                setState(() => _selectedColor = c),
                                            child: Container(
                                              width: 28,
                                              height: 28,
                                              margin:
                                                  const EdgeInsets.only(right: 8),
                                              decoration: BoxDecoration(
                                                color: Color(c),
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: _selectedColor == c
                                                      ? theme.btnText
                                                      : theme.panelBorder,
                                                  width: _selectedColor == c ? 3 : 1,
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_canPerform('UNDO'))
                                  GameBottomAction(
                                    icon: Icons.undo,
                                    label: '撤销',
                                    color: theme.btnText,
                                    onTap: _onUndo,
                                  ),
                                const SizedBox(width: 16),
                                if (_canPerform('CLEAR'))
                                  GameBottomAction(
                                    icon: Icons.delete_sweep_outlined,
                                    label: '清空',
                                    color: theme.btnText,
                                    onTap: _onClear,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      // feed（顶部留 kDgChatBarHeight 空带给画板下方的 💬 入口）
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: kDgChatBarHeight),
                          child: _FeedList(
                            feed: feed,
                            myId: _room.deviceId,
                            localEchoes: _localEchoes,
                          ),
                        ),
                      ),
                      // 底部：猜词输入 / 揭晓等待 + 连接条 + 退出
                      SizedBox(
                        key: _footerKey,
                        child: Container(
                          constraints:
                              const BoxConstraints(minHeight: kDgFooterHeight),
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_isGuessing)
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: _guessCtrl,
                                        decoration: InputDecoration(
                                          hintText: '输入你猜的词…',
                                          isDense: true,
                                          border: const OutlineInputBorder(),
                                          counterText: '',
                                        ),
                                        maxLength: 20, // 字符数（服务端限 60 字节 ≈ 20 汉字）
                                        onSubmitted: (_) => _sendGuess(),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilledButton(
                                      onPressed: _sending ? null : _sendGuess,
                                      child: const Text('猜'),
                                    ),
                                  ],
                                )
                              else if (_isDrawingPhase)
                                Center(
                                  child: Text(
                                    '作画中…（你是画手）',
                                    style:
                                        TextStyle(fontSize: 12, color: theme.btnSub),
                                  ),
                                )
                              else
                                Center(
                                  child: Text(
                                    '答案已揭晓，马上进入下一轮…',
                                    style:
                                        TextStyle(fontSize: 12, color: theme.btnSub),
                                  ),
                                ),
                              const SizedBox(height: 4),
                              RelayConnectionBar(handle: widget.handle),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (_canPerform('RESET') && phase == 'turn_end')
                                    Padding(
                                      padding: const EdgeInsets.only(right: 16),
                                      child: GameBottomAction(
                                        icon: Icons.refresh,
                                        label: '重开',
                                        color: theme.btnText,
                                        onTap: () => _room.reset().catchError((_) {}),
                                      ),
                                    ),
                                  GameBottomAction(
                                    icon: Icons.exit_to_app,
                                    label: '退出',
                                    color: theme.btnText,
                                    onTap: widget.onLeave,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // 对话浮层：区域在画板**下方**（#172 r1 B）→ 不遮挡画板。
                Positioned(
                  left: 0,
                  right: 0,
                  top: chatTop,
                  bottom: ime,
                  child: BoardChatOverlay(
                    events: _chatEvents,
                    myDeviceId: _room.deviceId,
                    emojiBundle: _emojiBundle,
                    fileResolver: _emojiFileResolver,
                    enabled: _snap?.state == 'playing' &&
                        DgRoom.turnPhase(_snap) == 'drawing',
                    onSendEmoji: (id) => _handleSendEmoji(id),
                    onSendText: (text) => _handleSendText(text),
                    composerMaxHeight: composerMaxH,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// #172 r1：底部输入条实测高度（首帧用默认值；每帧布局后回填实测值）。
  /// 注意：不能在 build 里读 currentContext.size（构建期禁止取 size），
  /// 统一走 post-frame 回调测量。
  final GlobalKey _footerKey = GlobalKey();

  double _footerH = kDgFooterHeight;

  double get _footerHeight => _footerH;

  void _scheduleFooterMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final h = _footerKey.currentContext?.size?.height;
      if (h != null && (h - _footerH).abs() > 0.5) {
        setState(() => _footerH = h);
      }
    });
  }

  /// #172 r1：撤销 → 服务端删掉最后一条 path，本地同步撤掉最后一条待确认笔画。
  void _onUndo() {
    if (_pending.isNotEmpty) _pending.removeLast();
    _room.undo().catchError((_) {});
  }

  /// #172 r1：清空 → 服务端清空画板，本地待确认笔画一并清掉。
  void _onClear() {
    _resetLocalBuffer();
    setState(() {});
    _room.clear().catchError((_) {});
  }

  int _selectedColor = kDgDefaultColor;

  /// 词保密（UI 级）：画手渲染明文；猜题渲染掩码；turn_end 全员明文。
  String get _headerWordText {
    final phase = DgRoom.turnPhase(_snap);
    if (phase == 'turn_end') return DgRoom.word(_snap) ?? '???';
    if (_amDrawer) return DgRoom.word(_snap) ?? '???';
    return DgRoom.mask(_snap) ?? '＿＿ ＿＿';
  }

  // ── 终局 ──

  Widget _buildFinished() {
    final theme = BoardTheme.of(context);
    final players = DgRoom.players(_snap);
    final scores = DgRoom.scores(_snap);
    final winnerId = DgRoom.winner(_snap);
    final isHost = DgRoom.isHost(_snap, _room.deviceId);
    // 分数排序
    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Scaffold(
      backgroundColor: theme.boardSurface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.emoji_events, size: 48, color: theme.piecePlayerA),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    winnerId == null
                        ? '本局结束'
                        : '胜者：${players[winnerId] ?? winnerId}',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: theme.btnText,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                for (final e in ranked)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${players[e.key] ?? e.key}'
                            '${e.key == _room.deviceId ? '（我）' : ''}',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: e.key == winnerId
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: theme.btnText,
                            ),
                          ),
                        ),
                        Text(
                          '${e.value} 分',
                          style: TextStyle(
                            fontSize: 15,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: theme.btnText,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 24),
                if (isHost)
                  FilledButton(
                    onPressed: () => _room.reset().catchError((_) {}),
                    child: const Text('再来一局'),
                  )
                else
                  Center(
                    child: Text(
                      '等待房主开始下一局…',
                      style: TextStyle(fontSize: 13, color: theme.btnSub),
                    ),
                  ),
                const SizedBox(height: 12),
                Center(
                  child: GameBottomAction(
                    icon: Icons.exit_to_app,
                    label: '退出',
                    color: theme.btnText,
                    onTap: widget.onLeave,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 猜词 feed 列表
// ══════════════════════════════════════════════════════════════

class _FeedList extends StatelessWidget {
  const _FeedList({
    required this.feed,
    required this.myId,
    this.localEchoes = const {},
  });

  final List<DgFeedEvent> feed;
  final String myId;

  /// #142 r4 提交即反馈：自己刚发出、权威 feed 尚未确认的猜测
  /// （text → 本地 seq）。服务器快照到达后按 seq 去重。
  final Map<String, int> localEchoes;

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    // 本地回显：把尚未出现在权威 feed 里的自己的猜测补在末尾
    final echoed = <DgFeedEvent>[];
    final serverMine = feed
        .where((e) => e.kind == DgFeedKind.chat && e.from == myId)
        .map((e) => e.text)
        .toSet();
    for (final entry in localEchoes.entries) {
      if (!serverMine.contains(entry.key)) {
        echoed.add(DgFeedEvent(
          kind: DgFeedKind.chat,
          seq: -entry.value, // 负 seq = 本地，权威 feed 一到即被顶替
          from: myId,
          alias: '我',
          text: entry.key,
        ));
      }
    }
    final merged = [...echoed.reversed, ...feed];
    if (merged.isEmpty) {
      return Center(
        child: Text(
          '猜对的人会出现在这里',
          style: TextStyle(fontSize: 12, color: theme.btnSub),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: merged.length,
      itemBuilder: (context, i) {
        // reverse 视图：索引 0 = 最新
        final e = merged[merged.length - 1 - i];
        final isMine = e.from == myId;
        final name = e.alias ?? (isMine ? '我' : (e.from ?? ''));
        final subtitle = switch (e.kind) {
          DgFeedKind.system => Text(
              e.text ?? '',
              style: TextStyle(
                fontSize: 12,
                color: theme.btnSub,
                fontStyle: FontStyle.italic,
              ),
            ),
          DgFeedKind.correct => Text(
              '$name 猜对了！ +${e.text ?? ""}分',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.piecePlayerA,
              ),
            ),
          DgFeedKind.close => Text(
              '${isMine ? "你的猜测" : "$name 的猜测"}很接近了！',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.orange,
              ),
            ),
          DgFeedKind.chat => Text(
              '$name：${e.text ?? ""}',
              style: TextStyle(
                fontSize: 13,
                color: isMine ? theme.btnSub : theme.btnText,
              ),
            ),
        };
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: subtitle,
        );
      },
    );
  }
}
