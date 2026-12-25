// lib/lab/demos/xiangqi_lua_demo.dart
//
// 中国象棋（Xiangqi 9×10）互联网双人对战 — v3 Lua 状态机版。
//
// 流程（smartMatch 单入口）：
//   输入昵称 + 房间号 →「进入对局」（tryJoinOrCreate：先到 = 房主）
//   → XiangqiRoomPage：双方 ACK → host DEAL → 走子 / 吃子 / 将军
//   → 终局由客户端引擎判定后 CLAIM_END；host 可 RESET 再来一局
//
// 棋盘与棋子：
//   · 棋盘 = CustomPaint 画棋盘线 + 九宫 + 楚河汉界（交点式布局）
//   · 棋子 = 纯 SVG（圆盘 + 内环 + 汉字矢量 path），见 core/xiangqi/widgets/
//
// 对局功能：聊天（文字 + 表情）/ 认输 / 悔棋 / 求和。
// 不做本地 / AI；皮肤本期不做（棋盘配色走主题）。

import 'package:flutter/material.dart';

import '../lab_container.dart';
import '../room_session.dart';
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_slots.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/net_engine/relay_v3/relay_v3_transport.dart' show RoomHandle;
import '../../core/xiangqi/lobby/xiangqi_lobby_spec.dart';
import '../../core/xiangqi/p2p/xiangqi_room_page.dart';

// ══════════════════════════════════════════════════════════════
// Demo 注册
// ══════════════════════════════════════════════════════════════

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kXiangqiLuaSlug = 'xiangqi-lua';

class XiangqiLuaDemo extends DemoPage {
  XiangqiLuaDemo();

  @override
  String get title => '中国象棋（联机）';

  @override
  String get slug => kXiangqiLuaSlug;

  @override
  String get iconAsset => '49-xiangqi';

  @override
  String get description =>
      'Xiangqi 9×10 · Lua 服务端权威棋谱 · SVG 手绘棋子 · 聊天/认输/悔棋/求和';

  @override
  bool get preferFullScreen => true;

  @override
  DemoType get type => DemoType.game;

  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;

  @override
  Widget buildPage(BuildContext context) => const XiangqiLuaPage();
}

void registerXiangqiLuaDemo() => demoRegistry.register(XiangqiLuaDemo());

// ══════════════════════════════════════════════════════════════
// 主页面
// ══════════════════════════════════════════════════════════════

class XiangqiLuaPage extends StatefulWidget {
  const XiangqiLuaPage({super.key});

  @override
  State<XiangqiLuaPage> createState() => _XiangqiLuaPageState();
}

class _XiangqiLuaPageState extends State<XiangqiLuaPage> {
  /// 大厅页 key：对弈页 pop 后调用 resetToEntry 回到入口表单。
  final GlobalKey<GameLobbyPageState> _lobbyKey =
      GlobalKey<GameLobbyPageState>();

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kXiangqiLuaSlug);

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

  /// 进入对局：push XiangqiRoomPage；pop 后 resetToEntry。
  Future<void> _onStarted(RoomHandle handle, LobbyStartedCtx ctx) =>
      _enterRoom(handle);

  Future<void> _enterRoom(RoomHandle handle) async {
    _session.attach(handle);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => XiangqiRoomPage(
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
      spec: kXiangqiLobbySpec,
      slots: const GameLobbySlots(),
      onStarted: _onStarted,
    );
  }
}
