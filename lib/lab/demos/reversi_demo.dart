// lib/lab/demos/reversi_demo.dart
//
// 黑白翻转棋（Othello / Reversi）Lua 版 demo 入口。
//
// 流程：
//   玩家输入昵称 + 房间码 → 点击"进入对局"
//   → 服务端 join 尝试：404 → 用此号创建新房间
//   → 双方均进入后 ACK × 2 → 房主点开始 → → server端随机分配 black_player_id
//   → 进入 playing，轮流落子，悔棋 / 认输 / 终局 overlay
//
// 老的 core/reversi/pages/reversi_page.dart 是本地双人对战版本；
// 本 demo 走 Lua 服务端权威棋谱，重新写。
//
// 入口：GameLobbyPage（lib/core/game_kit/lobby）—— 单表单 smartMatch。

import 'package:flutter/material.dart';
import '../lab_container.dart';
import '../room_session.dart';
import 'package:xiaodouzi_fr/core/theme/board/board_theme.dart';
import 'reversi_lua/engine.dart' show RoomHandle;
import 'reversi_lua/widgets.dart' show OnlineGamePage;
import '../../core/ui/game/entry/main.dart';
import '../../core/game_kit/lobby/game_lobby_spec.dart' show LobbyStartedCtx;
import '../../core/reversi/lobby/reversi_lobby_spec.dart';

/// slug 单一来源（注册 getter 与 RoomSession 托管共用，审计规则 §4）。
const kReversiLuaSlug = 'reversi-lua';

class ReversiLuaDemo extends DemoPage {
  ReversiLuaDemo();
  @override
  String get title => '黑白翻转棋';
  @override
  String get slug => kReversiLuaSlug;
  @override
  String get iconAsset => '42-reversi';
  @override
  String get description => '棋游+联机 · Othello 互联网双人对战 · Lua 服务端权威棋谱';
  @override
  bool get preferFullScreen => true;
  // 归属游戏中心（联机 · 棋游）
  @override
  DemoType get type => DemoType.game;
  // 联机房间随 host 托管：pop 不断连，重进 reattach 回对局
  @override
  DemoScope get scope => DemoScope.session;
  @override
  Widget buildPage(BuildContext context) => const ReversiLuaPage();
}

void registerReversiLuaDemo() => demoRegistry.register(ReversiLuaDemo());

class ReversiLuaPage extends StatefulWidget {
  const ReversiLuaPage({super.key});
  @override
  State<ReversiLuaPage> createState() => _ReversiLuaPageState();
}

class _ReversiLuaPageState extends State<ReversiLuaPage> {
  RoomHandle? _handle;

  /// 房间会话托管（session scope）：pop 只 detach，显式退出才 drop。
  final _session = RoomSession(kReversiLuaSlug);

  @override
  void initState() {
    super.initState();
    // 重进 reattach：上次会话仍存活 → 直接回到对局，不闪回大厅表单
    _handle = _session.existing();
  }

  @override
  void dispose() {
    // 只 detach：连接由 host 继续持有（15 min 空闲回收兜底），pop 不断连
    _session.detach();
    super.dispose();
  }

  void _onStarted(RoomHandle h, LobbyStartedCtx ctx) {
    _session.attach(h);
    setState(() => _handle = h);
  }
  Future<void> _disconnect() async {
    final h = _handle;
    setState(() => _handle = null);
    if (h != null) await h.leave();
    await _session.drop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = BoardTheme.of(context);
    final bg = theme.boardSurface;
    if (_handle != null) {
      // 进入房间后由 OnlineGamePage 内部 Scaffold 自管 AppBar（避免重复标题）
      return Scaffold(
        backgroundColor: bg,
        body: OnlineGamePage(handle: _handle!, onLeave: _disconnect),
      );
    }
    return GameLobbyPage(
      spec: kReversiLobbySpec,
      slots: kReversiLobbySlots,
      onStarted: _onStarted,
    );
  }
}

// 旧入口（不再注册到 demoRegistry，仅保留 demo class 与 register 函数以兼容）
class ReversiDemo extends DemoPage {
  @override
  String get title => '黑白翻转棋';
  @override
  String get slug => 'reversi';
  @override
  String get iconAsset => '42-reversi';
  @override
  String get description => '经典 Othello（已迁移到 Lua 版）';
  @override
  DemoType get type => DemoType.game;
  @override
  Widget buildPage(BuildContext context) => const _DeprecatedReversiStub();
}

void registerReversiDemo() {
  // 不再注册；保留函数签名以兼容历史调用点
}

class _DeprecatedReversiStub extends StatelessWidget {
  const _DeprecatedReversiStub();
  @override
  Widget build(BuildContext context) => Center(
        child: Text('已迁移到联机版：黑白翻转棋（联机）',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.54))),
      );
}
