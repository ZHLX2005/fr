// lib/lab/demos/draw_guess_lua/draw_guess_widgets.dart
//
// 你画我猜（联机）—— 房间主页面：大厅就绪 / 对局（画手作图 + 猜词）/ 终局。
//
// 阶段分派复用 GamePhaseBody（lobby/ready → playing → ended 三段壳）；
// 连接状态条复用 RelayConnectionBar；底部动作复用 GameBottomAction。
//
// 词保密（UI 级）：题面 word 只在画手侧渲染；猜题侧渲染 mask + feed。
// 画手在聊天 feed 里也看不到自己的题面回显（服务端不会把 word 推进 feed）。

import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/ui/game/action/main.dart';
import '../../../core/ui/game/ready_room/main.dart';
import '../../../core/ui/game/relay/main.dart';
import '../../../core/ui/game/shell/main.dart';
import '../../../core/ui/global/notification/main.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'draw_guess_board.dart';
import 'draw_guess_constants.dart';
import 'draw_guess_engine.dart';

// ══════════════════════════════════════════════════════════════
// 房间主页面
// ══════════════════════════════════════════════════════════════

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
  List<double> _livePoints = [];
  int _pendingCount = 0;

  // ── 猜词输入 ──
  final _guessCtrl = TextEditingController();
  bool _sending = false;

  // ── 回合本地倒计时（显示用；推进决策权威在服务端 deadline 校验） ──
  Timer? _tick;
  int _remaining = 0;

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
  }

  @override
  void dispose() {
    _tick?.cancel();
    _sub?.cancel();
    _guessCtrl.dispose();
    super.dispose();
  }

  // ── 快照处理 ──

  void _onSnapshot(Snapshot s) {
    if (!mounted) return;
    final prevTurnKey = _turnKey(_snap);
    setState(() => _snap = s);
    // 画手：权威笔迹已包含自己刚上报的 stroke → 清本地缓冲
    if (DgRoom.amDrawer(s, _room.deviceId) && _pendingCount > 0) {
      final serverLen = dgStrokesFromSnapshot(s).length;
      if (serverLen >= _pendingCount) {
        _livePoints = [];
        _pendingCount = 0;
      }
    }
    // 换回合（round_no 或 drawer 变化）→ 清画板缓冲与超时/推进标志
    if (_turnKey(s) != prevTurnKey) {
      _livePoints = [];
      _pendingCount = 0;
      _timeoutSent = false;
      _nextSent = false;
    }
    if (s.state == 'ended') {
      _timeoutSent = false;
      _nextSent = false;
    }
  }

  String _turnKey(Snapshot? s) =>
      '${DgRoom.roundNo(s)}:${DgRoom.drawerId(s)}:${DgRoom.turnPhase(s)}';

  // ── 倒计时（纯显示 + 到点发 action；服务端 deadline 校验才是权威） ──

  void _onTick() {
    final s = _snap;
    if (s == null || s.state != 'playing') return;
    final phase = DgRoom.turnPhase(s);
    if (phase == 'drawing') {
      final dl = DgRoom.deadline(s);
      if (dl != null) {
        final rem = dl - DateTime.now().millisecondsSinceEpoch ~/ 1000;
        if (rem != _remaining) setState(() => _remaining = rem < 0 ? 0 : rem);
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
        if (rem != _remaining) setState(() => _remaining = rem < 0 ? 0 : rem);
        if (rem <= 0 && !_nextSent) {
          _nextSent = true;
          _room.nextTurn().catchError((Object _) {});
        }
      }
    }
  }

  // ── 画板手势（页面 State 持有缓冲；200 点一批上报） ──

  void _onPanStart(Offset pos) {
    _livePoints = [pos.dx, pos.dy];
    setState(() {});
  }

  void _onPanMove(Offset pos) {
    if (_livePoints.isEmpty) return;
    _livePoints..add(pos.dx)..add(pos.dy);
    if (_livePoints.length >= kDgBatchPoints * 2) {
      _flushStroke();
    } else {
      setState(() {});
    }
  }

  void _onPanEnd() => _flushStroke(finalFlush: true);

  void _onPanCancel() {
    _livePoints = [];
    setState(() {});
  }

  void _flushStroke({bool finalFlush = false}) {
    if (_livePoints.length < 4) {
      if (finalFlush) {
        _livePoints = [];
        setState(() {});
      }
      return;
    }
    final size = _boardSize;
    if (size == null) return;
    final norm = DgStroke.normalizePoints(
      List<double>.from(_livePoints),
      width: size.width,
      height: size.height,
    );
    _pendingCount += 1;
    _livePoints = [];
    if (finalFlush) setState(() {});
    final stroke = DgStroke(
      color: _selectedColor,
      width: kDgDefaultWidth,
      points: norm,
    );
    _room.draw(stroke).catchError((Object _) {
      if (mounted) {
        _pendingCount = (_pendingCount - 1).clamp(0, kDgMaxPendingStrokes);
      }
    });
    // 待确认队列超出封顶 → 最旧的乐观笔迹随下一次权威快照自然收敛（服务端
    // 全量快照模型下本地缓冲只是过渡态）；这里只兜底防计数漂移。
    if (_pendingCount > kDgMaxPendingStrokes) {
      _pendingCount = kDgMaxPendingStrokes;
    }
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
    } catch (_) {
      if (mounted) {
        AppNotification.show(context, '发送失败', type: AppNotificationType.error);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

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

  Widget _buildPlaying() {
    final theme = BoardTheme.of(context);
    final strokes = dgStrokesFromSnapshot(_snap);
    final feed = dgFeedFromSnapshot(_snap);
    final canDraw = _canDraw;
    final live = canDraw && _livePoints.length >= 4 ? _livePoints : null;
    final drawerAlias =
        DgRoom.players(_snap)[DgRoom.drawerId(_snap)] ?? '???';
    final roundNo = DgRoom.roundNo(_snap) ?? 1;
    final total = DgRoom.totalRounds(_snap) ?? kDgTotalRounds;
    final phase = DgRoom.turnPhase(_snap);

    return Scaffold(
      backgroundColor: theme.boardSurface,
      body: SafeArea(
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
            // 状态行
            Padding(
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
                      style: TextStyle(fontSize: 12, color: theme.btnSub),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            // 画板
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LayoutBuilder(builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final h = w * 3 / 4;
                  _boardSize = Size(w, h);
                  return DgBoard(
                    strokes: strokes,
                    liveStroke: live,
                    canDraw: canDraw,
                    onPanStart: _onPanStart,
                    onPanMove: _onPanMove,
                    onPanEnd: _onPanEnd,
                    onPanCancel: _onPanCancel,
                  );
                }),
              ),
            ),
            // 画手工具行（调色板 + 清空/撤销）
            if (canDraw)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    for (final c in kDgPalette)
                      GestureDetector(
                        onTap: () => setState(() => _selectedColor = c),
                        child: Container(
                          width: 28,
                          height: 28,
                          margin: const EdgeInsets.only(right: 8),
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
                    const Spacer(),
                    if (_canPerform('UNDO'))
                      GameBottomAction(
                        icon: Icons.undo,
                        label: '撤销',
                        color: theme.btnText,
                        onTap: () => _room.undo().catchError((_) {}),
                      ),
                    const SizedBox(width: 16),
                    if (_canPerform('CLEAR'))
                      GameBottomAction(
                        icon: Icons.delete_sweep_outlined,
                        label: '清空',
                        color: theme.btnText,
                        onTap: () {
                          _livePoints = [];
                          _pendingCount = 0;
                          setState(() {});
                          _room.clear().catchError((_) {});
                        },
                      ),
                  ],
                ),
              ),
            // feed
            Expanded(child: _FeedList(feed: feed, myId: _room.deviceId)),
            // 底部：猜词输入 / 揭晓等待 + 连接条 + 退出
            Container(
              constraints: const BoxConstraints(minHeight: kDgFooterHeight),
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
                        style: TextStyle(fontSize: 12, color: theme.btnSub),
                      ),
                    )
                  else
                    Center(
                      child: Text(
                        '答案已揭晓，马上进入下一轮…',
                        style: TextStyle(fontSize: 12, color: theme.btnSub),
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
          ],
        ),
      ),
    );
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
  const _FeedList({required this.feed, required this.myId});

  final List<DgFeedEvent> feed;
  final String myId;

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    if (feed.isEmpty) {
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
      itemCount: feed.length,
      itemBuilder: (context, i) {
        // reverse 视图：索引 0 = 最新
        final e = feed[feed.length - 1 - i];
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
