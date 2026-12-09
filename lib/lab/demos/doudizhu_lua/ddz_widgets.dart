// lib/lab/demos/doudizhu_lua/ddz_widgets.dart
//
// 斗地主 Lua 版 — 对局页面。
//
// 布局（竖屏）：
//   顶栏：房间号 + 皮肤切换 + 退出
//   状态条：叫分 / 出牌阶段提示
//   座位行：左邻 · 底牌 · 右舍（头像 + 昵称 + 剩余张数 + 地主/农民）
//   中央：上一手出牌 / 叫分记录 / 终局结果
//   底部：我的手牌（点击抬起选中）+ 操作条
//
// 所有合法性以服务端为准；本地 DdzRules 只做按钮即时禁用。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xiaodouzi_fr/core/game_audio/dealing_cards_sound.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart'
    show BoardTheme, BoardThemeData;
import 'package:xiaodouzi_fr/core/ui/game/relay/main.dart';

import 'ddz_card_view.dart';
import 'ddz_engine.dart';

class DdzOnlinePage extends StatefulWidget {
  const DdzOnlinePage({
    super.key,
    required this.handle,
    required this.onLeave,
  });

  final RoomHandle handle;
  final Future<void> Function() onLeave;

  @override
  State<DdzOnlinePage> createState() => _DdzOnlinePageState();
}

class _DdzOnlinePageState extends State<DdzOnlinePage> {
  StreamSubscription<Snapshot>? _sub;
  late final DdzRoom _room;

  Snapshot? _snap;
  Snapshot? _prevSnap;
  final Set<int> _selection = <int>{};
  String _prevHandSig = '';
  String? _prevTurn;
  DdzCardStyle _style = DdzCardStyle.classic;

  @override
  void initState() {
    super.initState();
    _room = DdzRoom(widget.handle);
    _snap = widget.handle.latest;
    _loadSkin();
    _sub = widget.handle.snapshots.listen((s) {
      if (!mounted) return;
      _onSnapshot(s);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _loadSkin() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(kDdzSkinPrefsKey);
      if (!mounted) return;
      final s = DdzCardStyle.byId(id);
      if (s.id != _style.id) setState(() => _style = s);
    } catch (_) {
      // 皮肤偏好读取失败不阻塞对局，用默认皮肤。
    }
  }

  Future<void> _saveSkin(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kDdzSkinPrefsKey, id);
    } catch (_) {
      // 忽略写入失败。
    }
  }

  void _onSnapshot(Snapshot s) {
    final prev = _prevSnap;
    if (prev != null && RoomHandle.isStateRegression(prev.state, s.state)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('服务端快照状态倒退（${prev.state} → ${s.state}），已忽略。'),
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }
    _prevSnap = s;

    // 发牌音效：lobby → bidding（每局一次）
    if (prev != null && prev.state == 'lobby' && s.state == 'bidding') {
      for (var i = 0; i < 3; i++) {
        // ignore: discarded_futures
        DealingCardsSound.play();
      }
    }

    // 我的手牌 / 回合变化时清空选择
    final hand = DdzRoom.handOf(s, _room.deviceId);
    final sig = hand.join(',');
    final turn = DdzRoom.turn(s);
    if (sig != _prevHandSig || turn != _prevTurn) {
      _selection.clear();
      _prevHandSig = sig;
      _prevTurn = turn;
    }

    setState(() => _snap = s);
  }

  Future<void> _act(Future<void> Function() fn) async {
    try {
      await fn();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('操作失败：$e'), duration: const Duration(seconds: 3)),
      );
    }
  }

  void _toggleCard(int id) {
    setState(() {
      if (!_selection.remove(id)) _selection.add(id);
    });
  }

  DdzPlay? get _selectionPlay {
    if (_selection.isEmpty) return null;
    return DdzRules.analyze(_selection.toList());
  }

  bool get _canPlay {
    final p = _selectionPlay;
    if (p == null) return false;
    return DdzRules.beats(p, DdzRoom.lastPlay(_snap)?.play);
  }

  Future<void> _pickSkin() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '卡牌皮肤',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '仅影响卡面与牌桌配色，不影响规则',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              for (final s in DdzCardStyle.all)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(
                        colors: [s.feltA, s.feltB],
                      ),
                      border: Border.all(color: s.face, width: 2),
                    ),
                    child: Center(
                      child: Text(
                        '斗',
                        style: TextStyle(
                          color: s.gold,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                  title: Text(s.name),
                  trailing: s.id == _style.id
                      ? Icon(Icons.check_rounded, color: s.feltA)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(s.id),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _style = DdzCardStyle.byId(chosen));
    await _saveSkin(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    final snap = _snap;
    if (snap == null) {
      return Scaffold(
        backgroundColor: theme.boardSurface,
        appBar: AppBar(
          backgroundColor: theme.boardSurface,
          foregroundColor: theme.btnText,
          title: const Text('斗地主'),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      backgroundColor: theme.boardSurface,
      appBar: AppBar(
        backgroundColor: theme.boardSurface,
        foregroundColor: theme.btnText,
        elevation: 0,
        title: Text('斗地主 · ${snap.roomCode}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.palette_outlined),
            tooltip: '卡牌皮肤',
            onPressed: _pickSkin,
          ),
          IconButton(
            icon: const Icon(Icons.logout_outlined),
            tooltip: '退出',
            onPressed: () => _act(widget.onLeave),
          ),
        ],
      ),
      body: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_style.feltA, _style.feltB],
            ),
          ),
          child: Column(
            children: [
              _buildStatusBar(theme, snap),
              RelayConnectionBar(handle: widget.handle),
              _buildSeatRow(theme, snap),
              Expanded(child: _buildCenter(theme, snap)),
              _buildHintLine(theme, snap),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: _HandFan(
                  hand: DdzRoom.handOf(snap, _room.deviceId),
                  style: _style,
                  selected: _selection,
                  onTap: _toggleCard,
                ),
              ),
              _buildActionBar(theme, snap),
            ],
          ),
        ),
      ),
    );
  }

  // ── 状态条 ──

  String _displayName(Snapshot s, String? did) {
    if (did == null) return '?';
    final alias = DdzRoom.players(s)[did];
    if (alias != null && alias.isNotEmpty) return alias;
    return did.length <= 6 ? did : did.substring(0, 6);
  }

  String _statusText(Snapshot s) {
    switch (s.state) {
      case 'lobby':
        return '等待玩家 ${DdzRoom.seats(s).length}/$kDdzMaxPlayers';
      case 'bidding':
        final b = DdzRoom.bidder(s);
        if (b == _room.deviceId) return '轮到你叫分';
        return '等待 ${_displayName(s, b)} 叫分';
      case 'playing':
        final t = DdzRoom.turn(s);
        if (t == _room.deviceId) return '轮到你出牌';
        return '等待 ${_displayName(s, t)} 出牌';
      case 'ended':
        switch (DdzRoom.winner(s)) {
          case 'landlord':
            return '地主获胜';
          case 'farmers':
            return '农民获胜';
          case 'aborted':
            return '对局中断';
          default:
            return '对局结束';
        }
      default:
        return '同步中…';
    }
  }

  Widget _buildStatusBar(BoardThemeData theme, Snapshot s) {
    final myTurn = (s.state == 'playing' && DdzRoom.turn(s) == _room.deviceId) ||
        (s.state == 'bidding' && DdzRoom.bidder(s) == _room.deviceId);
    return Container(
      color: Colors.black.withValues(alpha: 0.18),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Icon(
            myTurn ? Icons.play_arrow_rounded : Icons.hourglass_empty,
            size: 18,
            color: _style.face,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _statusText(s),
              style: TextStyle(
                color: _style.face,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (s.state == 'playing' || s.state == 'ended')
            Text(
              '底分 ${math.max(1, DdzRoom.highestBid(s))}',
              style: TextStyle(
                color: _style.face.withValues(alpha: 0.7),
                fontSize: 12,
              ),
            ),
        ],
      ),
    );
  }

  // ── 座位行 ──

  Widget _buildSeatRow(BoardThemeData theme, Snapshot s) {
    final seats = DdzRoom.seats(s);
    final others = seats.where((d) => d != _room.deviceId).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: others.isEmpty
                ? const SizedBox(height: 1)
                : _seatChip(s, others[0], alignLeft: true),
          ),
          _bottomCards(s),
          Expanded(
            child: others.length < 2
                ? const SizedBox(height: 1)
                : _seatChip(s, others[1], alignLeft: false),
          ),
        ],
      ),
    );
  }

  Widget _seatChip(Snapshot s, String did, {required bool alignLeft}) {
    final alias = _displayName(s, did);
    final count = DdzRoom.handCount(s, did);
    final lord = DdzRoom.landlord(s);
    final isLandlord = lord == did;
    final active = (s.state == 'playing' && DdzRoom.turn(s) == did) ||
        (s.state == 'bidding' && DdzRoom.bidder(s) == did);

    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Colors.black.withValues(alpha: 0.2),
        border: Border.all(
          color: active ? _style.gold : Colors.white.withValues(alpha: 0.12),
          width: active ? 1.6 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            alignLeft ? CrossAxisAlignment.start : CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: _style.face.withValues(alpha: 0.18),
                child: Text(
                  alias.isNotEmpty ? alias.characters.first : '?',
                  style: TextStyle(
                    color: _style.face,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  alias,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _style.face,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.style_outlined,
                  size: 13, color: _style.face.withValues(alpha: 0.7)),
              const SizedBox(width: 3),
              Text(
                '$count',
                style: TextStyle(
                  color: _style.face.withValues(alpha: 0.9),
                  fontSize: 12,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (lord != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: isLandlord
                        ? _style.gold
                        : Colors.white.withValues(alpha: 0.14),
                  ),
                  child: Text(
                    isLandlord ? '地主' : '农民',
                    style: TextStyle(
                      color: isLandlord
                          ? _style.onGold
                          : _style.face,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
    return Align(
      alignment: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
      child: chip,
    );
  }

  Widget _bottomCards(Snapshot s) {
    final cards = DdzRoom.bottom(s);
    final revealed = s.state == 'playing' || s.state == 'ended';
    return Column(
      children: [
        Text(
          '底牌',
          style: TextStyle(
            color: _style.face.withValues(alpha: 0.65),
            fontSize: 11,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in cards)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: DdzCardView(
                  cardId: c,
                  style: _style,
                  width: 26,
                  height: 37,
                  faceDown: !revealed,
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ── 中央区域 ──

  Widget _buildCenter(BoardThemeData theme, Snapshot s) {
    if (s.state == 'lobby') {
      return _centerInfo(
        icon: Icons.groups_2_outlined,
        title: '三人成局',
        subtitle: DdzRoom.seats(s).length < kDdzMaxPlayers
            ? '还需 ${kDdzMaxPlayers - DdzRoom.seats(s).length} 名玩家'
            : '房主可以开局',
      );
    }
    if (s.state == 'bidding') {
      final bids = DdzRoom.bids(s);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '叫分',
              style: TextStyle(
                color: _style.gold,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 10),
            if (bids.isEmpty)
              Text(
                '最高 ${DdzRoom.highestBid(s)} 分',
                style: TextStyle(
                  color: _style.face.withValues(alpha: 0.7),
                  fontSize: 12,
                ),
              )
            else
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final b in bids)
                    _pill(
                      '${_displayName(s, b['did']?.toString())} '
                      '${b['score'] == 0 ? '不叫' : '${b['score']} 分'}',
                      highlight: b['did']?.toString() ==
                          DdzRoom.highestBidder(s),
                    ),
                ],
              ),
          ],
        ),
      );
    }
    if (s.state == 'ended') {
      final w = DdzRoom.winner(s);
      final winText = w == 'landlord'
          ? '地主获胜'
          : w == 'farmers'
              ? '农民获胜'
              : '对局中断';
      return _centerInfo(
        icon: w == 'aborted'
            ? Icons.wifi_off_rounded
            : Icons.emoji_events_rounded,
        title: winText,
        subtitle: DdzRoom.landlord(s) == null
            ? ''
            : '地主 ${_displayName(s, DdzRoom.landlord(s))}',
        highlight: true,
      );
    }

    // playing
    final lp = DdzRoom.lastPlay(s);
    if (lp == null) {
      final t = DdzRoom.turn(s);
      return _centerInfo(
        icon: Icons.upload_rounded,
        title: '${_displayName(s, t)} 领出',
        subtitle: '新一轮自由出牌',
      );
    }
    final cards = lp.cards.toList()..sort(DdzCardIds.compareDesc);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '${_displayName(s, lp.deviceId)} · ${DdzRules.typeLabel(lp.type)}',
          style: TextStyle(
            color: _style.face.withValues(alpha: 0.85),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 3,
          runSpacing: 3,
          children: [
            for (final c in cards)
              DdzCardView(cardId: c, style: _style, width: 34, height: 48),
          ],
        ),
      ],
    );
  }

  Widget _pill(String text, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: highlight
            ? _style.gold.withValues(alpha: 0.9)
            : Colors.black.withValues(alpha: 0.22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: highlight ? _style.onGold : _style.face,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _centerInfo({
    required IconData icon,
    required String title,
    required String subtitle,
    bool highlight = false,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 30,
            color: highlight ? _style.gold : _style.face.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            style: TextStyle(
              color: highlight ? _style.gold : _style.face,
              fontSize: highlight ? 22 : 16,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: _style.face.withValues(alpha: 0.65),
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 选中牌型提示 ──

  Widget _buildHintLine(BoardThemeData theme, Snapshot s) {
    String text;
    Color color = _style.face.withValues(alpha: 0.72);
    final p = _selectionPlay;
    if (s.state == 'playing' && _selection.isNotEmpty) {
      if (p == null) {
        text = '这手牌不成牌型';
        color = _style.warn;
      } else {
        final ok = DdzRules.beats(p, DdzRoom.lastPlay(s)?.play);
        text = ok ? '${p.label} · 可出' : '${p.label} · 压不过';
        color = ok ? _style.gold : _style.warn;
      }
    } else {
      final lp = DdzRoom.lastPlay(s);
      text = (s.state == 'playing' && lp != null)
          ? '要压过：${DdzRules.typeLabel(lp.type)}'
          : '';
    }
    return SizedBox(
      height: 18,
      child: Center(
        child: Text(
          text,
          style: TextStyle(color: color, fontSize: 11, letterSpacing: 0.5),
        ),
      ),
    );
  }

  // ── 操作条 ──

  Widget _buildActionBar(BoardThemeData theme, Snapshot s) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      color: Colors.black.withValues(alpha: 0.22),
      child: _buildActions(theme, s),
    );
  }

  Widget _buildActions(BoardThemeData theme, Snapshot s) {
    if (s.state == 'lobby') {
      final n = DdzRoom.seats(s).length;
      if (!_room.isHost) {
        return _waiting('等待房主开局…');
      }
      return _primaryButton(
        n >= kDdzMaxPlayers ? '开始游戏' : '还需 ${kDdzMaxPlayers - n} 名玩家',
        enabled: n >= kDdzMaxPlayers,
        onTap: () => _act(_room.start),
      );
    }

    if (s.state == 'bidding') {
      if (DdzRoom.bidder(s) != _room.deviceId) {
        return _waiting('等待 ${_displayName(s, DdzRoom.bidder(s))} 叫分…');
      }
      final highest = DdzRoom.highestBid(s);
      return Row(
        children: [
          _flexButton(
            '不叫',
            enabled: true,
            secondary: true,
            onTap: () => _act(() => _room.bid(0)),
          ),
          const SizedBox(width: 8),
          for (final score in const [1, 2, 3]) ...[
            if (score > 1) const SizedBox(width: 8),
            _flexButton(
              '$score 分',
              enabled: score > highest,
              secondary: score <= highest,
              onTap: () => _act(() => _room.bid(score)),
            ),
          ],
        ],
      );
    }

    if (s.state == 'playing') {
      if (DdzRoom.turn(s) != _room.deviceId) {
        return _waiting('等待 ${_displayName(s, DdzRoom.turn(s))} 出牌…');
      }
      final hand = DdzRoom.handOf(s, _room.deviceId);
      final lp = DdzRoom.lastPlay(s);
      final canPass = lp != null && lp.deviceId != _room.deviceId;
      final canHint = DdzRules.suggest(hand, lp?.play) != null;
      return Row(
        children: [
          _flexButton(
            '提示',
            enabled: canHint,
            secondary: true,
            onTap: () {
              final hint = DdzRules.suggest(hand, lp?.play);
              if (hint == null) return;
              setState(() {
                _selection
                  ..clear()
                  ..addAll(hint);
              });
            },
          ),
          const SizedBox(width: 8),
          _flexButton(
            '不出',
            enabled: canPass,
            secondary: true,
            onTap: () => _act(_room.pass),
          ),
          const SizedBox(width: 8),
          _flexButton(
            '出牌',
            enabled: _canPlay,
            onTap: () => _act(() async {
              final cards = _selection.toList();
              await _room.play(cards);
              if (mounted) setState(_selection.clear);
            }),
          ),
        ],
      );
    }

    // ended
    if (_room.isHost) {
      return _primaryButton(
        '再来一局',
        enabled: true,
        onTap: () => _act(_room.reset),
      );
    }
    return _waiting('等待房主再开一局…');
  }

  Widget _waiting(String text) {
    return SizedBox(
      height: 44,
      child: Center(
        child: Text(
          text,
          style: TextStyle(
            color: _style.face.withValues(alpha: 0.7),
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _primaryButton(
    String label, {
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 46,
      child: FilledButton(
        onPressed: enabled ? onTap : null,
        style: FilledButton.styleFrom(
          backgroundColor: _style.gold,
          foregroundColor: _style.onGold,
          disabledBackgroundColor: Colors.white.withValues(alpha: 0.12),
          disabledForegroundColor: _style.face.withValues(alpha: 0.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          elevation: 0,
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _flexButton(
    String label, {
    required bool enabled,
    required VoidCallback onTap,
    bool secondary = false,
  }) {
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
      backgroundColor: WidgetStatePropertyAll(
        secondary
            ? Colors.black.withValues(alpha: 0.22)
            : _style.gold,
      ),
      foregroundColor: WidgetStatePropertyAll(
        secondary ? _style.face : _style.onGold,
      ),
      side: WidgetStatePropertyAll(
        BorderSide(
          color: secondary
              ? Colors.white.withValues(alpha: 0.2)
              : Colors.transparent,
          width: 1,
        ),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      elevation: const WidgetStatePropertyAll(0),
    );
    if (secondary) {
      return Expanded(
        child: OutlinedButton(
          onPressed: enabled ? onTap : null,
          style: style,
          child: Text(
            label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
    return Expanded(
      child: FilledButton(
        onPressed: enabled ? onTap : null,
        style: style,
        child: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════
// 手牌扇形排布
// ══════════════════════════════════════════════════════════════

class _HandFan extends StatelessWidget {
  const _HandFan({
    required this.hand,
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final List<int> hand;
  final DdzCardStyle style;
  final Set<int> selected;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    if (hand.isEmpty) return const SizedBox(height: 8);
    return LayoutBuilder(
      builder: (context, constraints) {
        final n = hand.length;
        final maxW = constraints.maxWidth;
        final cw = (maxW / n * 1.55).clamp(30.0, 58.0);
        var step = cw * 0.62;
        if (n > 1) {
          final maxStep = (maxW - cw) / (n - 1);
          if (step > maxStep) step = maxStep;
        }
        final totalW = cw + step * (n - 1);
        final lift = cw * 0.18;
        final cardH = cw * 1.42;

        // 选中的牌最后绘制（抬起到最上层）
        final order = List<int>.generate(n, (i) => i)
          ..sort((a, b) {
            final sa = selected.contains(hand[a]) ? 1 : 0;
            final sb = selected.contains(hand[b]) ? 1 : 0;
            if (sa != sb) return sa - sb;
            return a - b;
          });

        return SizedBox(
          height: cardH + lift,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final i in order)
                Positioned(
                  left: (maxW - totalW) / 2 + i * step,
                  bottom: 0,
                  child: GestureDetector(
                    onTap: () => onTap(hand[i]),
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        selected.contains(hand[i]) ? -lift : 0,
                      ),
                      child: DdzCardView(
                        cardId: hand[i],
                        style: style,
                        width: cw,
                        selected: selected.contains(hand[i]),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}