// lib/lab/demos/tetris_lua_demo.dart
// 俄罗斯方块（Tetris）互联网双人对战 — v3 Lua 状态机版
//
// 与五子棋/围追堵截（回合制）的本质差异：双方各自本地实时玩，
// 服务端只下发共享方块序列 + 广播双方堆积状态/分数。非回合制。
//
// UI 规范（B01-versus-game-room-template v2026-07-26）：
//   - 单表单智能匹配：昵称 + 房间号 + 「进入对局」→ tryJoinOrCreate
//   - 谁先到谁是房主；服务端 host_id 权威
//   - lobby / ready 同一张卡片，按钮三态原地切换（准备好了 / 已准备 / 开始游戏）
//
// 入口迁移：原 LobbyEntryPage（lib/lab/demos/tetris_lua/widgets.dart）
//   → GameLobbyPage + kTetrisLobbySpec（lib/core/tetris/lobby/tetris_lobby_spec.dart）。

import 'package:flutter/material.dart';
import '../lab_container.dart';
import '../room_session.dart';
import 'tetris_lua/engine.dart' show RoomHandle;
import 'tetris_lua/widgets.dart' show OnlineGamePage;
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_slots.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/tetris/lobby/tetris_lobby_spec.dart';

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kTetrisLuaSlug = 'tetris-lua';

class TetrisLuaDemo extends DemoPage {
  TetrisLuaDemo();
  @override
  String get title => '俄罗斯方块（联机）';
  @override
  String get slug => kTetrisLuaSlug;
  @override
  String get iconAsset => '36-tetris';
  @override
  String get description => 'Tetris 互联网双人对战 · 共享序列 + 实时比拼';
  @override
  bool get preferFullScreen => true;
  // 归属游戏中心（联机 · 街机），不再出现在 Lab 列表
  @override
  DemoType get type => DemoType.game;
  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;
  @override
  Widget buildPage(BuildContext context) => const TetrisLuaPage();
}

void registerTetrisLuaDemo() => demoRegistry.register(TetrisLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class TetrisLuaPage extends StatefulWidget {
  const TetrisLuaPage({super.key});
  @override
  State<TetrisLuaPage> createState() => _TetrisLuaPageState();
}

class _TetrisLuaPageState extends State<TetrisLuaPage> {
  /// 大厅页 key：对弈页 pop 后调用 resetToEntry 回到入口表单。
  final GlobalKey<GameLobbyPageState> _lobbyKey =
      GlobalKey<GameLobbyPageState>();

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kTetrisLuaSlug);

  @override
  void initState() {
    super.initState();
    // 重进 reattach：上次会话仍存活 → 跳过大厅直接回到对局
    final h = _session.existing();
    if (h != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterRoom(h);
      });
    }
  }

  /// 进入对局：push OnlineGamePage；pop 后 resetToEntry。
  Future<void> _onStarted(RoomHandle handle, LobbyStartedCtx ctx) =>
      _enterRoom(handle);

  Future<void> _enterRoom(RoomHandle handle) async {
    _session.attach(handle);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineGamePage(
          handle: handle,
          onLeave: () async {
            await handle.leave();
            await _session.drop();
          },
        ),
      ),
    );
    if (!mounted) return;
    _lobbyKey.currentState?.exposed.resetToEntry();
  }

  @override
  void dispose() {
    // 只 detach：连接由 host 继续持有（15 min 空闲回收兜底），pop 不断连
    _session.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GameLobbyPage(
      key: _lobbyKey,
      spec: kTetrisLobbySpec,
      slots: const GameLobbySlots(),
      onStarted: _onStarted,
    );
  }
}
