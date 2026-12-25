// lib/lab/demos/draughts_lua_demo.dart
//
// 国际跳棋（International Draughts 10×10）互联网双人对战 — v3 Lua 状态机版。
//
// 流程（smartMatch 单入口）：
//   输入昵称 + 房间号 →「进入对局」（tryJoinOrCreate：先到 = 房主）
//   → DraughtsRoomPage：双方 ACK → host DEAL → 走子 / 吃子链 / 升王
//   → 终局由客户端引擎判定后 CLAIM_END；host 可 RESET 再来一局
//
// 不做本地 / AI；皮肤本期不做（棋盘走主题色）。

import 'package:flutter/material.dart';

import '../lab_container.dart';
import '../room_session.dart';
import '../../core/draughts/lobby/draughts_lobby_spec.dart';
import '../../core/draughts/p2p/draughts_room_page.dart';
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_slots.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/net_engine/relay_v3/relay_v3_transport.dart' show RoomHandle;

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kDraughtsLuaSlug = 'draughts-lua';

class DraughtsLuaDemo extends DemoPage {
  DraughtsLuaDemo();

  @override
  String get title => '国际跳棋（联机）';

  @override
  String get slug => kDraughtsLuaSlug;

  @override
  String get iconAsset => '50-draughts';

  @override
  String get description =>
      'International Draughts 10×10 · Lua 服务端权威棋谱 · 强制吃子 + flying king';

  @override
  bool get preferFullScreen => true;

  @override
  DemoType get type => DemoType.game;

  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;

  @override
  Widget buildPage(BuildContext context) => const DraughtsLuaPage();
}

void registerDraughtsLuaDemo() => demoRegistry.register(DraughtsLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class DraughtsLuaPage extends StatefulWidget {
  const DraughtsLuaPage({super.key});

  @override
  State<DraughtsLuaPage> createState() => _DraughtsLuaPageState();
}

class _DraughtsLuaPageState extends State<DraughtsLuaPage> {
  /// 大厅页 key：对弈页 pop 后调用 resetToEntry 回到入口表单。
  final GlobalKey<GameLobbyPageState> _lobbyKey =
      GlobalKey<GameLobbyPageState>();

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kDraughtsLuaSlug);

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

  /// 进入对局：push 对弈页；pop 后 resetToEntry。
  Future<void> _onStarted(RoomHandle handle, LobbyStartedCtx ctx) =>
      _enterRoom(handle);

  Future<void> _enterRoom(RoomHandle handle) async {
    _session.attach(handle);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DraughtsRoomPage(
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
      spec: kDraughtsLobbySpec,
      slots: const GameLobbySlots(),
      onStarted: _onStarted,
    );
  }
}
