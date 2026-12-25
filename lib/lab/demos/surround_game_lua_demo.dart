// lib/lab/demos/surround_game_lua_demo.dart
// 围追堵截（Quoridor）互联网双人对战 — v3 Lua 状态机版
//
// 流程（按 B01-versus-game-room-template 标准）：
//   玩家输入昵称 + 房间码 → 点击"进入对局"
//   → tryJoinOrCreate：先 join；不存在则用此号创建
//   → snapshot.host_id == 我 ⇒ 我是 host（top）
//   → 双方 ACK × 2 → state="ready" → host DEAL → playing
//
// 镜像策略：
//   - 服务端存规范坐标（top = y0, bottom = y8）
//   - host 端 y 方向翻转后渲染（host 自身在下方）
//   - guest 端直接渲染
//   - 触摸坐标也相应翻转（保留 B03-role-aware-board-mirror 特化逻辑）
//
// 入口：GameLobbyPage（lib/core/game_kit/lobby）—— 单表单 smartMatch。

import 'package:flutter/material.dart';
import '../lab_container.dart';
import '../room_session.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'surround_game_lua/engine.dart' show RoomHandle;
import 'surround_game_lua/widgets.dart' show OnlineGamePage;
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/surround_game/lobby/surround_lobby_spec.dart';

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kSurroundGameLuaSlug = 'surround-game-lua';

class SurroundGameLuaDemo extends DemoPage {
  SurroundGameLuaDemo();
  @override String get title => '围追堵截（联机）';
  @override String get slug => kSurroundGameLuaSlug;
  @override String get iconAsset => '48-blockade-online';
  @override String get description => 'Quoridor 互联网双人对战 · Lua 服务端权威棋谱';
  @override bool get preferFullScreen => true;
  // 归属游戏中心（联机 · 棋游），不再出现在 Lab 列表
  @override DemoType get type => DemoType.game;
  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override DemoScope get scope => DemoScope.session;
  @override Widget buildPage(BuildContext context) => const SurroundGameLuaPage();
}

void registerSurroundGameLuaDemo() => demoRegistry.register(SurroundGameLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class SurroundGameLuaPage extends StatefulWidget {
  const SurroundGameLuaPage({super.key});
  @override State<SurroundGameLuaPage> createState() => _SurroundGameLuaPageState();
}

class _SurroundGameLuaPageState extends State<SurroundGameLuaPage> {
  RoomHandle? _handle;
  bool _isHostSide = false;

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kSurroundGameLuaSlug);

  @override
  void initState() {
    super.initState();
    // 重进 reattach：上次会话仍存活 → 直接回到对局，不闪回大厅表单
    final h = _session.existing();
    if (h != null) {
      _handle = h;
      _isHostSide = _resolveHostSide(h);
    }
  }

  /// GameLobbyPage 回调原逻辑：snapshot.host_id == 我的 deviceId ⇒ 我是 host。
  bool _resolveHostSide(RoomHandle h) {
    final hostId = h.latest?.context['host_id']?.toString();
    return hostId != null && hostId == h.transport.deviceId;
  }

  @override
  void dispose() {
    // 只 detach：连接由 host 继续持有（15 min 空闲回收兜底），pop 不断连
    _session.detach();
    super.dispose();
  }

  /// GameLobbyPage 回调：snapshot.host_id == 我的 deviceId ⇒ 我是 host（top）。
  void _onStarted(RoomHandle h, LobbyStartedCtx ctx) {
    _session.attach(h);
    setState(() {
      _handle = h;
      _isHostSide = _resolveHostSide(h);
    });
  }

  Future<void> _disconnect() async {
    final h = _handle;
    setState(() {
      _handle = null;
      _isHostSide = false;
    });
    if (h != null) await h.leave();
    await _session.drop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    final bg = theme.boardSurface;
    if (_handle != null) {
      // 进入房间后，外层不再重复 AppBar，由 OnlineGamePage 内部 Scaffold 唯一提供返回按钮 + 标题
      return Scaffold(
        backgroundColor: bg,
        body: OnlineGamePage(
          handle: _handle!, isHostSide: _isHostSide, onLeave: _disconnect,
        ),
      );
    }
    return GameLobbyPage(
      spec: kSurroundLobbySpec,
      slots: kSurroundLobbySlots,
      onStarted: _onStarted,
    );
  }
}
